//
//  SFWindowManager.h
//  插件的大脑：装手势、弹选择器、开/关小窗、维护层级。
//

#import <UIKit/UIKit.h>
#import "SFAppInfo.h"
#import "SFMinimizedIconWindow.h"

@interface SFWindowManager : NSObject <UIGestureRecognizerDelegate>

+ (instancetype)sharedInstance;

- (void)start;
- (void)attachSummonGestureToView:(UIView *)view;
- (void)summonAppPicker;
- (void)presentSettings;
- (void)presentDiagnostics;
// 全局触摸事件（由 Tweak 挂在 UIApplication sendEvent: 上）
- (void)handleGlobalEvent:(UIEvent *)event;
/// 浮窗专用的全局触摸路由：任意位置按下即时置顶 + 底部上划超过一半关闭
- (void)handleFloatingTouchEvent:(UIEvent *)event;
- (void)ensureHandleVisible;

- (void)openAppInfo:(SFAppInfo *)info;
/// 按 bundle id 直接开小窗（供图标长按菜单使用）
- (void)openFloatingForBundleIdentifier:(NSString *)bundleIdentifier;
- (void)closeFloatingWindowForBundleIdentifier:(NSString *)bundleIdentifier;
// 相机在小窗里被系统拦住时用：把这个 App 切回原生全屏，扫码这类功能才真的能用
- (void)expandToNativeForBundleIdentifier:(NSString *)bundleIdentifier;
- (void)closeAllFloatingWindows;
/// 已自动收起（不显示在屏幕上）的缩小图标，按打开顺序返回；面板顶部会展示它们
- (NSArray<SFMinimizedIconWindow *> *)autoHiddenIcons;
/// 把某个 App 的小窗从「已收纳」还原出来
- (void)restoreWindowForBundleIdentifier:(NSString *)bundleIdentifier;

@end
