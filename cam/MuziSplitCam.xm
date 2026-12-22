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
//  3. 向 SpringBoard 回报状态，方便在小窗日志里确认「助手到底有没有进到这个 App」。
//
//  ⚠️ 跨进程通信的坑：Darwin 通知中心**不传 userInfo / object**，只传通知名。
//  3.6.0/3.6.1 用 userInfo 传 {bundle, hosted}，对面收到的是空字典，
//  托管状态永远到不了 App，相机自然起不来。现在所有数据都编码进通知名：
//      com.muzikeji.splitfloat.hosted.<1|0>.<bundle>
//      com.muzikeji.splitfloat.cam.<event>.<bundle>     event 不含点号
//

#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>

static NSString *const kSFHostedPrefix = @"com.muzikeji.splitfloat.hosted.";
static NSString *const kSFEventPrefix  = @"com.muzikeji.splitfloat.cam.";
static NSString *const kSFURLSwitchPrefix = @"com.muzikeji.splitfloat.urlsw.";
static const void *kSFRetryKey = &kSFRetryKey;

// 当前进程是否正被装在小窗里（由 SpringBoard 通过 darwin 通知告知）
static BOOL gSFHosted = NO;
static BOOL gSFReportedActive = NO;
// URL Schemes 拦截开关（SpringBoard 侧同步过来，默认开）
static BOOL gSFURLInterceptEnabled = YES;

static NSString *SFSelfBundleIdentifier(void) {
    static NSString *identifier;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        identifier = [[NSBundle mainBundle] bundleIdentifier];
    });
    return identifier;
}

// 0=还没问过 1=受限 2=被拒 3=已授权
static NSInteger SFVideoAuthCode(void) {
    switch ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo]) {
        case AVAuthorizationStatusAuthorized: return 3;
        case AVAuthorizationStatusDenied: return 2;
        case AVAuthorizationStatusRestricted: return 1;
        case AVAuthorizationStatusNotDetermined: return 0;
        default: return -1;
    }
}

// event 必须是纯 ASCII 且不含点号，SpringBoard 靠「前缀后第一个点」切分
static void SFPostEvent(NSString *event) {
    NSString *bundle = SFSelfBundleIdentifier();
    if (bundle.length == 0 || event.length == 0) return;
    NSString *name = [NSString stringWithFormat:@"%@%@.%@", kSFEventPrefix, event, bundle];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFNotificationName)name,
                                         NULL, NULL, true);
}

static NSString *SFEventWithCode(NSString *event, NSInteger code) {
    return [NSString stringWithFormat:@"%@%ld", event, (long)code];
}

static BOOL SFIsUIKitProcess(void) {
    NSString *bundle = SFSelfBundleIdentifier();
    if (bundle.length == 0) return NO;
    if ([bundle isEqualToString:@"com.apple.springboard"]) return NO;
    return YES;
}

// SpringBoard 发来的托管状态：名字形如 ...hosted.1.com.tencent.xin
static void SFHostedStateCallback(CFNotificationCenterRef center,
                                  void *observer,
                                  CFNotificationName name,
                                  const void *object,
                                  CFDictionaryRef userInfo) {
    NSString *raw = (__bridge NSString *)name;
    if (![raw hasPrefix:kSFHostedPrefix]) return;

    NSString *rest = [raw substringFromIndex:kSFHostedPrefix.length];
    NSRange dot = [rest rangeOfString:@"."];
    if (dot.location == NSNotFound) return;

    NSString *flag = [rest substringToIndex:dot.location];
    NSString *bundle = [rest substringFromIndex:dot.location + 1];
    if (![bundle isEqualToString:SFSelfBundleIdentifier()]) return;

    BOOL hosted = [flag isEqualToString:@"1"];
    if (hosted == gSFHosted) return;
    gSFHosted = hosted;
    NSLog(@"[MuziSplitCam] %@ hosted=%d", bundle, gSFHosted);
    SFPostEvent(hosted ? SFEventWithCode(@"on", SFVideoAuthCode()) : @"off");
    if (hosted) {
        // 通知中心被我们拦着，这里手动补一条「已激活」，App 内部状态机才进入前台分支
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter]
                postNotificationName:@"UIApplicationDidBecomeActiveNotification"
                              object:nil];
        });
    }
}

// 相机在系统层面被打断/报错时，把原因回传 SpringBoard —— 这是判断
// 「到底是 App 自己不肯开」还是「mediaserverd 认定不在前台」的关键证据。
static void SFInstallCameraObservers(void) {
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];

    [nc addObserverForName:AVCaptureSessionDidStartRunningNotification
                    object:nil queue:nil
                usingBlock:^(NSNotification *note) {
        if (gSFHosted) SFPostEvent(@"st");
    }];

    [nc addObserverForName:AVCaptureSessionWasInterruptedNotification
                    object:nil queue:nil
                usingBlock:^(NSNotification *note) {
        NSNumber *reason = note.userInfo[AVCaptureSessionInterruptionReasonKey];
        SFPostEvent(SFEventWithCode(@"ir", reason.integerValue));
    }];

    [nc addObserverForName:AVCaptureSessionRuntimeErrorNotification
                    object:nil queue:nil
                usingBlock:^(NSNotification *note) {
        NSError *error = note.userInfo[AVCaptureSessionErrorKey];
        SFPostEvent(SFEventWithCode(@"re", error.code));
    }];

    [nc addObserverForName:AVCaptureSessionDidStopRunningNotification
                    object:nil queue:nil
                usingBlock:^(NSNotification *note) {
        if (gSFHosted) SFPostEvent(@"sp");
    }];
}

%group SFAppGroup

%hook UIApplication

// 小窗里的 App 必须对「自己」表现为前台激活，否则相机 / 麦克风这类能力一律被拒
- (UIApplicationState)applicationState {
    if (gSFHosted) {
        if (!gSFReportedActive) {
            gSFReportedActive = YES;
            SFPostEvent(@"act");
        }
        return UIApplicationStateActive;
    }
    return %orig;
}

// 有些库不看 applicationState，而看这个私有方法
- (BOOL)_isRunningInBackground {
    if (gSFHosted) return NO;
    return %orig;
}

%end

%hook UIScene

// 现在不少 App 改看 scene 的激活态来决定能不能开相机
- (UISceneActivationState)activationState {
    if (gSFHosted) return UISceneActivationStateForegroundActive;
    return %orig;
}

// 私有判活接口，部分系统组件 / 第三方库会看它们
- (BOOL)_isActive {
    if (gSFHosted) return YES;
    return %orig;
}

- (BOOL)_isForeground {
    if (gSFHosted) return YES;
    return %orig;
}

%end

// App 内部状态机是被「你退到后台了」这类通知驱动的：小窗托管期间把这些通知截下来，
// 否则 App 一边被告知进入后台，一边又被告知前台，相机就会自己关掉。
// 注意 DidBecomeActive 要放行 —— 托管开始时我们靠它把 App 推回前台分支。
static BOOL SFIsBackgroundNote(NSString *name) {
    return [name isEqualToString:@"UIApplicationWillResignActiveNotification"] ||
           [name isEqualToString:@"UIApplicationDidEnterBackgroundNotification"] ||
           [name isEqualToString:@"UIApplicationWillEnterForegroundNotification"];
}

%hook NSNotificationCenter

- (void)postNotificationName:(NSNotificationName)name object:(id)object userInfo:(NSDictionary *)userInfo {
    if (gSFHosted && SFIsBackgroundNote(name)) return;
    %orig;
}

- (void)postNotificationName:(NSNotificationName)name object:(id)object {
    if (gSFHosted && SFIsBackgroundNote(name)) return;
    %orig;
}

%end

%hook AVCaptureSession

- (void)startRunning {
    %orig;
    if (self.isRunning) return;

    // 小窗刚挂上时经常被系统判「不在前台」，一次失败就永久黑屏。
    // 但重试不能太密：0.4s × 7 次连着 start 会被 mediaserverd 判成
    // 「设备被另一个 client 占用」（interruption reason=1），越试越起不来。
    NSNumber *tries = objc_getAssociatedObject(self, kSFRetryKey);
    NSInteger attempt = tries.integerValue;
    if (attempt >= 3 || !gSFHosted) return;

    objc_setAssociatedObject(self, kSFRetryKey, @(attempt + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    SFPostEvent(SFEventWithCode(@"sf", attempt + 1));

    __weak typeof(self) weakSelf = self;
    NSTimeInterval delay = 0.6 + attempt * 0.5;   // 0.6 / 1.1 / 1.6 秒
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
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


// ============================================================
// URL Schemes 拦截（App 侧）
// SpringBoard 侧的 FBSystemService 在不同 iOS 版本上走的类不一定一样，
// 直接在这里拦「源 App 发起打开」的那几个公开入口最稳：
//   UIApplication -openURL:options:completionHandler:
//   LSApplicationWorkspace -openSensitiveURL:withOptions:(-error:)
//   LSApplicationWorkspace -openURL:withOptions:(-error:)
// 拦到后只把「目标 bundle」用通知名报给 SpringBoard，由它开成小窗。
// ============================================================
static void SFURLSwitchCallback(CFNotificationCenterRef center, void *observer, CFNotificationName name,
                                const void *object, CFDictionaryRef userInfo) {
    NSString *value = [(__bridge NSString *)name lastPathComponent];
    gSFURLInterceptEnabled = [value isEqualToString:@"1"];
}

static BOOL SFFindBundleForURLString(NSString *string, NSString **outBundle) {
    if (string.length == 0) return NO;
    Class workspaceClass = NSClassFromString(@"LSApplicationWorkspace");
    SEL defaultSel = NSSelectorFromString(@"defaultWorkspace");
    if (!workspaceClass || ![workspaceClass respondsToSelector:defaultSel]) return NO;

    id workspace = ((id (*)(id, SEL))objc_msgSend)((id)workspaceClass, defaultSel);
    if (!workspace) return NO;

    NSURL *url = [NSURL URLWithString:string];
    if (!url) return NO;

    SEL lookup = NSSelectorFromString(@"applicationForOpeningURL:");
    if ([workspace respondsToSelector:lookup]) {
        id proxy = ((id (*)(id, SEL, id))objc_msgSend)(workspace, lookup, url);
        NSString *bundle = nil;
        @try { bundle = [proxy valueForKey:@"bundleIdentifier"]; } @catch (NSException *e) {}
        if ([bundle isKindOfClass:[NSString class]] && bundle.length) {
            *outBundle = bundle;
            return YES;
        }
    }
    return NO;
}

// 返回 YES 表示「已经改写为小窗启动，调用方不用再走原逻辑」
static BOOL SFInterceptURLString(id urlOrString) {
    if (!gSFURLInterceptEnabled) return NO;
    NSString *string = nil;
    if ([urlOrString isKindOfClass:[NSURL class]]) {
        string = [(NSURL *)urlOrString absoluteString];
    } else if ([urlOrString isKindOfClass:[NSString class]]) {
        string = (NSString *)urlOrString;
    }
    if (string.length == 0) return NO;

    NSString *bundle = nil;
    if (!SFFindBundleForURLString(string, &bundle)) return NO;
    if ([bundle isEqualToString:SFSelfBundleIdentifier()]) return NO;   // 自己跳自己不管
    if ([bundle isEqualToString:@"com.apple.springboard"]) return NO;

    SFPostEvent([NSString stringWithFormat:@"uf.%@", bundle]);
    return YES;
}

%group SFURLGroup

%hook UIApplication

- (BOOL)openURL:(NSURL *)url options:(NSDictionary *)options completionHandler:(void (^)(BOOL))completion {
    if (SFInterceptURLString(url)) {
        if (completion) completion(YES);
        return YES;
    }
    return %orig;
}

%end

%hook LSApplicationWorkspace

- (BOOL)openSensitiveURL:(id)url withOptions:(id)options {
    if (SFInterceptURLString(url)) return YES;
    return %orig;
}

- (BOOL)openSensitiveURL:(id)url withOptions:(id)options error:(id *)error {
    if (SFInterceptURLString(url)) return YES;
    return %orig;
}

- (BOOL)openURL:(id)url withOptions:(id)options error:(id *)error {
    if (SFInterceptURLString(url)) return YES;
    return %orig;
}

%end

%end

%ctor {
    if (!SFIsUIKitProcess()) return;

    NSString *bundle = SFSelfBundleIdentifier();
    if (bundle.length) {
        // 精确订阅自己那两条：既不漏，也不会被全系统的 darwin 通知一直吵醒
        NSString *onName = [NSString stringWithFormat:@"%@1.%@", kSFHostedPrefix, bundle];
        NSString *offName = [NSString stringWithFormat:@"%@0.%@", kSFHostedPrefix, bundle];
        CFNotificationCenterRef center = CFNotificationCenterGetDarwinNotifyCenter();
        CFNotificationCenterAddObserver(center, NULL, SFHostedStateCallback,
                                        (__bridge CFStringRef)onName, NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(center, NULL, SFHostedStateCallback,
                                        (__bridge CFStringRef)offName, NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
    }

    SFInstallCameraObservers();

    // URL 拦截开关由 SpringBoard 广播过来（App 自己读不到它的偏好文件）
    CFNotificationCenterRef urlCenter = CFNotificationCenterGetDarwinNotifyCenter();
    CFNotificationCenterAddObserver(urlCenter, NULL, SFURLSwitchCallback,
                                    (__bridge CFStringRef)[kSFURLSwitchPrefix stringByAppendingString:@"1"],
                                    NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(urlCenter, NULL, SFURLSwitchCallback,
                                    (__bridge CFStringRef)[kSFURLSwitchPrefix stringByAppendingString:@"0"],
                                    NULL, CFNotificationSuspensionBehaviorDeliverImmediately);

    // 告诉 SpringBoard：这个 App 里的助手已经注入成功（没有这行日志就说明注入没进来）
    SFPostEvent(SFEventWithCode(@"up", SFVideoAuthCode()));

    %init(SFAppGroup);
    %init(SFURLGroup);
}
