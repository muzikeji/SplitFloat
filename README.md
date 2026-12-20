# SplitFloat

![Build](https://github.com/muzikeji/SplitFloat/actions/workflows/build.yml/badge.svg)

iOS 15～17（Dopamine / roothide 环境实测目标：iOS 16.x、17.x）的**悬浮窗（小窗）**越狱插件。
在 SpringBoard 里用 FrontBoard 的 `FBScene` 把任意第三方 App 托管进一个可拖动、可缩放的窗口，
前台 App 照常全屏，小窗浮在最上层。

## 功能

| 功能 | 说明 |
| --- | --- |
| 唤出选择器 | 屏幕右缘细把手点一下；或**桌面三指双击** |
| 开小窗 | 选择器里点任意 App，即以独立 `FBScene` 打开 |
| 移动 | 拖标题栏，松手自动吸附左右边缘 |
| 缩放 | 拖右下角手柄，最小 160×200 |
| 收起 | 双击标题栏，或点 `−`，只留标题栏 |
| 全屏 | 点 `⤢`，切到整屏再切回原尺寸 |
| 关闭 | 点 `✕`，场景随之 `invalidate`，App 留在后台 |
| 多开 | 不同 App 可同时开多个小窗，层级按打开顺序递增 |

## 目录结构

```
SplitFloat/
├── Makefile                  # Theos 工程，已设置 THEOS_PACKAGE_SCHEME=roothide
├── control                   # deb 元信息
├── SplitFloat.plist          # 只注入 com.apple.springboard
├── Tweak.xm                  # 两个 hook：启动初始化、桌面手势补挂
└── src/
    ├── SFConfig.h            # 所有可调参数（层级/尺寸/手势/把手）
    ├── SFPrivateAPI.h        # FrontBoard / SpringBoard / LaunchServices 最小私有声明
    ├── SFUtil.h/.m           # 屏幕尺寸、安全区、固定参考视图
    ├── SFAppInfo.h/.m        # App 模型 + 图标
    ├── SFAppListProvider.h/.m# 枚举用户 App、最近使用排序
    ├── SFAppPickerViewController.h/.m  # 选择器 UI（搜索 + 列表）
    ├── SFSceneHost.h/.m      # 核心：FBScene 创建、呈现、改尺寸、销毁
    ├── SFFloatingWindow.h/.m # 小窗窗口与交互
    ├── SFEdgeHandleWindow.h/.m # 右缘把手
    └── SFWindowManager.h/.m  # 总控：手势、选择器、窗口注册表、层级
```

## 编译

需要 Theos（master 分支）与 iOS 15+ SDK，macOS 或 Linux 都可：

```bash
export THEOS=/opt/theos
cd SplitFloat
make package FINALPACKAGE=1
```

roothide 包会输出成 `packages/com.muzikeji.splitfloat_1.0.0_iphoneos-arm64.deb`，
`Architecture` 由 Theos 自动改写为 roothide 需要的格式，无需手改 `control`。

## CI（GitHub Actions）

`.github/workflows/build.yml`，runner 用 `macos-15`（本账号下 `macos-14` 标签会直接被取消），
Theos 由 `Sini921/theos-action` 准备（roothide 分支），并缓存 `theos` 目录加速。

- push 到 `main` / 提 PR / 手动 `workflow_dispatch` → 自动 `make package THEOS_PACKAGE_SCHEME=roothide`，
  产物以 artifact `SplitFloat-deb` 上传，文件名 `SplitFloat-roothide-<短 sha>.deb`。
- 推 `v*` 标签 → 额外跑 release job，把 deb 挂到 GitHub Release 上。

```bash
git tag v1.0.0 && git push origin v1.0.0
```

注意 Theos 会把「弃用 API 告警」当错误（`-Werror=deprecated-declarations`），
所以代码里不要用 `UIApplication.windows` 这类 iOS 15 起弃用的接口。

## 安装


```bash
export THEOS_DEVICE_IP=192.168.x.x
export THEOS_DEVICE_PORT=22
make package install          # 自动 scp + dpkg -i + respring
```

或把 deb 拷到设备，用 Sileo / Zebra 安装后注销（respring）。

## 使用

1. 桌面右缘会有一条半透明细把手，点一下弹出「小窗运行」选择器（也可桌面三指双击）。
2. 选一个 App，小窗出现，首次会显示「正在启动…」，冷启动一般 0.5～1.5 秒。
3. 拖标题栏移动、拖右下角缩放、双击标题栏收起、`✕` 关闭。

## 调参

全在 `src/SFConfig.h`：

- `SFWindowLevelBase`：小窗层级，默认 9000000，比系统弹窗还高；想让系统弹窗压住小窗就调小。
- `SFWindowWidthRatio / HeightRatio`：默认尺寸占屏比。
- `SFEdgeHandleAlpha / Width`：右缘把手的存在感；不想要是把 `SFEnableEdgeHandle` 设 `NO`。
- `SFSummonTapCount / TouchCount`：唤出手势，默认三指双击。

## 实现要点

1. **为什么不能直接 addSubview**：App 的 UI 在其自身进程渲染，SpringBoard 只能通过
   `FBSceneManager` 建场景 → `uiPresentationManager` 建 presenter → 拿到远程视图。
2. **冷启动不抢前台**：先 `SBSLaunchApplicationWithIdentifier(bid, true)` 以挂起态拉起进程，
   轮询 `SBApplication.pid`，再建场景。轮询是异步的，不阻塞 SpringBoard 主线程。
3. **尺寸同步**：改窗口 frame 后通过 `updateSettingsWithBlock:` 把 `frame` 写回场景设置，
   App 端会收到新的 `UIWindowScene` 尺寸并重新布局。
4. **防崩**：所有私有 API 调用都套 `respondsToSelector` + `@try`，某个符号改名只会让该功能
   失效并打日志，不会把 SpringBoard 带崩。

## 已知限制

- **私有 API 版本差异**：`SBApplicationSceneSpecification` / `uiPresentationManager` 的具体
  字段在各系统版本可能不同。代码里已按「能设就设、设不上忽略」处理，并保留
  `FBSApplicationSceneSpecification` 回退。若某版本完全建不出场景，先看日志再改
  `SFSceneHost.m` 的 `buildScene:`，那是唯一需要动的 40 行。
- **键盘输入**：小窗内的文本框不一定能唤出键盘（远程场景的输入上下文限制），聊天类 App
  建议先在小窗里浏览、需要打字时点全屏按钮或回主 App。
- **不适合小窗的 App**：相机、DRM 视频、`InCallService`、系统设置等会接管系统 UI 或自己
  创建全屏场景，已加入黑名单或表现不佳。
- **锁屏 / 控制中心**：小窗层级极高，可能盖住部分系统浮层；需要时把
  `SFWindowLevelBase` 降到 1000000 以下。
- **不处理状态保存**：注销后小窗全部关闭，不恢复。

## 调试

```bash
idevicesyslog | grep SplitFloat
```

关键日志：

- `SplitFloat 1.0.0 注入 SpringBoard` —— 注入成功
- `唤出手势已挂到 ...` —— 手势就位
- `场景已创建 ...` —— FBScene 建成功
- `建场景失败: ...` —— 私有 API 不适配，按提示改 `buildScene:`

## 合规

插件仅用于在**你自己拥有并已越狱的设备**上做本地 UI 实验；不包含任何绕过授权、
修改他人设备或分发受版权保护内容的能力。
