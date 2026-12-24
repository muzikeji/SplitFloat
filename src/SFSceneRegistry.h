//
//  SFSceneRegistry.h
//  找到某个 App 正在跑的那个 FBScene，并让它保持「前台」状态。
//
//  这是整个插件能不能出画面的关键：小窗必须是 App 自己 scene 的宿主视图，
//  而不是在 SpringBoard 进程里新建一个没人渲染的 scene（那只会得到黑屏）。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

@interface SFSceneRegistry : NSObject

+ (id)sceneManager;
+ (id)sceneForBundleIdentifier:(NSString *)bundleIdentifier;
+ (BOOL)hasSceneForBundleIdentifier:(NSString *)bundleIdentifier;
+ (BOOL)isRunning:(NSString *)bundleIdentifier;
+ (NSArray *)layersForScene:(id)scene;
+ (NSString *)layerStorageDescriptionForScene:(id)scene;

+ (void)setScene:(id)scene foreground:(BOOL)foreground;
/// 把某个 App 的场景方向钉死在竖屏：不然手机一转，小窗里的 App 自己会跟着重力转头
/// （用户反馈的「跟随重力旋转」就是这个）。必须在每次推前台设置后再钉一次。
+ (void)pinSceneToPortrait:(id)scene;
/// 把所有在管的 App 场景重新钉成竖屏（转手机时调用）
+ (void)pinAllHostedScenesToPortrait;
// 相机专用：除了前台标记，还要把 deactivationReasons 清零并重推一次设置，
// 否则 AVCaptureSession 会判定「App 不在前台」直接失败（界面正常、画面全黑）
+ (void)wakeCameraForBundleIdentifier:(NSString *)bundleIdentifier;

+ (void)startKeepAliveForBundleIdentifier:(NSString *)bundleIdentifier;
+ (void)stopKeepAliveForBundleIdentifier:(NSString *)bundleIdentifier;

+ (BOOL)launchInBackground:(NSString *)bundleIdentifier;
// 预热：用户还在菜单上犹豫时就把进程拉起来，点下去立刻有场景可挂（打开速度的关键）
+ (BOOL)prewarmBundleIdentifier:(NSString *)bundleIdentifier;
+ (void)launchInForeground:(NSString *)bundleIdentifier;
+ (void)openNatively:(NSString *)bundleIdentifier;
+ (int)pidForBundleIdentifier:(NSString *)bundleIdentifier;

+ (void)acquireProcessAssertionForBundleIdentifier:(NSString *)bundleIdentifier;
+ (void)releaseProcessAssertionForBundleIdentifier:(NSString *)bundleIdentifier;

// 「保活管理」：登记后该 App 的场景不会被系统去激活（这是后台 App 还能出画面的关键）
+ (void)beginManagingBundleIdentifier:(NSString *)bundleIdentifier;
+ (void)broadcastHostedState:(NSString *)bundleIdentifier hosted:(BOOL)hosted;
+ (void)broadcastURLInterceptState;
+ (void)installCameraHelperHeartbeat;
+ (void)endManagingBundleIdentifier:(NSString *)bundleIdentifier;
+ (NSArray<NSString *> *)managedBundleIdentifiers;
+ (BOOL)shouldKeepSceneForeground:(id)scene;
+ (BOOL)shouldKeepSceneForegroundForBundleIdentifier:(NSString *)bundleIdentifier;
+ (BOOL)shouldBlockDeactivationForSettings:(id)settings;
+ (NSString *)identifierForScene:(id)scene;

+ (void)markHooksInstalled;
+ (BOOL)hooksInstalled;

+ (void)goHomeIfPossible;
+ (void)terminateBundleIdentifier:(NSString *)bundleIdentifier;

@end
