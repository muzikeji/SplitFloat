//
//  MuziSplitCamd.m
//  注入 mediaserverd / cameracaptured 的「相机前台授权」小补丁。
//
//  依据 PullOver-X（mlgm66/PullOver-X）的 Camera/POCameraCompatibility.m：
//  相机守护进程判定某个 App 能不能在「不在前台」时开相机，看的是
//      -[FigCaptureClientApplicationStateMonitorClient hasBackgroundCameraAccess]
//      -[FigCaptureClientSessionMonitorClient hasBackgroundCameraAccess]
//  这两个方法。只要对「当前被 MuziSplit 装在小窗里的那个 bundle」返回 YES，
//  相机就能在悬浮窗里正常出流，App 那边完全不用伪装状态。
//
//  牌子（哪个 bundle 有授权）由 SpringBoard 通过 darwin 通知名同步：
//      com.muzikeji.splitfloat.camgrant.set.<bundle>
//      com.muzikeji.splitfloat.camgrant.clear
//  名字里带数据是因为跨进程 darwin 通知不传 userInfo。
//

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <mach-o/dyld.h>
#import <CoreFoundation/CoreFoundation.h>
#import "SFCamdShared.h"

static NSString *const kGrantDomain = kCamdGrantDomain;
static NSString *const kGrantKey = kCamdGrantKey;
static NSString *const kGrantPrefix = kCamdGrantPrefix;
static NSString *const kGrantFile = kCamdGrantFile;
static NSString *const kLogPath = @"/var/mobile/Library/Caches/SplitFloat.log";

// 当前拿到授权的 bundle（内存里这一份是主通道，文件/偏好只是重启后的兜底）
static NSString *gGrantBundleID = nil;
static CFStringRef gPrefCache = NULL;
static CFAbsoluteTime gPrefCacheAt = 0;

static void SFDaemonLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    NSLog(@"[MuziSplitCamd] %@", message);

    NSString *line = [NSString stringWithFormat:@"%@ [相机守护] %@\n",
                      [NSDate date], message];
    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:kLogPath];
    if (handle) {
        @try {
            [handle seekToEndOfFile];
            [handle writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
            [handle closeFile];
        } @catch (NSException *exception) {
        }
    }
}

static BOOL SFIsCameraDaemon(void) {
    NSString *name = [NSProcessInfo processInfo].processName.lowercaseString;
    if ([name isEqualToString:@"mediaserverd"]) return YES;
    if ([name containsString:@"cameracaptured"]) return YES;
    NSString *bundle = [NSBundle mainBundle].bundleIdentifier.lowercaseString;
    return [bundle isEqualToString:@"com.apple.cameracaptured"];
}

#pragma mark - 牌子

static void SFSyncGrantCache(void) {
    @synchronized ([NSProcessInfo class]) {
        if (gPrefCache) {
            CFRelease(gPrefCache);
            gPrefCache = NULL;
        }
        CFStringRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)kGrantKey,
                                                      (__bridge CFStringRef)kGrantDomain);
        gPrefCache = value;
        gPrefCacheAt = CFAbsoluteTimeGetCurrent();
    }
}

static NSString *SFGrantFromDisk(void) {
    NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:kGrantFile];
    id value = plist[kGrantKey];
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

static NSString *SFGrantedBundleID(void) {
    if (gGrantBundleID.length > 0) return gGrantBundleID;

    @synchronized ([NSProcessInfo class]) {
        if (CFAbsoluteTimeGetCurrent() - gPrefCacheAt > 0.5) SFSyncGrantCache();
        if (gPrefCache) {
            NSString *value = (__bridge NSString *)gPrefCache;
            if (value.length > 0) return value;
        }
    }
    return SFGrantFromDisk();
}

static void SFGrantNotificationCallback(CFNotificationCenterRef center,
                                        void *observer,
                                        CFNotificationName name,
                                        const void *object,
                                        CFDictionaryRef userInfo) {
    NSString *full = (__bridge NSString *)name;
    if (![full hasPrefix:kGrantPrefix]) return;

    NSString *payload = [full substringFromIndex:kGrantPrefix.length];
    if ([payload isEqualToString:@"clear"]) {
        gGrantBundleID = nil;
        SFDaemonLog(@"授权已清除");
        return;
    }
    if ([payload hasPrefix:@"set."]) {
        NSString *bundle = [payload substringFromIndex:4];
        if (bundle.length == 0) return;
        gGrantBundleID = [bundle copy];
        SFDaemonLog(@"拿到相机前台授权：%@", bundle);
        SFCamdDebug(@"grant");
    }
}

#pragma mark - 判定替换

static BOOL (*gOriginalMonitorHasBackgroundCameraAccess)(id, SEL);
static BOOL (*gOriginalSessionClientHasBackgroundCameraAccess)(id, SEL);

static NSString *SFCameraClientBundleIdentifier(id object) {
    SEL selector = NSSelectorFromString(@"applicationID");
    if (!object || ![object respondsToSelector:selector]) return nil;
    id value = ((id (*)(id, SEL))objc_msgSend)(object, selector);
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

// 只有「这次问的正是小窗里那个 App」才放行，其它 App 一律按原逻辑走，
// 这样即使牌子写错也不会把整机相机放成后台可用。
static BOOL SFGrantMatchesClient(id object) {
    NSString *granted = SFGrantedBundleID();
    if (granted.length == 0) return NO;
    NSString *client = SFCameraClientBundleIdentifier(object);
    return client.length > 0 && [client isEqualToString:granted];
}

static BOOL SFMonitorHasBackgroundCameraAccess(id self, SEL _cmd) {
    if (SFGrantMatchesClient(self)) return YES;
    return gOriginalMonitorHasBackgroundCameraAccess
        ? gOriginalMonitorHasBackgroundCameraAccess(self, _cmd) : NO;
}

static BOOL SFSessionClientHasBackgroundCameraAccess(id self, SEL _cmd) {
    if (SFGrantMatchesClient(self)) return YES;
    return gOriginalSessionClientHasBackgroundCameraAccess
        ? gOriginalSessionClientHasBackgroundCameraAccess(self, _cmd) : NO;
}

static BOOL SFReplaceInstanceMethod(Class cls, SEL selector, IMP replacement, IMP *original) {
    if (!cls) return NO;
    Method method = class_getInstanceMethod(cls, selector);
    if (!method) return NO;
    if (original) *original = method_getImplementation(method);
    method_setImplementation(method, replacement);
    return YES;
}

static void SFInstallCameraHooks(void) {
    if (!SFIsCameraDaemon()) return;

    static BOOL installedMonitor = NO;
    static BOOL installedSession = NO;
    @synchronized ([NSProcessInfo class]) {
        SEL selector = NSSelectorFromString(@"hasBackgroundCameraAccess");

        if (!installedMonitor) {
            Class cls = objc_getClass("FigCaptureClientApplicationStateMonitorClient");
            if (!cls) SFCamdDebug(@"clsmiss");
            if (SFReplaceInstanceMethod(cls, selector,
                                        (IMP)SFMonitorHasBackgroundCameraAccess,
                                        (IMP *)&gOriginalMonitorHasBackgroundCameraAccess)) {
                installedMonitor = YES;
                SFDaemonLog(@"已接管 FigCaptureClientApplicationStateMonitorClient");
                SFCamdDebug(@"hooked");
            }
        }

        if (!installedSession) {
            Class cls = objc_getClass("FigCaptureClientSessionMonitorClient");
            if (!cls) SFCamdDebug(@"clsmiss");
            if (SFReplaceInstanceMethod(cls, selector,
                                        (IMP)SFSessionClientHasBackgroundCameraAccess,
                                        (IMP *)&gOriginalSessionClientHasBackgroundCameraAccess)) {
                installedSession = YES;
                SFDaemonLog(@"已接管 FigCaptureClientSessionMonitorClient");
                SFCamdDebug(@"hooked");
            }
        }
    }
}

// CoreMedia 的 fig 框架可能比我们晚加载，所以每加载一个 image 就再试一次
static void SFImageDidLoad(const struct mach_header *header, intptr_t slide) {
    (void)header;
    (void)slide;
    SFInstallCameraHooks();
}

// 通知万一没送到（ElleKit 对 NULL 名字注册在个别组合上不生效），
// 用轮询兜底：0.5 秒看一眼牌子，代价可以忽略，但能保证授权一定生效。
static void SFStartGrantPolling(void) {
    dispatch_queue_t queue = dispatch_queue_create("com.muzikeji.splitfloat.camgrant.poll",
                                                   DISPATCH_QUEUE_SERIAL);
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    dispatch_source_set_timer(timer, dispatch_walltime(NULL, 0),
                              500 * NSEC_PER_MSEC, 100 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(timer, ^{
        if (gGrantBundleID.length > 0) return;
        NSString *grant = SFGrantFromDisk();
        if (grant.length == 0) return;
        gGrantBundleID = [grant copy];
        SFDaemonLog(@"轮询拿到授权：%@", grant);
        SFCamdDebug(@"grant");
    });
    dispatch_resume(timer);
}

__attribute__((constructor)) static void MuziSplitCamdBootstrap(void) {
    if (!SFIsCameraDaemon()) return;

    // 先 ping 一下：SpringBoard 侧会把它写进日志，用来确认「守护进程到底注入没」
    SFCamdDebug(@"in");

    SFDaemonLog(@"相机守护进程补丁已注入（%@）",
                [NSProcessInfo processInfo].processName);

    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                    NULL, SFGrantNotificationCallback, NULL, NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);

    // 兜底：进程重启后从偏好/文件里把上一次的牌子捞回来
    SFDaemonLog(@"启动时读到的授权 = %@", SFGrantedBundleID() ?: @"（无）");

    _dyld_register_func_for_add_image(SFImageDidLoad);
    SFInstallCameraHooks();
    SFStartGrantPolling();
}
