//
//  SFCamdShared.h
//  注入守护进程的小补丁用的公共定义（相机授权牌子 + 自检通知）。
//
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>

static NSString *const kCamdGrantDomain = @"com.muzikeji.splitfloat.camgrant";
static NSString *const kCamdGrantKey = @"__cameraForegroundGrantBundleId";
static NSString *const kCamdGrantPrefix = @"com.muzikeji.splitfloat.camgrant.";
static NSString *const kCamdGrantFile =
    @"/var/mobile/Library/Preferences/com.muzikeji.splitfloat.camgrant.plist";
// 自检：守护进程每走到一步就 ping 一下，SpringBoard 侧落进日志。
// 这条路不依赖文件权限，也不依赖守护进程能不能写日志。
static NSString *const kCamdDebugPrefix = @"com.muzikeji.splitfloat.camddbg.";
static NSString *const kCamdURLSwitchPrefix = @"com.muzikeji.splitfloat.urlsw.";

NS_INLINE void SFCamdPost(NSString *name) {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFNotificationName)name, NULL, NULL, true);
}

NS_INLINE void SFCamdDebug(NSString *stage) {
    NSString *process = [NSProcessInfo processInfo].processName.lowercaseString ?: @"?";
    SFCamdPost([NSString stringWithFormat:@"%@%@.%@", kCamdDebugPrefix, stage, process]);
}
