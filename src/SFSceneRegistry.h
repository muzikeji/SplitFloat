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

+ (id)sceneForBundleIdentifier:(NSString *)bundleIdentifier;
+ (BOOL)hasSceneForBundleIdentifier:(NSString *)bundleIdentifier;
+ (BOOL)isRunning:(NSString *)bundleIdentifier;
+ (NSArray *)layersForScene:(id)scene;

+ (void)setScene:(id)scene foreground:(BOOL)foreground;

+ (void)startKeepAliveForBundleIdentifier:(NSString *)bundleIdentifier;
+ (void)stopKeepAliveForBundleIdentifier:(NSString *)bundleIdentifier;

+ (BOOL)launchInBackground:(NSString *)bundleIdentifier;
+ (void)launchInForeground:(NSString *)bundleIdentifier;
+ (void)openNatively:(NSString *)bundleIdentifier;
+ (int)pidForBundleIdentifier:(NSString *)bundleIdentifier;

+ (void)acquireProcessAssertionForBundleIdentifier:(NSString *)bundleIdentifier;
+ (void)releaseProcessAssertionForBundleIdentifier:(NSString *)bundleIdentifier;

+ (void)goHomeIfPossible;
+ (void)terminateBundleIdentifier:(NSString *)bundleIdentifier;

@end
