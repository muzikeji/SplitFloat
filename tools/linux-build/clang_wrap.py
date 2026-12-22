#!/usr/bin/env python3
"""theos 的 clang 包装：改用自建 Apple ld64（arm64e + chained fixups），
并用 tbd2stub 生成的 stub 库替代 SDK 里的 .tbd 文本存根（Linux 版 ld64 无 TAPI）。
只在链接阶段替换 -F/-L，编译阶段保持 SDK 的 framework 头搜索路径不变。"""
import sys, subprocess

SDK_MARK = '/theos/sdks/'
STUB_FW = '/home/user/sdk_stubs/fw'
STUB_LIB = '/home/user/sdk_stubs/lib'
LD = '/home/user/build_shim/ld64'

args = sys.argv[1:]
linking = any(a in ('-dynamiclib', '-bundle', '-execute') for a in args)

out = []
i = 0
while i < len(args):
    a = args[i]
    if linking and a == '-F' and i + 1 < len(args) and SDK_MARK in args[i + 1]:
        i += 2
        continue
    if linking and a == '-L' and i + 1 < len(args) and SDK_MARK in args[i + 1]:
        i += 2
        continue
    if linking and a.startswith('-F') and SDK_MARK in a:
        i += 1
        continue
    if linking and a.startswith('-L') and SDK_MARK in a:
        i += 1
        continue
    out.append(a)
    i += 1

cmd = ['/usr/bin/clang-15', '-fuse-ld=' + LD, '-Wno-unused-command-line-argument']
if linking:
    cmd += ['-F' + STUB_FW, '-L' + STUB_LIB, '-Wl,-fixup_chains']
sys.exit(subprocess.call(cmd + out))
