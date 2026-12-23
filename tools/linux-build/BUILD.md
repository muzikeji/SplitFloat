# Linux 侧出包脚本（arm64e + chained fixups + ObjC isa ptrauth 修复）

## 为什么需要这些脚本

Apple 的 Xcode 链接器会给 ObjC 结构体里的指针补 ptrauth 签名参数（对照 3.8.1 真机可用二进制的全部 18 个 class 得到）：

| 槽位 | auth | key | addrDiv | diversity |
|---|---|---|---|---|
| class 的 `isa`（rebase） | 1 | 2 | 1 | `0x6AE1` |
| class 的 `superclass`（bind） | 1 | 2 | 1 | `0xB5AB` |
| metaclass 的 `superclass`（bind） | 1 | 2 | 1 | `0xB5AB` |
| `__cfstring` 的 isa（bind） | 1 | 2 | 1 | `0x6AE1`（字符串指针本身保持普通） |
| `__objc_const` 的 baseMethods | 1 | 2 | 1 | `0xC310`（clang 会自己发，无需补） |
| metaclass 的 `isa`（bind） | 1 | 2 | 1 | `0x6AE1` |
| `__objc_classrefs` 各项 | **0（必须普通指针）** | - | - | - |
| `__objc_superrefs` / `__objc_protolist` | 0 | - | - | -（Apple 也是普通指针） |

> 注意：`__objc_classrefs` **不能**签名。clang 生成的是 `ldr x0, [classref]` 后直接 `objc_msgSend`，
> 中间没有任何认证动作；写成带 PAC 的指针后会被当成非法对象 -> `objc_msgSend +8` 段错误（3.9.6 实测）。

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
python3 tools/linux-build/sign_objc_ptrauth.py \
  prefs/.theos/obj/SplitFloatPrefs.bundle/SplitFloatPrefs
# 然后重新签名
ldid -S prefs/.theos/obj/SplitFloatPrefs.bundle/SplitFloatPrefs
```

`sign_objc_ptrauth.py` 只改 `__objc_classlist` 里每个 class 结构体的第一个 8 字节
（isa 槽），保留 target / next 位，只写入 key=2、addrDiv=1、diversity=0x6AE1。
patch 后必须重新 `ldid -S`，否则签名失效。

## 校验

```bash
python3 tools/linux-build/objc_check.py <二进制> 3.9.4
```
期望：21 个槽（7 isa + 7 super + 7 meta.isa）全部 `auth=1 key=2 addrdiv=1`，classrefs 全部 `0x6AE1`；`classes resolved OK: N`（N = class 个数），并且逐个 isa 槽为
`auth=1 key=2 addrdiv=1 div=0x6ae1`。

## 其它已知坑（别再试）

- `ld64.lld` 产 arm64e → 真机 `bad bind opcode 0x00`
- 纯 arm64 包 → `incompatible architecture (have 'arm64', need 'arm64e')`
- `-nostdlib` + `dynamic_lookup` 的无依赖包 → SpringBoard 黑屏
- 经典 bind（`-no_fixup_chains`）arm64e → 同样报 bad bind opcode
