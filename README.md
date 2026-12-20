# SplitFloat

![Build](https://github.com/muzikeji/SplitFloat/actions/workflows/build.yml/badge.svg)

iOS 15～17（Dopamine / roothide，实测目标 iOS 16.x、17.x）的**悬浮窗（小窗）**越狱插件。
不新建场景，而是把 App **已经在跑的 `FBScene` 图层**挂进 SpringBoard 里一个可拖动缩放的窗口，
所以画面是真的 App 画面（不再是黑屏），键盘、相机这类独立图层也能一起跟过来。

## 功能

| 功能 | 说明 |
| --- | --- |
| 唤出选择器 | 右缘细把手点一下；或桌面多指双击（可在设置里改 2/3/4 指） |
| 开小窗 | 选择器里点 App，有进程就直接挂图层；冷启动则先挂起态拉起再挂 |
| 移动 / 吸附 | 拖标题栏，松手自动吸附左右边缘 |
| 缩放 | 拖右下角手柄，最小 160×200；内部画面按整屏渲染后等比缩放，不重排 App |
| 收起 / 全屏 / 关闭 | 双击标题栏收起，`⤢` 全屏，`✕` 关闭（可选顺手结束 App） |
| 多开 | 不同 App 可同时开多个小窗 |
| 键盘 | 小窗内点输入框，键盘以外部图层窗口浮在最上层，可正常打字 |
| 相机 | 相机预览作为外部图层一起宿主，扫码/拍照界面可见 |
| 设置 | 「设置 → SplitFloat」里调尺寸、把手、手势、层级、关闭行为 |

## 版本变更

**1.6.0 —— 补上最关键的一环：场景保活（参考 34306/MilkyWayReborn）**

之前所有失败的共同根因：App 退到后台，系统会把它的场景「去激活」，渲染图层被拆掉，
于是小窗拿到的场景里图层数是 0 —— 黑屏。上游的做法是直接拦住这个去激活：

- `%hook FBScene -updateSettings:withTransitionContext:completion:`：对被托管的场景
  一律强制 `foreground = YES`。
- `%hook UIMutableApplicationSceneSettings -setDeactivationReasons:`：对被托管的场景
  把去激活原因改成 `0`，场景就一直保持活跃、图层不掉。
- 打开小窗前先登记保活（keep-alive 定时器 + RBS 进程断言 + SIGCONT），
  关窗再解除。

**1.5.0 —— 内置自检页**

选择器底部新增「设置 / 自检」；自检页直接显示：场景是否找到、`isActive`、
`settings.isForeground`、`layerManager`、`layers` 数量、保活 hook 是否装上、最近日志。
手机上截图即可定位问题，不用连电脑。

**1.4.0 —— 点 App 就直接开窗（没运行会自动拉起）**

- 选择器里点任意 App 就开小窗：已在运行直接挂图层；没运行会**自动拉起**，
  先走挂起态（不打断你正在用的界面），拿不到场景再前台拉一次，挂好后自动回桌面。
- 图层获取改成多路径（`layerManager.layers` / `_layerManager` / `_uiPresentationManager`），
  并在拿到场景后持续重试到出画面（0.2～3.4 秒共 6 次），修「场景拿到了但没有图层」。

**1.3.0 —— 自带设置面板 + 把手更好点**

- 设置不再依赖「设置 App」里的条目：**长按右缘把手 0.5 秒**，或点选择器右上角齿轮，
  直接弹出插件自己的设置面板（尺寸、把手、手势、外部图层、层级、关闭行为、恢复默认）。
- 把手触摸区从 14pt 加宽到 44pt，可见把手仍是一细条，误触/点不中基本消失。
- 把手层级固定高于小窗，不会被小窗盖住而点不到。

**1.2.0 —— 不再抢你的界面 + 关窗不崩 + 放大=原生**

- 点 App 不再主动拉起它（之前会把你的界面顶掉，还会因为场景还没建好而黑屏）。
  现在只接管**已经在运行**的 App 的场景；没运行的会明确提示「先从桌面打开一次」。
- 关闭小窗时先 `invalidate` 图层容器再释放，修掉退出时的 safe mode 崩溃。
- 图层不再长期轮询，改为开窗后补同步 4 次（0.25/0.6/1.2/2.4s），图层到位自动撤掉提示。
- `⤢` 改为**切回 App 原生全屏显示**，不再把小窗撑满屏，也就不会被圆角/灵动岛挡住按钮。

**1.1.0 —— 抓真实场景图层 + 设置面板 + 键盘/相机**

- 修复 1.0 的致命问题：自己 `createScene` 出来的场景没有任何渲染方，必然是黑屏。
  改为抓 App 真实场景：`SBSceneManager` 多策略找 `FBScene` → `_UISceneLayerHostContainerView`
  逐层 `_createHostViewForLayer:` 建宿主视图 → 贴进小窗，每 0.4s 同步一次图层增删。
- 键盘、相机、Alert 这类 `_UIExternalSceneLayerHostView` 走独立的穿透窗口（level 9200000），
  否则会被小窗裁剪掉。
- 保活：场景设置回推 `setForeground:` + 1s 定时 keep-alive + `RBSAssertion`（BackgroundUI）
  防止被系统挂起；关闭时释放断言。
- 新增 PreferenceLoader 设置面板；参数不再只能改头文件。
- 小窗内容按整屏尺寸渲染再等比缩放，App 不会因为窗口小而重排。

**1.0.0** —— 首个版本（自建场景方案，会黑屏，已被 1.1.0 取代）。

## 目录结构

```
SplitFloat/
├── Makefile                  # Theos 工程，THEOS_PACKAGE_SCHEME=roothide
├── control                   # deb 元信息（Version 1.1.0）
├── SplitFloat.plist          # 只注入 com.apple.springboard
├── Tweak.xm                  # 启动初始化 + 桌面手势补挂
├── layout/Library/PreferenceLoader/Preferences/SplitFloat.plist
├── prefs/                    # 设置面板 bundle（SplitFloatPrefs）
│   ├── SFRootListController.h/.m
│   └── Resources/Root.plist
├── src/SFSettingsViewController.h/.m     # 插件内置设置面板
├── src/SFDiagnostics.h/.m                # 自检数据
├── src/SFDiagnosticsViewController.h/.m  # 自检页
└── src/
    ├── SFConfig.h            # 默认参数、窗口层级、手势常量
    ├── SFPreferences.h/.m    # CFPreferences 读写 + 变更通知
    ├── SFPrivateAPI.h        # FrontBoard / SpringBoard / RBS 最小私有声明
    ├── SFUtil.h/.m           # 屏幕尺寸、安全区、窗口枚举
    ├── SFAppInfo.h/.m        # App 模型 + 图标
    ├── SFAppListProvider.h/.m# 枚举用户 App、最近使用排序
    ├── SFAppPickerViewController.h/.m
    ├── SFSceneRegistry.h/.m  # 找 scene、回推前台态、保活、RBS 断言、启动/回桌面
    ├── SFSceneHost.h/.m      # 场景图层宿主 + 定时同步
    ├── SFExternalLayerWindow.h/.m # 键盘/相机等外部图层窗口
    ├── SFFloatingWindow.h/.m # 小窗窗口与交互
    ├── SFEdgeHandleWindow.h/.m
    └── SFWindowManager.h/.m  # 总控
```

## 编译

```bash
export THEOS=/opt/theos
cd SplitFloat
make package THEOS_PACKAGE_SCHEME=roothide FINALPACKAGE=1
```

产物：`packages/com.muzikeji.splitfloat_1.1.0_iphoneos-arm64.deb`（tweak + prefs bundle 一起打进去）。

## CI（GitHub Actions）

`.github/workflows/build.yml`：runner `macos-15`（本账号下 `macos-14` 会被直接 cancelled），
Theos 由 `Sini921/theos-action@main`（roothide）准备并缓存。

- push `main` / PR / 手动 `workflow_dispatch` → `make package ... roothide`，artifact `SplitFloat-deb`。
- 推 `v*` 标签 → 额外 release job，把 deb 挂到 GitHub Release。

```bash
git tag v1.1.0 && git push origin v1.1.0
```

Theos 把弃用告警当错误（`-Werror=deprecated-declarations`），别用 `UIApplication.windows` 这类接口。
`Preferences.framework` 不在公开 SDK 里，prefs bundle 用 `-undefined dynamic_lookup` 链接。

## 安装

```bash
export THEOS_DEVICE_IP=192.168.x.x
make package install     # 自动 scp + dpkg -i + respring
```

或把 deb 拷到设备用 Sileo / Zebra 安装，**装完必须 respring**（tweak 注入 SpringBoard 才生效）。

## 使用

1. 桌面右缘有一条半透明细把手，点它弹出「小窗运行」；桌面多指双击也能唤出。
2. 点任意 App：已在运行约 0.3～0.8 秒出画面；没运行会自动拉起（先挂起态，必要时前台拉一次再回桌面），
   冷启动一般 2～6 秒。
3. 拖标题栏移动、拖右下角缩放、双击标题栏收起、`✕` 关闭。
4. 点 `⤢`（放大）会关掉小窗并把这个 App 切回**原生全屏**显示。
5. 小窗里点输入框即可打字（键盘浮在窗口上方）；相机/扫码界面同样可用。

## 设置（长按右缘把手 → 设置面板）

> 如果「设置 App」里有 SplitFloat 条目，也可以从那里进；两条路径改的是同一份配置。

| 项 | 作用 |
| --- | --- |
| 小窗宽度 / 高度比例 | 新开小窗的默认尺寸（占屏幕比例） |
| 右缘把手开关 / 透明度 | 不要把手就关掉，改用多指双击唤出 |
| 唤出指数（2/3/4 指双击） | 与系统手势冲突时换一个 |
| 外部图层（键盘/相机） | 关掉后键盘不再跟过来，仅保留小窗画面 |
| 压过系统弹窗 | 决定小窗层级是否高于 Alert |
| 关闭小窗时结束 App | 默认只关窗，打开则顺手 `terminate` |

改完即时生效（`CFPreferences` + `com.muzikeji.splitfloat.prefschanged` 通知），
尺寸/把手类改动对新开窗口生效。

## 实现要点

1. **为什么 1.0 黑屏**：SpringBoard 里 `createScene` 新建的场景没有任何进程往里面渲染，
   只有空壳。App 的画面只存在于它自己进程渲染出的图层里。
2. **抓真场景**：依次尝试 `SBSceneManager._scenesByID`、`workspace._allScenesByID`、
   `sceneHandle → scene` 映射、`allScenes`，最后深度扫 ivar；命中条件是 bundle id 匹配。
3. **图层宿主**：`_UISceneLayerHostContainerView initWithScene:debugDescription:` 拿容器，
   对 `scene.layerManager.layers` 每层 `_createHostViewForLayer:` 建宿主视图；图层变化时整批重建。
4. **外部图层**：`_UIExternalSceneLayerHostView`（键盘、相机、系统 Alert）单独放一个全屏穿透
   `UIWindow`（`hitTest:` 对自身返回 nil），层级 9200000，避免被小窗裁剪。
5. **保活**：`scene.settings.mutableCopy` → `setForeground:YES` → `updateSettings:withTransitionContext:`，
   每 1s 重推；配合 `RBSAssertion`（reason 7 = BackgroundUI）与 `kill(pid, SIGCONT)`
   防挂起。
6. **不抢前台**：小窗挂着时 App 可不在前台；必须前台才能建场景的 App 走一次
   `SBSLaunchApplicationWithIdentifier` 再 `_dismissSwitcherNoninteractivelyToAppLayout:` 回桌面。
7. **防崩**：所有私有调用套 `respondsToSelector` + `@try`，符号改名只会让该能力降级并打日志。

## 已知限制

- 私有 API 随版本变动，个别 App（DRM 视频、`InCallService`、部分游戏）不跟随宿主。
- 小窗画面是「缩放后的整屏渲染」，App 内部不重排，极小窗里字会偏小。
- 不保存状态，respring 后小窗全部关闭。
- 同一 App 开第二个小窗时共用同一场景，两个宿主视图镜像显示。

## 调试

```bash
idevicesyslog | grep SplitFloat
```

- `注入 SpringBoard` — 注入成功
- `找到 scene:` / `未找到 scene` — 场景定位结果
- `宿主图层 N 个` — 图层挂载数量（0 说明该 App 还没开始渲染）
- `保活/断言` — RBS 与前台态保活状态

## 合规

仅用于在你自己拥有并已越狱的设备上做本地 UI 实验，不含绕过授权或修改他人设备的能力。
