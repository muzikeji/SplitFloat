//
//  MuziSplitCam.xm
//  注入到 App 进程里的相机辅助 dylib。
//
//  为什么必须有这个东西：
//  相机是 iOS 里唯一「被硬性绑定在前台状态」的能力。App 被装进小窗后画面能正常渲染，
//  但它的 UIApplicationState 会是 Inactive（SpringBoard 才是真正的前台 App），
//  WeChat 这类 App 在开相机前会自己判一次 applicationState，不在 Active 就直接放弃，
//  表现就是「点相机没反应 / 黑屏」，而且怎么点都不会有系统授权弹窗。
//
//  这里做两件事：
//  1. 只有当这个 App 正被 MuziSplit 装在小窗里时，把 applicationState 报成 Active；
//  2. AVCaptureSession 起不来时自动重试几次（刚被挂上小窗的那一帧经常失败）。
//

#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>

static NSString *const kSFHostedNote = @"com.muzikeji.splitfloat.hosted";
static const void *kSFRetryKey = &kSFRetryKey;

// 当前进程是否正被装在小窗里（由 SpringBoard 通过 darwin 通知告知）
static BOOL gSFHosted = NO;

static NSString *SFSelfBundleIdentifier(void) {
    static NSString *identifier;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        identifier = [[NSBundle mainBundle] bundleIdentifier];
    });
    return identifier;
}

static void SFHostedStateCallback(CFNotificationCenterRef center,
                                  void *observer,
                                  CFNotificationName name,
                                  const void *object,
                                  CFDictionaryRef userInfo) {
    if (!userInfo) return;

    NSString *bundle = (__bridge NSString *)CFDictionaryGetValue(userInfo, CFSTR("bundle"));
    NSString *flag = (__bridge NSString *)CFDictionaryGetValue(userInfo, CFSTR("hosted"));
    if (![bundle isKindOfClass:[NSString class]] || ![flag isKindOfClass:[NSString class]]) return;
    if (![bundle isEqualToString:SFSelfBundleIdentifier()]) return;

    gSFHosted = [flag isEqualToString:@"1"];
    NSLog(@"[MuziSplitCam] %@ hosted=%d", bundle, gSFHosted);
}

%group SFAppGroup

%hook UIApplication

// 小窗里的 App 必须对「自己」表现为前台激活，否则相机 / 麦克风这类能力一律被拒
- (UIApplicationState)applicationState {
    if (gSFHosted) return UIApplicationStateActive;
    return %orig;
}

%end

%hook AVCaptureSession

- (void)startRunning {
    %orig;
    if (self.isRunning) return;

    // 小窗刚挂上时经常被判「不在前台」，一次失败就永久黑屏。这里退避重试几次。
    NSNumber *tries = objc_getAssociatedObject(self, kSFRetryKey);
    NSInteger attempt = tries.integerValue;
    if (attempt >= 5) return;
    objc_setAssociatedObject(self, kSFRetryKey, @(attempt + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        AVCaptureSession *session = weakSelf;
        if (!session || session.isRunning) return;
        if (!gSFHosted) return;
        [session startRunning];
    });
}

- (void)stopRunning {
    objc_setAssociatedObject(self, kSFRetryKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig;
}

%end

%end

%ctor {
    NSString *identifier = SFSelfBundleIdentifier();
    // 空 bundle id 是守护进程，SpringBoard 自己也不需要这套
    if (identifier.length == 0) return;
    if ([identifier isEqualToString:@"com.apple.springboard"]) return;

    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                    NULL,
                                    SFHostedStateCallback,
                                    (__bridge CFStringRef)kSFHostedNote,
                                    NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);

    %init(SFAppGroup);
}
