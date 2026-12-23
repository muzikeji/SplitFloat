#!/usr/bin/env python3
"""模拟 dyld chained fixup，然后遍历 __objc_classlist 验证每个 class 的 isa/name 是否合法。"""
import struct, sys

PF_64_OFFSET = 6
PF_ARM64E = 12

def load(path):
    d = open(path, 'rb').read()
    m = struct.unpack('>I', d[:4])[0]
    if m == 0xcafebabe:
        n = struct.unpack('>I', d[4:8])[0]
        cand = []
        for i in range(n):
            cpu = struct.unpack('>I', d[8+i*20:8+i*20+4])[0]
            sub = struct.unpack('>I', d[8+i*20+4:8+i*20+8])[0]
            cand.append((cpu, sub, struct.unpack('>I', d[8+i*20+8:8+i*20+12])[0]))
        off = cand[-1][2]
    else:
        off = 0
    nc = struct.unpack('<I', d[off+16:off+20])[0]
    p2 = off+32
    segs, sect, blob = [], [], None
    for _ in range(nc):
        c, s = struct.unpack('<II', d[p2:p2+8])
        if c == 0x19:
            nm = d[p2+8:p2+24].rstrip(b'\0').decode()
            vm, vs, fo, fs = struct.unpack('<QQQQ', d[p2+24:p2+56])
            nsec = struct.unpack('<I', d[p2+64:p2+68])[0]
            sp = p2+72
            secs = []
            for _ in range(nsec):
                sn = d[sp:sp+16].rstrip(b'\0').decode()
                sg = d[sp+16:sp+32].rstrip(b'\0').decode()
                addr, size, soff = struct.unpack('<QQI', d[sp+32:sp+52])
                secs.append((sn, sg, addr, size, soff))
                sp += 80
            segs.append((nm, vm, vs, fo, fs))
            sect.append((nm, secs))
        if c == 0x80000034:
            blob = (struct.unpack('<I', d[p2+8:p2+12])[0], struct.unpack('<I', d[p2+12:p2+16])[0])
        p2 += s
    return d, off, segs, sect, blob

def vm2file(segs, vm):
    for nm, va, vs, fo, fs in segs:
        if va <= vm < va+vs and vs:
            return fo + (vm-va)
    return None

def apply_fixups(d, off, segs, blob, verbose=False):
    """返回 dict: vmaddr -> 修复后的 8 字节值；仅处理有 starts 的段。"""
    do, ds = blob
    h = d[off+do:off+do+ds]
    ver, starts, ioff, soff, icount, ifmt, sfmt = struct.unpack('<7I', h[:28])
    sc = struct.unpack('<I', h[starts:starts+4])[0]
    imports = []
    for i in range(icount):
        if ifmt == 1:   # DYLD_CHAINED_IMPORT: 4 字节
            v = struct.unpack('<I', h[ioff+i*4:ioff+i*4+4])[0]
            lib = v & 0xFF
            noff = v >> 9
        elif ifmt == 2:  # IMPORT_ADDEND
            v = struct.unpack('<Q', h[ioff+i*8:ioff+i*8+8])[0]
            lib = v & 0xFF
            noff = (v >> 9) & 0x7FFFFF
        else:            # IMPORT_ADDEND64
            v = struct.unpack('<Q', h[ioff+i*16:ioff+i*16+8])[0]
            lib = v & 0xFFFF
            noff = (v >> 32) & 0xFFFFFFFF
        imports.append(('bind', lib, h[soff+noff:h.index(b'\0', soff+noff)].decode()))
    img_lo = min(s[1] for s in segs if s[2])
    fixed = {}
    stats = {'rebase': 0, 'bind': 0, 'authbind': 0}
    for i in range(sc):
        o = struct.unpack('<I', h[starts+4+i*4:starts+8+i*4])[0]
        if o == 0 or i >= len(segs):
            continue
        base = starts+o
        size, psz, pf = struct.unpack('<IHH', h[base:base+8])
        seg_off = struct.unpack('<Q', h[base+8:base+16])[0]
        pc = struct.unpack('<H', h[base+20:base+22])[0]
        name, vmaddr, vmsize, foff, fsize = segs[i]
        stride = 8 if pf in (PF_ARM64E,) else 4
        for pi in range(pc):
            st = struct.unpack('<H', h[base+22+pi*2:base+24+pi*2])[0]
            if st == 0xFFFF:
                continue
            if st & 0x8000:
                print('  page %d multi-start, skipped' % pi)
                continue
            slot_vm = segs[i][1] + pi*psz + st*4
            guard = 0
            while True:
                guard += 1
                if guard > 20000:
                    print('  !! chain too long in seg', name); break
                fo = vm2file(segs, slot_vm)
                if fo is None:
                    print('  !! slot %#x unmapped' % slot_vm); break
                val = struct.unpack('<Q', d[off+fo:off+fo+8])[0]
                nxt = (val >> 51) & 0x7FF
                isbind = (val >> 62) & 1
                auth = (val >> 63) & 1
                if isbind:
                    ordv = val & 0xFFFFFF
                    if auth:
                        stats['authbind'] += 1
                    else:
                        stats['bind'] += 1
                    if ordv >= len(imports):
                        print('  !! bad ordinal %d at %#x' % (ordv, slot_vm))
                    fixed[slot_vm] = ('bind', ordv, val)
                else:
                    stats['rebase'] += 1
                    if auth:
                        tgt = val & ((1 << 32)-1)
                    else:
                        tgt = val & ((1 << 43)-1)
                        high8 = (val >> 43) & 0xFF
                        if high8:
                            tgt |= high8 << 56
                    fixed[slot_vm] = ('rebase', tgt, val)
                if nxt == 0:
                    break
                slot_vm += nxt*stride
    return fixed, imports, stats

def main(path, label):
    d, off, segs, sect, blob = load(path)
    print('==', label)
    for nm, va, vs, fo, fs in segs:
        print('   %-13s vm=%#x size=%#x' % (nm, va, vs))
    if not blob:
        print('   no chained fixups'); return
    fixed, imports, stats = apply_fixups(d, off, segs, blob)
    print('   fixups applied: %s  imports=%d' % (stats, len(imports)))
    # 找 __objc_classlist
    cl = None
    for segname, secs in sect:
        for sn, sg, addr, size, soff in secs:
            if sn == '__objc_classlist':
                cl = (sg, addr, size, soff)
    if not cl:
        print('   no __objc_classlist'); return
    sg, addr, size, soff = cl
    print('   __objc_classlist %s addr=%#x size=%#x entries=%d' % (sg, addr, size, size//8))
    ok = 0
    for i in range(size//8):
        sl = addr + i*8
        e = fixed.get(sl)
        if e is None:
            raw = struct.unpack('<Q', d[off+vm2file(segs, sl):off+vm2file(segs, sl)+8])[0]
            print('   !! entry %d not in any chain (raw=%016x)' % (i, raw))
            continue
        kind, tgt, raw = e
        if kind != 'rebase':
            print('   !! entry %d is %s' % (i, kind)); continue
        fo = vm2file(segs, tgt)
        if fo is None:
            print('   !! entry %d target %#x unmapped' % (i, tgt)); continue
        try:
            isa, sup, cache, vt, data = struct.unpack('<5Q', d[off+fo:off+fo+40])
        except struct.error:
            print('   !! entry %d truncated' % i); continue
        # data 指针需要 fixup（在 __DATA_CONST，可直接读链条结果）
        de = fixed.get(tgt+32)
        dptr = de[1] if de and de[0] == 'rebase' else data
        name = None
        fo2 = vm2file(segs, dptr)
        if fo2 is None:
            print('   !! class@%#x data=%#x (%016x) unmapped' % (tgt, dptr, data))
            continue
        flags, ioff2, ioff3, ioff4, ioff5 = struct.unpack('<5I', d[off+fo2:off+fo2+20])
        nptr = struct.unpack('<Q', d[off+fo2+24:off+fo2+32])[0]
        ne = fixed.get(dptr+24)
        if ne and ne[0] == 'rebase':
            nptr = ne[1]
        fno = vm2file(segs, nptr)
        if fno is None:
            print('   !! class@%#x nameptr %#x unmapped' % (tgt, nptr)); continue
        end = d.index(b'\0', off+fno)
        name = d[off+fno:end].decode('utf-8', 'replace')
        if not name or not name[0].isalpha():
            print('   !! class@%#x weird name %r' % (tgt, name[:20])); continue
        ok += 1
    print('   classes resolved OK: %d' % ok)

if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else sys.argv[1])
