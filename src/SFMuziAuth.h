//
//  SFMuziAuth.h
//  MuziSplit 授权接入层（与 MUPill 完全同一套 MuziAuthShield 授权体系）
//
//  设计要点（与 MUPill 保持一致，所以同一个激活码在两边都算激活）：
//  · 同一台授权服务器  https://s.i58.xyz/shield
//  · 同一个 productID  com.muzi.mutool（MUPill / MUtool 完整版 / MuziSplit 通用）
//  · 同一个共享存储域  com.muzi.mupillprefs
//      → 激活态写在共享 plist + cfprefsd 域里，任一插件激活，另一个立刻读到；
//        另一方注销，这边也同步失效。
//  · 同一个 UDID 键    MUToolUDID（设备绑定，换设备要重新激活）
//
//  Ed25519 验签 + 7 天 token + 到期自动续期全部由 Shield/MuziAuthShield 完成，
//  这里只做：一次性配置、UDID 同步、激活态进程内缓存（60s TTL）、激活/注销封装。
//

#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import "MuziAuthShield.h"

#define SF_SHIELD_SERVER_URL @"https://s.i58.xyz/shield"
#define SF_LICENSE_PRODUCT_ID @"com.muzi.mutool"
#define SF_LICENSE_PREFS_ID @"com.muzi.mupillprefs"
#define SF_LICENSE_UDID_KEY @"MUToolUDID"

/// 授权状态进程内缓存：UI 刷新路径会高频调用，每次判定都要 Ed25519 验签
#define kSFActivationCacheTTL 60.0

/// 与 MUPill 写同一份 plist。roothide 下 /var/jb 指向 jbroot，
/// MUPill 的 jbroot(@"/var/mobile/...") 即展开成这条路径；两边任一条都能被 cfprefsd 域兜底。
static NSString *SFLicensePlistPath(void) {
    static NSString *cached = nil;
    if (cached) return cached;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *roothidePath = @"/var/jb/var/mobile/Library/Preferences/com.muzi.mupillprefs.plist";
    NSString *realPath = @"/var/mobile/Library/Preferences/com.muzi.mupillprefs.plist";
    if ([fm fileExistsAtPath:roothidePath]) cached = roothidePath;
    else if ([fm fileExistsAtPath:realPath]) cached = realPath;
    else cached = roothidePath;   // 还没激活过：跟 MUPill 落到同一处
    return cached;
}

static NSString *gSFLicenseUDIDCached = nil;
static BOOL gSFLicenseUDIDCachedSet = NO;

static NSString *SFLicenseUDID(void) {
    if (gSFLicenseUDIDCachedSet) return gSFLicenseUDIDCached;
    NSString *udid = nil;
    void *mg = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_LAZY);
    if (mg) {
        CFStringRef (*MGCopyAnswer)(CFStringRef) = (CFStringRef (*)(CFStringRef))dlsym(mg, "MGCopyAnswer");
        if (MGCopyAnswer) {
            CFStringRef r = MGCopyAnswer(CFSTR("UniqueDeviceID"));
            udid = (__bridge_transfer NSString *)r;
        }
    }
    if (!udid.length) {
        CFStringRef domain = (__bridge CFStringRef)SF_LICENSE_PREFS_ID;
        CFPreferencesAppSynchronize(domain);
        NSString *prefsUDID = (__bridge_transfer NSString *)CFPreferencesCopyAppValue(
            (__bridge CFStringRef)SF_LICENSE_UDID_KEY, domain);
        if (prefsUDID.length) udid = prefsUDID;
    }
    gSFLicenseUDIDCached = udid ?: @"";
    gSFLicenseUDIDCachedSet = YES;
    return gSFLicenseUDIDCached;
}

/// 让沙盒进程（设置页 / 注入的 App）也能从 cfprefsd 读到 UDID
static void SFSyncLicenseUDIDToCfprefsd(void) {
    NSString *udid = SFLicenseUDID();
    if (!udid.length) return;
    CFStringRef domain = (__bridge CFStringRef)SF_LICENSE_PREFS_ID;
    CFPreferencesAppSynchronize(domain);
    NSString *prefsUDID = (__bridge_transfer NSString *)CFPreferencesCopyAppValue(
        (__bridge CFStringRef)SF_LICENSE_UDID_KEY, domain);
    if ([prefsUDID isEqualToString:udid]) return;
    CFPreferencesSetAppValue((__bridge CFStringRef)SF_LICENSE_UDID_KEY,
                             (__bridge CFPropertyListRef)udid, domain);
    CFPreferencesAppSynchronize(domain);
}

/// 进程内一次性初始化。SF_SHIELD_OWNER 只在 SpringBoard 里定义，
/// 避免设置页和插件同时跑自动续期（MUPill 同样做法）。
static void SFShieldSetupOnce(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [MuziAuthShield configureSharedStorageWithDomain:SF_LICENSE_PREFS_ID
                                               plistPath:SFLicensePlistPath()
                                                 udidKey:SF_LICENSE_UDID_KEY];
        [MuziAuthShield configureWithServerURL:SF_SHIELD_SERVER_URL
                                     productID:SF_LICENSE_PRODUCT_ID];
        SFSyncLicenseUDIDToCfprefsd();
#ifdef SF_SHIELD_OWNER
        [[MuziAuthShield shared] startAutoRenew];
#endif
    });
}

static BOOL gSFActivatedCached = NO;
static BOOL gSFActivatedCachedSet = NO;
static CFAbsoluteTime gSFActivatedCachedAt = 0;

static void SFInvalidateActivationCache(void) {
    gSFActivatedCachedSet = NO;
    gSFActivatedCached = NO;
    gSFActivatedCachedAt = 0;
    gSFLicenseUDIDCachedSet = NO;
    gSFLicenseUDIDCached = nil;
}

static BOOL SFIsActivated(void) {
    SFShieldSetupOnce();
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (gSFActivatedCachedSet && (now - gSFActivatedCachedAt) < kSFActivationCacheTTL) {
        return gSFActivatedCached;
    }
    gSFActivatedCachedSet = YES;
    gSFActivatedCachedAt = now;
    gSFActivatedCached = [[MuziAuthShield shared] isAuthorizedForProduct:SF_LICENSE_PRODUCT_ID];
    return gSFActivatedCached;
}

static void SFActivateWithCode(NSString *code, void (^completion)(BOOL success, NSString *message)) {
    SFShieldSetupOnce();
    NSString *trimmed = [code stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) {
        if (completion) completion(NO, @"激活码不能为空");
        return;
    }
    [[MuziAuthShield shared] activateWithCode:trimmed
                                      product:SF_LICENSE_PRODUCT_ID
                                   completion:^(BOOL success, NSError *error) {
        if (success) {
            SFInvalidateActivationCache();
            if (completion) completion(YES, nil);
            return;
        }
        NSString *msg = error.localizedDescription;
        if (error.code == MuziShieldErrorNetwork) {
            msg = @"无法连接授权服务器，请检查网络后重试";
        }
        if (msg.length == 0) msg = @"激活失败，请稍后重试";
        if (completion) completion(NO, msg);
    }];
}

static void SFDeactivateLicense(void) {
    SFShieldSetupOnce();
    [[MuziAuthShield shared] resetForProduct:SF_LICENSE_PRODUCT_ID];
    SFInvalidateActivationCache();
}

/// 授权门控总开关：默认开。极端情况下（授权服务器长期不可达且 token 已过期）
/// 用户可以在 Filza 里把 SFRequireLicense 设成 false 解锁本体，不至于被彻底锁死。
/// 注意：直接读 CFPreferences，避免设置页 bundle 依赖 SFPreferences.m。
static BOOL SFLaunchAllowed(void) {
    CFStringRef domain = CFSTR("com.muzikeji.splitfloat");
    CFPreferencesAppSynchronize(domain);
    CFPropertyListRef value = CFPreferencesCopyAppValue(CFSTR("SFRequireLicense"), domain);
    BOOL required = YES;
    if (value) {
        if (CFGetTypeID(value) == CFBooleanGetTypeID()) required = CFBooleanGetValue((CFBooleanRef)value);
        CFRelease(value);
    }
    if (!required) return YES;
    return SFIsActivated();
}
