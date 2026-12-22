//
//  MuziSplitCam.xm
//  注入到 App 进程里的相机辅助 dylib。
//
//  为什么必须有这个东西：
//  相机是 iOS 里唯一「被硬性绑定在前台状态」的能力。App 被装进小窗后画面能正常渲染，
//  但它的 UIApplicationState / UISceneActivationState 会是 Inactive（SpringBoard 才是
//  真正的前台 App），微信这类 App 在开相机前会自己判一次状态，不在活跃态就直接放弃，
//  表现就是「点相机没反应 / 黑屏」，连系统授权弹窗都不会出现。
//
//  这里做三件事：
//  1. 只有当这个 App 正被 MuziSplit 装在小窗里时，把 applicationState / activationState
//     报成活跃态；
//  2. AVCaptureSession 起不来时退避重试几次（刚挂上小窗那一帧经常失败）；
//  3. 向 SpringBoard 回一条心跳，方便在小窗日志里确认「助手到底有没有进到这个 App」。
//

#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>

static NSString *const kSFHostedNote = @"com.muzikeji.splitfloat.hosted";
static NSString *const kSFAliveNote = @"com.muzikeji.splitfloat.camalive";
static NSString *const kSFHelloNote = @"com.muzikeji.splitfloat.camhello";
static const void *kSFRetryKey = &kSFRetryKey;

// 当前进程是否正被装在小窗里（由 SpringBoard 通过 darwin 通知告知）
static BOOL gSFHosted = NO;
static BOOL gSFReportedActive = NO;

static NSString *SFSelfBundleIdentifier(void) {
    static NSString *identifier;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        identifier = [[NSBundle mainBundle] bundleIdentifier];
    });
    return identifier;
}

static void SFPostHeartbeat(NSString *what) {
    NSString *bundle = SFSelfBundleIdentifier();
    if (bundle.length == 0 || what.length == 0) return;
    NSDictionary *info = @{ @"bundle": bundle, @"what": what };
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFNotificationName)kSFAliveNote,
                                         NULL, (__bridge CFDictionaryRef)info, true);
}

static NSString *SFVideoAuthText(void) {
    switch ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo]) {
        case AVAuthorizationStatusAuthorized: return @"相机权限=已授权";
        case AVAuthorizationStatusDenied: return @"相机权限=被拒";
        case AVAuthorizationStatusRestricted: return @"相机权限=受限";
        case AVAuthorizationStatusNotDetermined: return @"相机权限=还没问过";
        default: return @"相机权限=未知";
    }
}

// 相机在系统层面被打断/报错时，把原因回传 SpringBoard —— 这是判断
// 「到底是 App 自己不肯开」还是「mediaserverd 认定不在前台」的关键证据。
static void SFInstallCameraObservers(void) {
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];

    [nc addObserverForName:AVCaptureSessionDidStartRunningNotification
                    object:nil queue:nil
                usingBlock:^(NSNotification *note) {
        if (gSFHosted) SFPostHeartbeat(@"相机已开始出流");
    }];

    [nc addObserverForName:AVCaptureSessionWasInterruptedNotification
                    object:nil queue:nil
                usingBlock:^(NSNotification *note) {
        NSNumber *reason = note.userInfo[AVCaptureSessionInterruptionReasonKey];
        SFPostHeartbeat([NSString stringWithFormat:@"相机被打断 reason=%@", reason ?: @"?"]);
    }];

    [nc addObserverForName:AVCaptureSessionRuntimeErrorNotification
                    object:nil queue:nil
                usingBlock:^(NSNotification *note) {
        NSError *error = note.userInfo[AVCaptureSessionErrorKey];
        SFPostHeartbeat([NSString stringWithFormat:@"相机运行错误 %@", error.localizedDescription ?: @"?"]);
    }];

    [nc addObserverForName:AVCaptureSessionDidStopRunningNotification
                    object:nil queue:nil
                usingBlock:^(NSNotification *note) {
        if (gSFHosted) SFPostHeartbeat(@"相机停止出流");
    }];
}

static BOOL SFIsUIKitProcess(void) {
    NSString *bundle = SFSelfBundleIdentifier();
    if (bundle.length == 0) return NO;
    if ([bundle isEqualToString:@"com.apple.springboard"]) return NO;
    return YES;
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
    SFPostHeartbeat(gSFHosted ? @"已接管（小窗中）" : @"已退出小窗");
}

%group SFAppGroup

%hook UIApplication

// 小窗里的 App 必须对「自己」表现为前台激活，否则相机 / 麦克风这类能力一律被拒
- (UIApplicationState)applicationState {
    if (gSFHosted) {
        if (!gSFReportedActive) {
            gSFReportedActive = YES;
            SFPostHeartbeat(@"applicationState 已报 Active");
        }
        return UIApplicationStateActive;
    }
    return %orig;
}

%end

%hook UIScene

// 现在不少 App 改看 scene 的激活态来决定能不能开相机
- (UISceneActivationState)activationState {
    if (gSFHosted) return UISceneActivationStateForegroundActive;
    return %orig;
}

%end

%hook AVCaptureSession

- (void)startRunning {
    %orig;
    BOOL running = self.isRunning;
    if (running) return;

    // 小窗刚挂上时经常被判「不在前台」，一次失败就永久黑屏。这里退避重试几次。
    NSNumber *tries = objc_getAssociatedObject(self, kSFRetryKey);
    NSInteger attempt = tries.integerValue;
    if (attempt >= 6) {
        if (attempt == 6) {
            objc_setAssociatedObject(self, kSFRetryKey, @(attempt + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            SFPostHeartbeat(@"相机需要全屏（小窗里被系统拦住了）");
        }
        return;
    }
    objc_setAssociatedObject(self, kSFRetryKey, @(attempt + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (attempt == 0 || attempt == 3) {
        SFPostHeartbeat([NSString stringWithFormat:@"startRunning 调用后仍未运行（第 %ld 次 %@，宿主=%d）",
                         (long)(attempt + 1), SFVideoAuthText(), gSFHosted ? 1 : 0]);
    }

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
    if (!SFIsUIKitProcess()) return;

    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                    NULL,
                                    SFHostedStateCallback,
                                    (__bridge CFStringRef)kSFHostedNote,
                                    NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);

    // 告诉 SpringBoard：这个 App 里的助手已经注入成功（没有这行日志就说明注入没进来）
    SFInstallCameraObservers();
    SFPostHeartbeat([NSString stringWithFormat:@"助手已注入 %@", SFVideoAuthText()]);

    // 冷启动时托管通知已经错过了，主动报到让 SpringBoard 补一条状态
    NSDictionary *hello = @{ @"bundle": SFSelfBundleIdentifier() ?: @"" };
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFNotificationName)kSFHelloNote,
                                         NULL, (__bridge CFDictionaryRef)hello, true);

    %init(SFAppGroup);
}
