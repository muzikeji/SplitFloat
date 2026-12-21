//
//  SFConfig.h
//  所有可调参数集中在这里，改完重新 make package 即可，无需碰业务代码。
//

#ifndef SFConfig_h
#define SFConfig_h

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

// 日志同时进 NSLog 和插件自检页（手机上可直接截图）
#ifdef __cplusplus
extern "C" {
#endif
// 注意：Tweak.xm 是 ObjC++，这里必须 extern "C"，否则会按 C++ 名字修饰去找符号，
// dyld 在 SpringBoard 里直接报 symbol not found，整个 dylib 不加载（表现为「文件全在、日志全无」）。
void SFDiagAddLine(NSString *line);
#ifdef __cplusplus
}
#endif

#define SFLog(fmt, ...) do { \
    NSString *__sfLine = [NSString stringWithFormat:(fmt), ##__VA_ARGS__]; \
    NSLog(@"[SplitFloat] %@", __sfLine); \
    SFDiagAddLine(__sfLine); \
} while (0)

// MARK: - 窗口层级
// 关键取舍：必须高于普通 App 窗口（0）和状态栏（1000），但必须低于系统 alert（2000）。
// 以前取 9000000 虽然「永远最上」，副作用是系统授权弹窗（相机/麦克风/相册的「允许访问」）
// 被死死压在小窗底下，用户根本看不到 → 相机点了没反应。
// 现在默认落在 1500 这一档：压住所有 App，又把系统弹窗让出来。
static const UIWindowLevel SFWindowLevelBase   = 1500.0;
static const UIWindowLevel SFWindowLevelHandle = 1550.0;
static const UIWindowLevel SFWindowLevelExternalLayer = 1600.0;   // 键盘这类外部图层
static const UIWindowLevel SFWindowLevelPicker = 1700.0;
// 「压过系统弹窗」开关打开时用的旧层级（会挡住授权弹窗，默认关）
static const UIWindowLevel SFWindowLevelAggressive = 9000000.0;

// MARK: - 小窗默认几何
static const CGFloat SFWindowWidthRatio  = 0.62;   // 相对屏幕宽度（高度按屏幕比例自动推导）
static const CGFloat SFWindowHeightRatio = 0.46;   // 已停用：小窗现在锁屏幕比例，仅保留旧 key 兼容
static const CGFloat SFWindowMinWidth    = 160.0;
static const CGFloat SFWindowMinHeight   = 200.0;
static const CGFloat SFWindowCornerRadius = 24.0;
static const CGFloat SFTitleBarHeight    = 32.0;
static const CGFloat SFResizeHandleSize  = 26.0;
static const CGFloat SFSnapThreshold     = 28.0;   // 松手后吸附边缘的距离阈值
static const CGFloat SFCascadeOffset     = 24.0;   // 多个小窗依次错开的偏移

// MARK: - 唤起手势（桌面三指双击）
static const NSUInteger SFSummonTapCount   = 2;
static const NSUInteger SFSummonTouchCount = 3;

// MARK: - 侧边小把手（App 内也能唤出选择器）
static const BOOL    SFEnableEdgeHandle        = YES;
static const CGFloat SFEdgeHandleWidth         = 14.0;
static const CGFloat SFEdgeHandleHeight        = 76.0;
static const CGFloat SFEdgeHandleRightInset    = 0.0;
static const CGFloat SFEdgeHandleAlpha         = 0.35;
static NSString *const SFEdgeHandleColorDefault = @"#FFFFFF";   // 把手颜色（白）
static const CGFloat SFMinimizedIconSize       = 52.0;          // 缩小图标的边长
static const CGFloat SFMinimizedIconSizeMin    = 36.0;
static const CGFloat SFMinimizedIconSizeMax    = 84.0;
static const CGFloat SFMinimizedAutoHideDelay  = 10.0;          // 秒；0 = 不自动收纳

// MARK: - 场景
// 冷启动时先以「挂起态」拉起 App，等进程起来再建场景，最多等这么多轮（每轮 150ms）
static const NSUInteger SFWarmLaunchMaxAttempts = 16;

#endif /* SFConfig_h */
