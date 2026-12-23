#!/usr/bin/env python3
"""给 Linux 工具链产出的 arm64e ObjC 二进制补上 ptrauth 签名参数。

对照 Apple 构建的 3.8.1 二进制（真机可用）逐字节比对得到规律：
  isa / metaclass isa / __objc_classrefs  -> auth=1, key=2, addrDiv=1, diversity=0x6AE1
  class 的 superclass 字段                -> auth=1, key=2, addrDiv=1, diversity=0xB5AB
  __objc_superrefs / __objc_protolist / selrefs -> 保持普通指针（Apple 也是这样）

我们的 clang/ld 把这些位全写成 0，于是 objc 在 readClass 里做指针认证时
拿到被破坏的指针 -> EXC_BAD_ACCESS(SIGBUS)，设置页点开即闪退。

脚本原地改写这些槽，保留 target / bind ordinal / next 位。改完必须重新 ldid -S。
"""
import struct, sys, os

DIV_ISA = 0x6AE1
DIV_SUPER = 0xB5AB
KEY_OBJC_ISA = 2
AUTH = 1 << 63
BIND = 1 << 62
ADDRDIV = 1 << 48


def fat_slices(d):
    if struct.unpack('>I', d[:4])[0] == 0xcafebabe:
        n = struct.unpack('>I', d[4:8])[0]
        out = []
        for i in range(n):
            cpu, sub, off, size = struct.unpack('>IIII', d[8+i*20:8+i*20+16])
            out.append((cpu, sub, off, size))
        return out
    return [(struct.unpack('<I', d[4:8])[0], 0, 0, len(d))]


def parse(d, base):
    ncmds = struct.unpack('<I', d[base+16:base+20])[0]
    p = base + 32
    segs, secs, fixups = [], [], None
    for _ in range(ncmds):
        cmd, sz = struct.unpack('<II', d[p:p+8])
        if cmd == 0x19:
            name = d[p+8:p+24].rstrip(b'\0').decode()
            vm, vs, fo, fs = struct.unpack('<QQQQ', d[p+24:p+56])
            nsec = struct.unpack('<I', d[p+64:p+68])[0]
            q = p + 72
            for _ in range(nsec):
                sn = d[q:q+16].rstrip(b'\0').decode()
                sg = d[q+16:q+32].rstrip(b'\0').decode()
                addr, size = struct.unpack('<QQ', d[q+32:q+48])
                secs.append((sg, sn, addr, size))
                q += 80
            segs.append((name, vm, vs, fo, fs))
        elif cmd == 0x80000034:
            fixups = (struct.unpack('<I', d[p+8:p+12])[0], struct.unpack('<I', d[p+12:p+16])[0])
        p += sz
    return segs, secs, fixups


def vm2file(segs, vm):
    for nm, va, vs, fo, fs in segs:
        if vs and va <= vm < va+vs:
            return fo + (vm-va)
    return None


def section_of(secs, vm):
    for sg, sn, a, sz in secs:
        if a <= vm < a+sz:
            return sn
    return None


def patch_slice(buf, base, label):
    segs, secs, fixups = parse(buf, base)
    if not fixups:
        print('  [%s] 无 chained fixups，跳过' % label)
        return
    do, ds = fixups
    h = buf[base+do:base+do+ds]
    ver, starts, ioff, soff, icount, ifmt, sfmt = struct.unpack('<7I', h[:28])
    sc = struct.unpack('<I', h[starts:starts+4])[0]

    # 1) 先走一遍所有 chain，建立 slot -> value
    pages = []
    for i in range(sc):
        o = struct.unpack('<I', h[starts+4+i*4:starts+8+i*4])[0]
        if o == 0 or i >= len(segs):
            continue
        b = starts+o
        size, psz, pf = struct.unpack('<IHH', h[b:b+8])
        pc = struct.unpack('<H', h[b+20:b+22])[0]
        for pi in range(pc):
            st = struct.unpack('<H', h[b+22+pi*2:b+24+pi*2])[0]
            if st != 0xFFFF and not (st & 0x8000):
                pages.append((i, pi, st, psz))
    slot = {}
    for i, pi, st, psz in pages:
        a = segs[i][1] + pi*psz + st*4
        for _ in range(50000):
            fo = vm2file(segs, a)
            if fo is None:
                break
            v = struct.unpack('<Q', buf[base+fo:base+fo+8])[0]
            slot[a] = v
            nxt = (v >> 51) & 0x7FF
            if nxt == 0:
                break
            a += nxt*8

    # 2) class / metaclass 结构体地址表
    classes = []
    for sg, sn, a, sz in secs:
        if sn == '__objc_classlist':
            for k in range(sz//8):
                e = slot.get(a+k*8)
                if e is None or (e >> 62) & 1:
                    continue
                classes.append(e & 0xffffffff)
    metas = []
    for c in classes:
        v = slot.get(c)
        if v is not None and not (v >> 62) & 1:
            metas.append(v & 0xffffffff)

    # 3) 需要签名的槽 -> diversity
    want = {}
    for c in classes:
        want[c] = DIV_ISA                      # metaclass 指针（rebase 或 bind）
        want[c+8] = DIV_SUPER                  # superclass
    for m in metas:
        want[m] = DIV_ISA                      # metaclass 的 isa
        want[m+8] = DIV_SUPER                  # metaclass 的 superclass
    for sg, sn, a, sz in secs:
        # __objc_classrefs 必须保持普通指针：clang 直接 ldr 出来后立刻 msgSend，
        # 没有认证动作，写成签名指针反而会把 PAC 位当成地址用（3.9.6 就是这么崩的）。
        if sn == '__cfstring':
            for k in range(sz//8):
                v = slot.get(a+k*8)
                if v is not None and (v >> 62) & 1:      # 只签 isa（bind），字符串指针保持普通
                    want[a+k*8] = DIV_ISA

    patched = 0
    for vm, div in want.items():
        v = slot.get(vm)
        if v is None:
            continue
        nxt = (v >> 51) & 0x7FF
        if (v >> 62) & 1:                      # bind
            ordinal = v & 0xFFFFFF
            newv = (ordinal & 0xFFFFFF) | (div << 32) | ADDRDIV | (KEY_OBJC_ISA << 49) | (nxt << 51) | BIND | AUTH
        else:                                  # rebase
            target = v & 0xFFFFFFFF
            if target == 0:
                continue
            newv = (target & 0xFFFFFFFF) | (div << 32) | ADDRDIV | (KEY_OBJC_ISA << 49) | (nxt << 51) | AUTH
        fo = vm2file(segs, vm)
        if fo is None:
            continue
        buf[base+fo:base+fo+8] = struct.pack('<Q', newv)
        slot[vm] = newv
        patched += 1
    print('  [%s] classes=%d metas=%d 已签名槽=%d' % (label, len(classes), len(metas), patched))


def main(path):
    d = bytearray(open(path, 'rb').read())
    for cpu, sub, off, size in fat_slices(d):
        if sub != 0x80000002:
            continue
        patch_slice(d, off, 'arm64e')
    open(path, 'wb').write(d)
    print('写好', path, os.path.getsize(path), 'bytes')


if __name__ == '__main__':
    main(sys.argv[1])
