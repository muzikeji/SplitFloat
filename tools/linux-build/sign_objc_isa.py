#!/usr/bin/env python3
"""给 arm64e slice 的 __objc_classlist 各 class 的 isa 槽补上正确的 ptrauth 签名参数。

Apple 的 ld/clang 会把 ObjC class 的 isa 指针签成
  auth=1, key=2 (ptrauth_key_objc_isa), addrDiv=1, diversity=0x6AE1
（在 Apple 构建的 arm64e 二进制里，所有 class、所有镜像都是这一组常量）。
Linux 侧工具链产出的二进制里这些位是 0，于是 objc 在 readClass 里做
ptrauth 认证时拿到被破坏的指针 -> SIGBUS（设置页点开即闪退）。

本脚本在链接后原地重写这些槽（保留 target/next 位，只改 key/diversity/auth），
之后必须重新 ldid 签名。
"""
import struct, sys, os

AUTH_DIV = 0x6AE1
KEY_OBJC_ISA = 2
AUTH_BIT = 1 << 63
BIND_BIT = 1 << 62
ADDRDIV_BIT = 1 << 48


def fat_slices(d):
    if struct.unpack('>I', d[:4])[0] == 0xcafebabe:
        n = struct.unpack('>I', d[4:8])[0]
        out = []
        for i in range(n):
            cpu = struct.unpack('>I', d[8+i*20:8+i*20+4])[0]
            sub = struct.unpack('>I', d[8+i*20+4:8+i*20+8])[0]
            off = struct.unpack('>I', d[8+i*20+8:8+i*20+12])[0]
            size = struct.unpack('>I', d[8+i*20+12:8+i*20+16])[0]
            out.append((cpu, sub, off, size))
        return out
    return [(struct.unpack('<I', d[4:8])[0], 0, 0, len(d))]


def parse(d, base):
    ncmds = struct.unpack('<I', d[base+16:base+20])[0]
    p = base + 32
    segs, sect, fixups = [], {}, None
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
                sect.setdefault(sn, []).append((sg, addr, size))
                q += 80
            segs.append((name, vm, vs, fo, fs))
        elif cmd == 0x80000034:
            fixups = (struct.unpack('<I', d[p+8:p+12])[0], struct.unpack('<I', d[p+12:p+16])[0])
        p += sz
    return segs, sect, fixups


def vm2file(segs, vm):
    for nm, va, vs, fo, fs in segs:
        if vs and va <= vm < va+vs:
            return fo + (vm-va)
    return None


def patch_slice(buf, base, label):
    segs, sect, fixups = parse(buf, base)
    if not fixups:
        print('  [%s] 无 chained fixups，跳过' % label)
        return 0
    do, ds = fixups
    h = buf[base+do:base+do+ds]
    ver, starts, ioff, soff, icount, ifmt, sfmt = struct.unpack('<7I', h[:28])
    sc = struct.unpack('<I', h[starts:starts+4])[0]
    # 段内每个 page 的 chain 起点
    chain_pages = []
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
                chain_pages.append((i, pi, st, psz))

    # 收集所有 class / metaclass 的 isa 槽地址（vm）
    def walk_chains():
        seen = {}
        for i, pi, st, psz in chain_pages:
            slot = segs[i][1] + pi*psz + st*4
            for _ in range(50000):
                fo = vm2file(segs, slot)
                if fo is None:
                    break
                v = struct.unpack('<Q', buf[base+fo:base+fo+8])[0]
                seen[slot] = v
                nxt = (v >> 51) & 0x7FF
                if nxt == 0:
                    break
                slot += nxt*8
        return seen

    slots = walk_chains()
    # classlist 里的每个 class 结构体的首字段就是 isa
    n = 0
    for sg, addr, size in sect.get('__objc_classlist', []):
        for k in range(size//8):
            v = slots.get(addr+k*8)
            if v is None:
                continue
            target = v & 0xffffffff
            n += 1
    patched = 0
    for sg, addr, size in sect.get('__objc_classlist', []):
        for k in range(size//8):
            e = slots.get(addr+k*8)
            if e is None or (e >> 62) & 1:      # 只处理 rebase
                continue
            cls = e & 0xffffffff
            if cls == 0:
                continue
            for isa_vm in (cls,):
                v = slots.get(isa_vm)
                if v is None:
                    continue
                if (v >> 62) & 1:                # 不该是 bind
                    continue
                target = v & 0xffffffff
                nxt = (v >> 51) & 0x7FF
                newv = (target & 0xffffffff) | (AUTH_DIV << 32) | ADDRDIV_BIT | (KEY_OBJC_ISA << 49) | (nxt << 51) | AUTH_BIT
                fo = vm2file(segs, isa_vm)
                buf[base+fo:base+fo+8] = struct.pack('<Q', newv)
                slots[isa_vm] = newv
                patched += 1
    print('  [%s] classlist=%d，已签名 isa 槽=%d' % (label, n, patched))
    return patched


def main(path):
    d = bytearray(open(path, 'rb').read())
    for cpu, sub, off, size in fat_slices(d):
        label = 'arm64e' if sub == 0x80000002 else ('arm64' if sub == 0 else 'sub=%#x' % sub)
        if sub != 0x80000002:
            continue
        patch_slice(d, off, label)
    open(path, 'wb').write(d)
    print('写好', path, os.path.getsize(path), 'bytes')


if __name__ == '__main__':
    main(sys.argv[1])
