//
//  MuziSplitURL.m
//  注入 launchservicesd（lsd）的 URL Schemes 拦截。
//
//  为什么放在 lsd：任何一个 App 想用 URL scheme 唤起另一个 App，最后都要经过
//  launchservicesd 解析「这个 scheme 归谁」。在源头拦一次，就覆盖所有 App，
//  不用给每个 App 单独注入（App 进程那条路只在已注入的 App 里有效，覆盖不全）。
//
//  拦到之后：把目标 bundle 用 darwin 通知名报给 SpringBoard（…cam.uf.<bundle>），
//  由 SpringBoard 开成小窗；同时直接对调用方返回「成功」，避免系统再全屏开一次。
//

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "SFCamdShared.h"

static BOOL gURLInterceptEnabled = YES;

static BOOL (*gOpenSensitiveURLWithOptions)(id, SEL, id, id);
static BOOL (*gOpenSensitiveURLWithOptionsError)(id, SEL, id, id, id *);
static BOOL (*gOpenURLWithOptionsError)(id, SEL, id, id, id *);
static BOOL (*gOpenURLWithOptions)(id, SEL, id, id);

static BOOL SFIsLSD(void) {
    NSString *name = [NSProcessInfo processInfo].processName.lowercaseString;
    return [name isEqualToString:@"lsd"];
}

static NSString *SFBundleForURL(id workspace, id url) {
    if (!workspace || !url) return nil;
    SEL lookup = NSSelectorFromString(@"applicationForOpeningURL:");
    if (![workspace respondsToSelector:lookup]) return nil;
    id proxy = ((id (*)(id, SEL, id))objc_msgSend)(workspace, lookup, url);
    if (!proxy) return nil;
    @try {
        id value = [proxy valueForKey:@"bundleIdentifier"];
        if ([value isKindOfClass:[NSString class]] && [value length] > 0) return value;
    } @catch (NSException *exception) {
    }
    return nil;
}

// 返回 YES = 已经改写为小窗启动，调用方按「成功」处理
static BOOL SFIntercept(id workspace, id url) {
    if (!gURLInterceptEnabled) return NO;

    NSString *bundle = SFBundleForURL(workspace, url);
    if (bundle.length == 0) return NO;
    if ([bundle isEqualToString:@"com.apple.springboard"]) return NO;

    // 落盘 + 固定通知名：SpringBoard 只认这一条，不需要预先注册过这个 App
    [bundle writeToFile:kCamdURLTargetFile atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    SFCamdPost(kCamdURLTargetNotify);
    // 兼容旧版 SpringBoard：per-bundle 事件照发不误
    SFCamdPost([NSString stringWithFormat:@"com.muzikeji.splitfloat.cam.uf.%@", bundle]);
    SFCamdDebug(@"uf");
    return YES;
}

static BOOL SFHookedOpenSensitiveURLWithOptions(id self, SEL _cmd, id url, id options) {
    if (SFIntercept(self, url)) return YES;
    return gOpenSensitiveURLWithOptions ? gOpenSensitiveURLWithOptions(self, _cmd, url, options) : NO;
}

static BOOL SFHookedOpenSensitiveURLWithOptionsError(id self, SEL _cmd, id url, id options, id *error) {
    if (SFIntercept(self, url)) return YES;
    return gOpenSensitiveURLWithOptionsError
        ? gOpenSensitiveURLWithOptionsError(self, _cmd, url, options, error) : NO;
}

static BOOL SFHookedOpenURLWithOptionsError(id self, SEL _cmd, id url, id options, id *error) {
    if (SFIntercept(self, url)) return YES;
    return gOpenURLWithOptionsError ? gOpenURLWithOptionsError(self, _cmd, url, options, error) : NO;
}

static BOOL SFHookedOpenURLWithOptions(id self, SEL _cmd, id url, id options) {
    if (SFIntercept(self, url)) return YES;
    return gOpenURLWithOptions ? gOpenURLWithOptions(self, _cmd, url, options) : NO;
}

static BOOL SFReplace(Class cls, NSString *selectorName, IMP replacement, IMP *original) {
    Method method = class_getInstanceMethod(cls, NSSelectorFromString(selectorName));
    if (!method) return NO;
    if (original) *original = method_getImplementation(method);
    method_setImplementation(method, replacement);
    return YES;
}

static void SFURLSwitchCallback(CFNotificationCenterRef center, void *observer,
                                CFNotificationName name, const void *object,
                                CFDictionaryRef userInfo) {
    NSString *value = [(__bridge NSString *)name lastPathComponent];
    gURLInterceptEnabled = [value isEqualToString:@"1"];
}

static void SFInstallURLHooks(void) {
    if (!SFIsLSD()) return;

    Class cls = objc_getClass("LSApplicationWorkspace");
    if (!cls) return;

    static BOOL installed = NO;
    @synchronized ([NSProcessInfo class]) {
        if (installed) return;
        installed = YES;
    }

    BOOL any = NO;
    any |= SFReplace(cls, @"openSensitiveURL:withOptions:",
                     (IMP)SFHookedOpenSensitiveURLWithOptions, (IMP *)&gOpenSensitiveURLWithOptions);
    any |= SFReplace(cls, @"openSensitiveURL:withOptions:error:",
                     (IMP)SFHookedOpenSensitiveURLWithOptionsError,
                     (IMP *)&gOpenSensitiveURLWithOptionsError);
    any |= SFReplace(cls, @"openURL:withOptions:error:",
                     (IMP)SFHookedOpenURLWithOptionsError, (IMP *)&gOpenURLWithOptionsError);
    any |= SFReplace(cls, @"openURL:withOptions:",
                     (IMP)SFHookedOpenURLWithOptions, (IMP *)&gOpenURLWithOptions);

    SFCamdDebug(any ? @"urlhooked" : @"urlmiss");
}

__attribute__((constructor)) static void MuziSplitURLBootstrap(void) {
    if (!SFIsLSD()) return;

    SFCamdDebug(@"in");

    CFNotificationCenterRef center = CFNotificationCenterGetDarwinNotifyCenter();
    CFNotificationCenterAddObserver(center, NULL, SFURLSwitchCallback,
                                    (__bridge CFStringRef)[kCamdURLSwitchPrefix stringByAppendingString:@"1"],
                                    NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(center, NULL, SFURLSwitchCallback,
                                    (__bridge CFStringRef)[kCamdURLSwitchPrefix stringByAppendingString:@"0"],
                                    NULL, CFNotificationSuspensionBehaviorDeliverImmediately);

    SFInstallURLHooks();
}
