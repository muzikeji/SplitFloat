#!/usr/bin/env python3
"""把 Apple .tbd 文本存根转成真实的 Mach-O stub dylib（只含符号表，无代码）。
用途：在不支持 TAPI 的 Linux 版 ld64 上，用来满足 -lfoo / -framework Foo 的链接需求。
输出 32 位对齐的 universal（arm64 + arm64e）文件，install-name 取自 tbd。"""
import struct, re, sys, os

PAGE = 0x1000
ARM64 = (0x0100000C, 0x00000000)
ARM64E = (0x0100000C, 0x80000002)

def parse_tbd(path):
    txt = open(path, encoding='utf-8', errors='ignore').read()
    m = re.search(r"install-name:\s*'([^']+)'", txt)
    if not m:
        return None, []
    install = m.group(1)
    syms = set()
    pat = r'(symbols|weak-symbols|thread-local-symbols|objc-classes|objc-ivars|objc-eh-types):\s*\[(.*?)\]'
    for kind, body in re.findall(pat, txt, re.S):
        for it in body.split(','):
            it = it.strip().strip("'\"")
            if not it:
                continue
            if kind in ('symbols', 'weak-symbols', 'thread-local-symbols'):
                syms.add(it)
            elif kind == 'objc-classes':
                syms.add('_OBJC_CLASS_$_' + it)
                syms.add('_OBJC_METACLASS_$_' + it)
            elif kind == 'objc-ivars':
                syms.add('_OBJC_IVAR_$_' + it)
            elif kind == 'objc-eh-types':
                syms.add('_OBJC_EHTYPE_$_' + it)
    return install, sorted(syms)


def build_slice(cputype, cpusub, install, symbols):
    # 字符串表 / 符号表
    strtab = bytearray(b'\x00')
    offs = []
    for s in symbols:
        offs.append(len(strtab))
        strtab += s.encode() + b'\x00'
    symtab = bytearray()
    for o in offs:
        symtab += struct.pack('<IBBHQ', o, 0x0f, 1, 0, 0)  # N_SECT|N_EXT, sect 1
    symsz, strsz = len(symtab), len(strtab)

    idname = install.encode() + b'\x00'
    idname += b'\x00' * ((8 - len(idname) % 8) % 8)

    cmdsize = 32 + (72 + 80) + 72 + (24 + len(idname)) + 24 + 80
    if cmdsize > PAGE:
        raise SystemExit('load commands too big for one page: %s' % install)

    seg_text = struct.pack('<II16sQQQQiiII', 0x19, 72 + 80, b'__TEXT', 0, PAGE, 0, PAGE, 7, 5, 1, 0)
    sect_text = struct.pack('<16s16sQQIIIIIIII', b'__text', b'__TEXT', 0, 8, cmdsize, 0, 0, 0,
                            0x80000400, 0, 0, 0)
    linkedit_size = symsz + strsz
    seg_link = struct.pack('<II16sQQQQiiII', 0x19, 72, b'__LINKEDIT', PAGE,
                           (linkedit_size + PAGE - 1) // PAGE * PAGE,
                           PAGE, linkedit_size, 7, 1, 0, 0)
    lc_id = struct.pack('<IIIIII', 0xD, 24 + len(idname), 24, 0, 0, 0) + idname
    lc_sym = struct.pack('<IIIIII', 0x2, 24, PAGE, len(symbols), PAGE + symsz, strsz)
    lc_dysym = struct.pack('<IIIIIIIIIIIIIIIIIIII', 0xB, 80, 0, 0, 0, len(symbols), len(symbols), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    allcmds = seg_text + sect_text + seg_link + lc_id + lc_sym + lc_dysym
    assert len(allcmds) == cmdsize - 32, (len(allcmds), cmdsize)

    hdr = struct.pack('<IIIIIIII', 0xFEEDFACF, cputype, cpusub, 6, 5, len(allcmds), 0x85, 0)
    head = hdr + allcmds
    head += b'\x00' * (PAGE - len(head))
    return head + bytes(symtab) + bytes(strtab)


def main():
    outdir = sys.argv[1]
    os.makedirs(outdir, exist_ok=True)
    for path in sys.argv[2:]:
        install, symbols = parse_tbd(path)
        if not install:
            print('SKIP (no install-name):', path)
            continue
        name = os.path.basename(path)
        if name.endswith('.tbd'):
            name = name[:-4] + '.dylib'
        s1 = build_slice(ARM64[0], ARM64[1], install, symbols)
        s2 = build_slice(ARM64E[0], ARM64E[1], install, symbols)
        off1 = 0x4000
        off2 = off1 + ((len(s1) + 0x3FFF) // 0x4000) * 0x4000
        fat = struct.pack('>II', 0xCAFEBABE, 2)
        fat += struct.pack('>IIIII', ARM64[0], ARM64[1], off1, len(s1), 14)
        fat += struct.pack('>IIIII', ARM64E[0], ARM64E[1], off2, len(s2), 14)
        blob = bytearray(fat)
        blob += b'\x00' * (off1 - len(blob))
        blob += s1
        blob += b'\x00' * (off2 - len(blob))
        blob += s2
        open(os.path.join(outdir, name), 'wb').write(blob)
        print('%-28s %6d syms  %s' % (name, len(symbols), install))


if __name__ == '__main__':
    main()
