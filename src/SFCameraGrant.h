//
//  SFCameraGrant.h
//  「相机前台授权」这块牌子。
//
//  为什么需要它（这是 PullOver-X 教给我们的关键事实）：
//  相机能不能起，**不是 App 自己说了算**，是 mediaserverd / cameracaptured 里的
//  FigCaptureClientApplicationStateMonitorClient / FigCaptureClientSessionMonitorClient
//  调 -hasBackgroundCameraAccess 那一刻决定的。App 进程里把 UIApplicationState 伪装成
//  Active 一点用都没有 —— 判定发生在相机守护进程里。
//
//  所以做法是：SpringBoard 侧把「现在哪个 App 被装在小窗里」写成一块牌子，
//  相机守护进程里注入的小 dylib（camd/）读到牌子就把那一个 bundle 的
//  hasBackgroundCameraAccess 报成 YES。牌子之外的 App 一律走原逻辑。
//

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>

static NSString *const SFCameraGrantDomain = @"com.muzikeji.splitfloat.camgrant";
static NSString *const SFCameraGrantKey = @"__cameraForegroundGrantBundleId";
// 通知名里直接带数据（跨进程 darwin 通知只传名字，不传 userInfo）：
//   com.muzikeji.splitfloat.camgrant.set.<bundle>
//   com.muzikeji.splitfloat.camgrant.clear
static NSString *const SFCameraGrantPrefix = @"com.muzikeji.splitfloat.camgrant.";
static NSString *const SFCameraGrantFile =
    @"/var/mobile/Library/Preferences/com.muzikeji.splitfloat.camgrant.plist";

NS_INLINE void SFCameraGrantPost(NSString *name) {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFNotificationName)name, NULL, NULL, true);
}

/// SpringBoard 侧调用：记下「现在被小窗托管的 App」。传 nil 表示没有。
NS_INLINE void SFCameraGrantSet(NSString *bundleIdentifier) {
    NSString *value = bundleIdentifier.length > 0 ? bundleIdentifier : nil;

    // 1. 偏好域（相机守护进程启动时读得到就读，读不到还有通知名这条路）
    CFStringRef domain = (__bridge CFStringRef)SFCameraGrantDomain;
    CFStringRef key = (__bridge CFStringRef)SFCameraGrantKey;
    CFPreferencesSetAppValue(key, value ? (__bridge CFStringRef)value : NULL, domain);
    CFPreferencesAppSynchronize(domain);

    // 2. 直接落一份 plist：roothide 上某些守护进程的 CFPreferences 域是空的，直接读文件更稳
    NSDictionary *plist = value ? @{SFCameraGrantKey : value} : @{};
    [plist writeToFile:SFCameraGrantFile atomically:YES];

    // 3. 通知名（主通道，不依赖文件权限）
    NSString *name = value ? [SFCameraGrantPrefix stringByAppendingString:
                              [@"set." stringByAppendingString:value]]
                           : [SFCameraGrantPrefix stringByAppendingString:@"clear"];
    SFCameraGrantPost(name);
}
