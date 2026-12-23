# Linux 侧出包脚本（arm64e + chained fixups + ObjC isa ptrauth 修复）

## 为什么需要这些脚本

Apple 的 Xcode 链接器会把 **ObjC class 的 `isa` 指针**签成
`auth=1, key=2 (ptrauth_key_objc_isa), addrDiv=1, diversity=0x6AE1`（所有 class、所有 Apple 构建的 arm64e 二进制里都是这组常量）。

Linux 侧 clang/ld64 产出的二进制里这些位全是 0。于是 iOS 上 objc 在
`readClass()` 里对这个 isa 做 ptrauth 认证时拿到被破坏的指针 →
`EXC_BAD_ACCESS (SIGBUS)`，表现为**设置页点开 MuziSplit 立即闪退**
（崩溃栈：`readClass → map_images_nolock → dlopen → -[PSListController lazyLoadBundle:]`）。

## 出包步骤

```bash
export THEOS=/home/user/theos
cd SplitFloat
make clean && make package THEOS_PACKAGE_SCHEME=roothide FINALPACKAGE=1 -j2

# 关键：签名 isa 槽（必须在 ldid 之前）
python3 tools/linux-build/sign_objc_isa.py \
  prefs/.theos/obj/SplitFloatPrefs.bundle/SplitFloatPrefs
# 然后重新签名
ldid -S prefs/.theos/obj/SplitFloatPrefs.bundle/SplitFloatPrefs
```

`sign_objc_isa.py` 只改 `__objc_classlist` 里每个 class 结构体的第一个 8 字节
（isa 槽），保留 target / next 位，只写入 key=2、addrDiv=1、diversity=0x6AE1。
patch 后必须重新 `ldid -S`，否则签名失效。

## 校验

```bash
python3 tools/linux-build/objc_check.py <二进制> 3.9.4
```
期望：`classes resolved OK: N`（N = class 个数），并且逐个 isa 槽为
`auth=1 key=2 addrdiv=1 div=0x6ae1`。

## 其它已知坑（别再试）

- `ld64.lld` 产 arm64e → 真机 `bad bind opcode 0x00`
- 纯 arm64 包 → `incompatible architecture (have 'arm64', need 'arm64e')`
- `-nostdlib` + `dynamic_lookup` 的无依赖包 → SpringBoard 黑屏
- 经典 bind（`-no_fixup_chains`）arm64e → 同样报 bad bind opcode
