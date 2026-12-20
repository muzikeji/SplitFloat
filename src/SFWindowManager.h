//
//  SFWindowManager.h
//  插件的大脑：装手势、弹选择器、开/关小窗、维护层级。
//

#import <UIKit/UIKit.h>
#import "SFAppInfo.h"

@interface SFWindowManager : NSObject <UIGestureRecognizerDelegate>

+ (instancetype)sharedInstance;

- (void)start;
- (void)attachSummonGestureToView:(UIView *)view;
- (void)summonAppPicker;
- (void)presentSettings;
- (void)presentDiagnostics;
// 全局触摸事件（由 Tweak 挂在 UIApplication sendEvent: 上）
- (void)handleGlobalEvent:(UIEvent *)event;
- (void)ensureHandleVisible;

- (void)openAppInfo:(SFAppInfo *)info;
/// 按 bundle id 直接开小窗（供图标长按菜单使用）
- (void)openFloatingForBundleIdentifier:(NSString *)bundleIdentifier;
- (void)closeFloatingWindowForBundleIdentifier:(NSString *)bundleIdentifier;
- (void)closeAllFloatingWindows;

@end
