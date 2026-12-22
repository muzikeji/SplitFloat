//
//  MuziAuthShield.m
//  MuziAuthShield
//

#import "MuziAuthShield.h"
#import "DXShieldCrypto.h"
#import "DXTweakGuard.h"
#import "shield_public.h"

#import <Security/Security.h>
#import <UIKit/UIKit.h>
#import <CommonCrypto/CommonCryptor.h>
#import <CommonCrypto/CommonHMAC.h>
#import <sys/sysctl.h>
#import <mach/mach_time.h>
#import <sys/time.h>
#import <time.h>
#import <dlfcn.h>

NSString * const MuziShieldErrorDomain = @"com.muzi.shield";

// 与服务端 config.php 保持一致
static const NSTimeInterval kMuziTokenTTL      = 7 * 24 * 3600;   // 令牌 7 天
static const NSTimeInterval kMuziRenewAhead    = 24 * 3600;       // 到期前 24h 开始续期
static const NSTimeInterval kMuziGrace         = 2 * 24 * 3600;   // 过期后宽限 2 天
static const NSTimeInterval kMuziClockSkew     = 300;             // 时间异常判定阈值
static const NSTimeInterval kMuziCheckInterval = 6 * 3600;        // 自动检查间隔

static NSString * const kKeychainService = @"com.muzi.shield";
static NSString * const kDomainToken     = @"MuziShield-Token-v1";
static NSString * const kFeatureSalt     = @"MuziShield-Feature-v1";

// 共享存储模式（多进程 tweak）：为 nil 时沿用 Keychain + 沙盒 Caches
static NSString *gSharedPrefsDomain = nil;
static NSString *gSharedPlistPath   = nil;
static NSString *gSharedUDIDKey     = nil;

#pragma mark - Keychain

static NSData *DXKCGet(NSString *account) {
    NSDictionary *q = @{
        (__bridge id)kSecClass:       (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kKeychainService,
        (__bridge id)kSecAttrAccount: account,
        (__bridge id)kSecReturnData:  @YES,
        (__bridge id)kSecMatchLimit:  (__bridge id)kSecMatchLimitOne,
    };
    CFTypeRef out = NULL;
    OSStatus st = SecItemCopyMatching((__bridge CFDictionaryRef)q, &out);
    if (st != errSecSuccess || !out) return nil;
    return (__bridge_transfer NSData *)out;
}

static BOOL DXKCSet(NSString *account, NSData *data) {
    NSDictionary *base = @{
        (__bridge id)kSecClass:       (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kKeychainService,
        (__bridge id)kSecAttrAccount: account,
    };
    SecItemDelete((__bridge CFDictionaryRef)base);
    NSMutableDictionary *add = [base mutableCopy];
    add[(__bridge id)kSecValueData] = data;
    add[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    return SecItemAdd((__bridge CFDictionaryRef)add, NULL) == errSecSuccess;
}

#pragma mark - 共享存储（多进程）

static id DXSharedRawGet(NSString *key) {
    if (key.length == 0) return nil;
    // 优先 CFPreferences：沙盒进程可读，且是跨进程的权威值
    if (gSharedPrefsDomain.length) {
        CFPreferencesAppSynchronize((__bridge CFStringRef)gSharedPrefsDomain);
        CFPropertyListRef v = CFPreferencesCopyAppValue(
            (__bridge CFStringRef)key, (__bridge CFStringRef)gSharedPrefsDomain);
        if (v) return (__bridge_transfer id)v;
    }
    // 回退物理 plist：root 进程（thermalmonitord 等）读 jbroot 路径
    if (gSharedPlistPath.length) {
        NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:gSharedPlistPath];
        id v = dict[key];
        if (v) return v;
    }
    return nil;
}

static NSData *DXSharedDataGet(NSString *key) {
    id v = DXSharedRawGet(key);
    if ([v isKindOfClass:[NSData class]]) return v;
    if ([v isKindOfClass:[NSString class]]) return [(NSString *)v dataUsingEncoding:NSUTF8StringEncoding];
    return nil;
}

static NSString *DXSharedStringGet(NSString *key) {
    id v = DXSharedRawGet(key);
    if ([v isKindOfClass:[NSString class]]) return v;
    if ([v isKindOfClass:[NSData class]]) return [[NSString alloc] initWithData:v encoding:NSUTF8StringEncoding];
    return nil;
}

static void DXSharedSet(NSString *key, id value) {
    if (key.length == 0) return;
    // 物理 plist：root 进程可读；沙盒进程写失败时由 cfprefsd 兜底
    if (gSharedPlistPath.length) {
        NSMutableDictionary *dict =
            [[NSDictionary dictionaryWithContentsOfFile:gSharedPlistPath] mutableCopy]
            ?: [NSMutableDictionary dictionary];
        if (value) dict[key] = value; else [dict removeObjectForKey:key];
        [dict writeToFile:gSharedPlistPath atomically:YES];
    }
    // cfprefsd：沙盒进程读 jbroot 被拒时的跨进程通道
    if (gSharedPrefsDomain.length) {
        CFPreferencesSetAppValue((__bridge CFStringRef)key,
                                 (__bridge CFPropertyListRef)value,
                                 (__bridge CFStringRef)gSharedPrefsDomain);
        CFPreferencesAppSynchronize((__bridge CFStringRef)gSharedPrefsDomain);
    }
}

static NSData *DXKVGet(NSString *account) {
    if (gSharedPrefsDomain.length) return DXSharedDataGet(account);
    return DXKCGet(account);
}

static BOOL DXKVSet(NSString *account, NSData *data) {
    if (gSharedPrefsDomain.length) {
        DXSharedSet(account, data);
        return YES;
    }
    return DXKCSet(account, data);
}

static void DXKVRemove(NSString *account) {
    if (gSharedPrefsDomain.length) {
        DXSharedSet(account, nil);
        return;
    }
    SecItemDelete((__bridge CFDictionaryRef)@{
        (__bridge id)kSecClass:       (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kKeychainService,
        (__bridge id)kSecAttrAccount: account,
    });
}

#pragma mark - 时间

/// 连续时钟（自设备启动起，不受用户修改系统时间影响，且包含休眠时间）。
/// iOS 上 CLOCK_MONOTONIC/mach_absolute_time 在设备休眠时会暂停，若用它和墙钟比较，
/// 正常熄屏待机就会被误判为"改时间"，已激活用户会被判成未授权（注销后误弹激活提醒）。
/// 这里改用 mach_continuous_time，只在用户真正修改系统时间时才会出现偏差。
static double DXMonotonic(void) {
    static mach_timebase_info_data_t tb;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ mach_timebase_info(&tb); });
    uint64_t t = mach_continuous_time();
    if (tb.denom == 0) return 0;
    return (double)t * (double)tb.numer / (double)tb.denom / 1e9;
}

/// 本次启动的时间戳（秒），用于识别重启（重启后单调时钟归零）
static double DXBootTime(void) {
    struct timeval bt;
    size_t len = sizeof(bt);
    int mib[2] = {CTL_KERN, KERN_BOOTTIME};
    if (sysctl(mib, 2, &bt, &len, NULL, 0) != 0) return 0;
    return (double)bt.tv_sec + (double)bt.tv_usec / 1e6;
}

static NSDictionary *DXJSONFromData(NSData *d) {
    if (!d) return nil;
    id o = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
    return [o isKindOfClass:[NSDictionary class]] ? o : nil;
}

static NSData *DXDataFromJSON(id obj) {
    if (!obj) return nil;
    return [NSJSONSerialization dataWithJSONObject:obj options:0 error:nil];
}

#pragma mark - SDK

@interface MuziAuthShield () {
    dispatch_queue_t _queue;
    dispatch_source_t _timer;
}
@property (nonatomic, copy) NSString *productID;
@property (nonatomic, copy) NSString *serverURL;
@end

// 私有方法前向声明：避免编译器把未声明方法的返回类型默认成 id
@interface MuziAuthShield (Private)
- (NSString *)deviceDigest;
- (NSString *)stateAccount:(NSString *)productID;
- (NSString *)fallbackPath:(NSString *)productID;
- (NSData *)localKey;
- (NSData *)encryptAES:(NSData *)data key:(NSData *)key iv:(NSData *)iv;
- (NSDictionary *)loadState:(NSString *)productID;
- (void)saveState:(NSDictionary *)state product:(NSString *)productID;
- (NSDictionary *)decodeToken:(NSString *)token;
- (int64_t)effectiveNow:(NSDictionary *)state;
- (BOOL)detectClockAnomaly:(NSDictionary *)state;
- (NSError *)errorWithCode:(MuziShieldErrorCode)code message:(NSString *)msg;
- (void)postAction:(NSString *)action
              body:(NSDictionary *)body
           headers:(NSDictionary *)headers
        completion:(void (^)(NSDictionary *resp, NSInteger status, NSError *err))completion;
- (NSError *)mapServerError:(NSDictionary *)resp status:(NSInteger)status;
- (void)handleTokenResponse:(NSDictionary *)resp product:(NSString *)productID;
- (NSData *)decryptFeatureBlob:(NSString *)blob token:(NSString *)token;
@end

@implementation MuziAuthShield

+ (instancetype)shared {
    static MuziAuthShield *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[MuziAuthShield alloc] init]; });
    return s;
}

+ (void)configureWithServerURL:(NSString *)serverURL productID:(NSString *)productID {
    MuziAuthShield *s = [self shared];
    s.serverURL = [serverURL stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    while ([s.serverURL hasSuffix:@"/"]) {
        s.serverURL = [s.serverURL substringToIndex:s.serverURL.length - 1];
    }
    s.productID = productID;
}

+ (void)configureSharedStorageWithDomain:(NSString *)prefsDomain
                               plistPath:(NSString *)plistPath
                                 udidKey:(NSString *)udidKey {
    gSharedPrefsDomain = [prefsDomain copy];
    gSharedPlistPath   = [plistPath copy];
    gSharedUDIDKey     = [udidKey copy];
}

+ (BOOL)sharedStorageEnabled {
    return gSharedPrefsDomain.length > 0;
}

- (void)writeSharedUDIDIfNeeded:(NSString *)udid {
    if (gSharedUDIDKey.length == 0 || udid.length == 0) return;
    NSString *existing = DXSharedStringGet(gSharedUDIDKey);
    if ([existing isEqualToString:udid]) return;
    DXSharedSet(gSharedUDIDKey, udid);
}

- (instancetype)init {
    if (self = [super init]) {
        _queue = dispatch_queue_create("com.muzi.shield.queue", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

#pragma mark 设备标识

- (NSString *)deviceUDID {
    static NSString *cached = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *mg = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_LAZY);
        if (mg) {
            CFStringRef (*MGCopyAnswer)(CFStringRef) =
                (CFStringRef (*)(CFStringRef))dlsym(mg, "MGCopyAnswer");
            if (MGCopyAnswer) {
                CFStringRef v = MGCopyAnswer(CFSTR("UniqueDeviceID"));
                if (v) {
                    cached = [(__bridge_transfer NSString *)v copy];
                }
            }
        }
        if (cached.length) {
            // SpringBoard / 设置 / root 进程拿到后写入共享域，供沙盒进程回退
            [self writeSharedUDIDIfNeeded:cached];
        }
        if (cached.length == 0 && gSharedUDIDKey.length) {
            // 沙盒进程（mobilephone 等）MGCopyAnswer 返回空：读共享 UDID，
            // 不能退回 IDFV——那会让设备摘要与其他进程不一致
            cached = DXSharedStringGet(gSharedUDIDKey);
        }
        if (cached.length == 0) {
            cached = [[[UIDevice currentDevice] identifierForVendor] UUIDString];
        }
        if (cached.length == 0) cached = @"unknown-device";
    });
    return cached;
}

- (NSString *)deviceUUID {
    static NSString *cached = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (gSharedPrefsDomain.length) {
            // 共享模式：由 UDID 确定性派生，避免各进程 Keychain 首次生成不同 UUID
            NSString *msg = [NSString stringWithFormat:@"MuziShield-DevUUID-v1|%@", self.deviceUDID ?: @""];
            cached = [DXShieldCrypto hexFromData:
                      [DXShieldCrypto sha256:[msg dataUsingEncoding:NSUTF8StringEncoding]]];
            return;
        }
        NSData *d = DXKVGet(@"dev.uuid");
        NSString *s = d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : nil;
        if (s.length == 0) {
            s = [[NSUUID UUID] UUIDString].lowercaseString;
            DXKVSet(@"dev.uuid", [s dataUsingEncoding:NSUTF8StringEncoding]);
        }
        cached = s;
    });
    return cached;
}

- (NSString *)deviceDigest {
    NSString *msg = [NSString stringWithFormat:@"MuziShield-Dev-v1|%@|%@",
                     self.deviceUDID.uppercaseString, self.deviceUUID.lowercaseString];
    NSString *hex = [DXShieldCrypto hexFromData:[DXShieldCrypto sha256:[msg dataUsingEncoding:NSUTF8StringEncoding]]];
    return [hex substringToIndex:32];
}

#pragma mark 本地状态存取

- (NSString *)stateAccount:(NSString *)productID {
    return [@"state." stringByAppendingString:productID ?: @""];
}

/// 状态优先存 Keychain；失败则用设备绑定密钥加密后落盘（复制到其他设备无法解密）
- (NSDictionary *)loadState:(NSString *)productID {
    NSData *raw = DXKVGet([self stateAccount:productID]);
    if (raw) return DXJSONFromData(raw);

    if (gSharedPrefsDomain.length) return nil;   // 共享模式不再用沙盒加密回退

    NSString *path = [self fallbackPath:productID];
    NSData *enc = [NSData dataWithContentsOfFile:path];
    if (!enc) return nil;
    NSData *key = [self localKey];
    // 文件格式：iv(16) | ct | mac(32)
    if (enc.length < 48) return nil;
    NSData *iv = [enc subdataWithRange:NSMakeRange(0, 16)];
    NSData *ct = [enc subdataWithRange:NSMakeRange(16, enc.length - 48)];
    NSData *mac = [enc subdataWithRange:NSMakeRange(enc.length - 32, 32)];
    NSMutableData *mi = [NSMutableData dataWithData:iv];
    [mi appendData:ct];
    if (![DXShieldCrypto constantTimeEqual:[DXShieldCrypto hmacSHA256:mi key:key] b:mac]) return nil;
    NSData *plain = [DXShieldCrypto aes256CBCDecrypt:ct key:key iv:iv];
    return DXJSONFromData(plain);
}

- (void)saveState:(NSDictionary *)state product:(NSString *)productID {
    NSData *json = DXDataFromJSON(state);
    if (!json) return;
    if (DXKVSet([self stateAccount:productID], json)) return;

    if (gSharedPrefsDomain.length) return;   // 共享模式不再用沙盒加密回退

    // 回退：设备绑定密钥加密落盘
    NSData *key = [self localKey];
    NSMutableData *iv = [NSMutableData dataWithLength:16];
    SecRandomCopyBytes(kSecRandomDefault, 16, iv.mutableBytes);
    NSData *ct = [self encryptAES:json key:key iv:iv];
    if (!ct) return;
    NSMutableData *mi = [NSMutableData dataWithData:iv];
    [mi appendData:ct];
    NSData *mac = [DXShieldCrypto hmacSHA256:mi key:key];
    NSMutableData *out = [NSMutableData dataWithData:mi];
    [out appendData:mac];
    [out writeToFile:[self fallbackPath:productID] atomically:YES];
}

- (NSData *)localKey {
    NSString *msg = [NSString stringWithFormat:@"MuziShield-Local-v1|%@|%@", self.deviceUDID, self.deviceUUID];
    return [DXShieldCrypto sha256:[msg dataUsingEncoding:NSUTF8StringEncoding]];
}

- (NSString *)fallbackPath:(NSString *)productID {
    NSString *safe = [[productID componentsSeparatedByCharactersInSet:
                       [[NSCharacterSet alphanumericCharacterSet] invertedSet]] componentsJoinedByString:@"_"];
    // 优先 Caches（不会被系统随时清理）；临时目录仅作最后回退
    NSArray *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES);
    NSString *base = caches.firstObject ?: NSTemporaryDirectory();
    return [base stringByAppendingPathComponent:
            [NSString stringWithFormat:@"com.muzi.shield.%@.state", safe]];
}

/// AES 加密辅助（PKCS7，与 CommonCrypto 默认一致）
- (nullable NSData *)encryptAES:(NSData *)data key:(NSData *)key iv:(NSData *)iv {
    size_t outLen = 0;
    NSMutableData *out = [NSMutableData dataWithLength:data.length + kCCBlockSizeAES128];
    CCCryptorStatus st = CCCrypt(kCCEncrypt, kCCAlgorithmAES, kCCOptionPKCS7Padding,
                                 key.bytes, key.length, iv.bytes,
                                 data.bytes, data.length,
                                 out.mutableBytes, out.length, &outLen);
    if (st != kCCSuccess) return nil;
    out.length = outLen;
    return out;
}

#pragma mark Token 解析

/// 验签并返回 payload；失败返回 nil
- (NSDictionary *)decodeToken:(NSString *)token {
    NSArray *parts = [token componentsSeparatedByString:@"."];
    if (parts.count != 3 || ![parts[0] isEqualToString:@"MS1"]) return nil;

    NSData *sig = [DXShieldCrypto dataFromBase64URL:parts[2]];
    if (sig.length != 64) return nil;

    NSString *msg = [NSString stringWithFormat:@"%@.%@", kDomainToken, parts[1]];
    NSData *pub = [NSData dataWithBytes:kMuziShieldPublicKey length:32];
    if (![DXShieldCrypto verifyEd25519Signature:sig
                                        message:[msg dataUsingEncoding:NSUTF8StringEncoding]
                                      publicKey:pub]) {
        return nil;
    }
    NSData *payloadData = [DXShieldCrypto dataFromBase64URL:parts[1]];
    return DXJSONFromData(payloadData);
}

- (int64_t)effectiveNow:(NSDictionary *)state {
    NSTimeInterval offset = [state[@"offset"] doubleValue];
    return (int64_t)([[NSDate date] timeIntervalSince1970] + offset);
}

/// 时间异常检测：单调时钟经过时间与墙钟经过时间不一致 → 用户改了系统时间
- (BOOL)detectClockAnomaly:(NSDictionary *)state {
    if (!state[@"mono_cont_at_renew"] || !state[@"server_now_at_renew"]) return NO;
    double bootNow = DXBootTime();
    double bootThen = [state[@"boot_sec"] doubleValue];
    if (fabs(bootNow - bootThen) > 1.0) return NO;  // 重启过，单调时钟不可比

    double monoElapsed = DXMonotonic() - [state[@"mono_cont_at_renew"] doubleValue];
    double wallElapsed = (double)[self effectiveNow:state] - [state[@"server_now_at_renew"] doubleValue];
    return fabs(monoElapsed - wallElapsed) > kMuziClockSkew;
}

#pragma mark 状态判定

- (MuziShieldStatus)statusForProduct:(NSString *)productID {
    productID = productID ?: self.productID;
    if (productID.length == 0) return MuziShieldStatusUnlicensed;

    NSDictionary *state = [self loadState:productID];
    if (!state || ![state[@"token"] isKindOfClass:[NSString class]]) return MuziShieldStatusUnlicensed;
    if ([state[@"revoked"] boolValue]) return MuziShieldStatusRevoked;

    NSDictionary *p = [self decodeToken:state[@"token"]];
    if (!p) return MuziShieldStatusUnlicensed;              // 签名无效/被篡改

    if (![p[@"dev"] isEqual:self.deviceDigest]) return MuziShieldStatusUnlicensed;  // 状态被复制

    int64_t exp = [p[@"exp"] longLongValue];
    int64_t now = [self effectiveNow:state];

    if ([self detectClockAnomaly:state]) return MuziShieldStatusClockAnomaly;
    if (now <= exp) return MuziShieldStatusActive;
    if (now <= exp + (int64_t)kMuziGrace) return MuziShieldStatusGrace;
    return MuziShieldStatusExpired;
}

- (BOOL)isAuthorizedForProduct:(NSString *)productID {
    return [self isAuthorizedForProduct:productID allowGrace:YES];
}

- (BOOL)isAuthorizedForProduct:(NSString *)productID allowGrace:(BOOL)allowGrace {
    MuziShieldStatus st = [self statusForProduct:productID];
    if (st == MuziShieldStatusActive) return YES;
    if (st == MuziShieldStatusGrace && allowGrace) return YES;
    // Grace 也允许：功能已由服务端 feature_blob 控制，超过宽限由定时器撤销
    return NO;
}

- (NSTimeInterval)remainingSecondsForProduct:(NSString *)productID {
    NSDictionary *state = [self loadState:productID ?: self.productID];
    if (!state) return 0;
    NSDictionary *p = [self decodeToken:state[@"token"]];
    if (!p) return 0;
    return (NSTimeInterval)([p[@"exp"] longLongValue] - [self effectiveNow:state]);
}

#pragma mark 网络

- (NSError *)errorWithCode:(MuziShieldErrorCode)code message:(NSString *)msg {
    return [NSError errorWithDomain:MuziShieldErrorDomain code:code
                           userInfo:@{NSLocalizedDescriptionKey: msg ?: @"授权服务错误"}];
}

- (void)postAction:(NSString *)action
              body:(NSDictionary *)body
           headers:(NSDictionary *)headers
        completion:(void (^)(NSDictionary * _Nullable resp, NSInteger status, NSError * _Nullable err))completion
{
    NSString *urlStr = [NSString stringWithFormat:@"%@/api.php?action=%@", self.serverURL, action];
    NSURL *url = [NSURL URLWithString:urlStr];
    if (!url) {
        completion(nil, 0, [self errorWithCode:MuziShieldErrorNetwork message:@"服务端地址无效"]);
        return;
    }

    NSData *rawBody = DXDataFromJSON(body);
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"POST";
    req.timeoutInterval = 20;
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [req setValue:@"MuziShield/2.0" forHTTPHeaderField:@"User-Agent"];
    for (NSString *k in headers) [req setValue:headers[k] forHTTPHeaderField:k];
    req.HTTPBody = rawBody;

    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:req
        completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
            if (err) { completion(nil, 0, err); return; }
            NSInteger code = [(NSHTTPURLResponse *)resp statusCode];
            NSDictionary *json = DXJSONFromData(data);
            completion(json, code, nil);
        }];
    [task resume];
}

/// 统一错误归类：服务端错误码 → 本地错误
- (NSError *)mapServerError:(NSDictionary *)resp status:(NSInteger)status {
    NSString *e = resp[@"error"];
    NSString *msg = resp[@"message"];
    if ([e isEqualToString:@"REVOKED"]) return [self errorWithCode:MuziShieldErrorRevoked message:msg];
    if ([e isEqualToString:@"DEVICE_MISMATCH"]) return [self errorWithCode:MuziShieldErrorDeviceMismatch message:msg];
    if ([e isEqualToString:@"INVALID_CODE"] || [e isEqualToString:@"INVALID_CODE_SHAPE"]) {
        return [self errorWithCode:MuziShieldErrorInvalidCode message:msg];
    }
    if ([e isEqualToString:@"BAD_TOKEN"] || [e isEqualToString:@"STALE_TOKEN"] ||
        [e isEqualToString:@"TOKEN_EXPIRED"] || [e isEqualToString:@"EPOCH_AHEAD"]) {
        return [self errorWithCode:MuziShieldErrorTokenInvalid message:msg];
    }
    if ([e isEqualToString:@"NOT_ACTIVATED"]) return [self errorWithCode:MuziShieldErrorNotActivated message:msg];
    if ([e isEqualToString:@"CLOCK_SKEW"]) return [self errorWithCode:MuziShieldErrorClockAnomaly message:msg];
    return [self errorWithCode:MuziShieldErrorServer message:msg ?: [NSString stringWithFormat:@"服务端错误(%ld)", (long)status]];
}

#pragma mark 激活

- (void)activateWithCode:(NSString *)code
                 product:(NSString *)productID
              completion:(MuziShieldCompletion)completion
{
    productID = productID ?: self.productID;
    void (^done)(BOOL, NSError *) = ^(BOOL ok, NSError *e) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(ok, e); });
    };

    if (self.serverURL.length == 0 || productID.length == 0) {
        done(NO, [self errorWithCode:MuziShieldErrorServer message:@"SDK 未配置 serverURL/productID"]);
        return;
    }
    NSString *normalized = [[code stringByReplacingOccurrencesOfString:@"-" withString:@""]
                            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (normalized.length < 8) {
        done(NO, [self errorWithCode:MuziShieldErrorInvalidCode message:@"激活码格式不正确"]);
        return;
    }

    NSString *udid = self.deviceUDID;
    NSString *duuid = self.deviceUUID;
    NSDictionary *body = @{@"code": code ?: @"", @"udid": udid ?: @"", @"duuid": duuid ?: @"", @"prd": productID};

    __weak typeof(self) weakSelf = self;
    [self postAction:@"activate" body:body headers:nil
          completion:^(NSDictionary *resp, NSInteger status, NSError *err) {
        __strong typeof(weakSelf) self = weakSelf;
        if (err) { done(NO, [self errorWithCode:MuziShieldErrorNetwork message:err.localizedDescription]); return; }
        if (![resp[@"ok"] boolValue]) { done(NO, [self mapServerError:resp status:status]); return; }

        [self handleTokenResponse:resp product:productID];
        done(YES, nil);
        [DXTweakGuard noteAuthSuccess];
    }];
}

#pragma mark 处理 token 响应

- (void)handleTokenResponse:(NSDictionary *)resp product:(NSString *)productID {
    NSString *token = resp[@"token"];
    if (token.length == 0) return;

    NSDictionary *payload = [self decodeToken:token];
    if (!payload) return;   // 服务端返回的 token 验签失败：拒绝写入（防中间人伪造）

    int64_t serverNow = [resp[@"server_now"] longLongValue];
    double localNow = [[NSDate date] timeIntervalSince1970];

    NSMutableDictionary *state = [@{
        @"token": token,
        @"offset": @((double)serverNow - localNow),
        @"mono_cont_at_renew": @(DXMonotonic()),
        @"server_now_at_renew": @((double)serverNow),
        @"boot_sec": @(DXBootTime()),
        @"suspicious": @NO,
        @"revoked": @NO,
        @"iat": payload[@"iat"] ?: @0,
        @"exp": payload[@"exp"] ?: @0,
        @"epoch": payload[@"ep"] ?: @0,
        @"last_sync": @(localNow),
    } mutableCopy];

    // 功能数据：用 token 签名派生密钥解密，明文只缓存在内存/加密状态中
    NSString *blob = resp[@"feature_blob"];
    if ([blob isKindOfClass:[NSString class]] && blob.length > 0) {
        NSData *plain = [self decryptFeatureBlob:blob token:token];
        if (plain) {
            state[@"feature_blob"] = blob;
            state[@"feature_plain"] = [[NSString alloc] initWithData:plain encoding:NSUTF8StringEncoding] ?: @"";
        }
    }

    [self saveState:state product:productID];
}

- (nullable NSData *)decryptFeatureBlob:(NSString *)blob token:(NSString *)token {
    NSArray *parts = [token componentsSeparatedByString:@"."];
    if (parts.count != 3) return nil;
    NSData *sig = [DXShieldCrypto dataFromBase64URL:parts[2]];
    if (sig.length != 64) return nil;

    NSData *ikm = [DXShieldCrypto sha256:sig];
    NSData *salt = [[self deviceDigest] dataUsingEncoding:NSUTF8StringEncoding];
    NSData *info = [kFeatureSalt dataUsingEncoding:NSUTF8StringEncoding];
    NSData *key = [DXShieldCrypto hkdfSHA256:ikm salt:salt info:info length:32];
    return [DXShieldCrypto openFeatureBlob:blob key:key];
}

#pragma mark 续期

- (void)renewIfNeededForProduct:(NSString *)productID completion:(MuziShieldCompletion)completion {
    productID = productID ?: self.productID;
    MuziShieldStatus st = [self statusForProduct:productID];

    if (st == MuziShieldStatusRevoked) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(NO, [self errorWithCode:MuziShieldErrorRevoked message:@"授权已被吊销"]);
        });
        return;
    }
    if (st == MuziShieldStatusActive) {
        NSTimeInterval remain = [self remainingSecondsForProduct:productID];
        if (remain > kMuziRenewAhead) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(YES, nil); });
            return;
        }
    }
    if (st == MuziShieldStatusExpired) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(NO, [self errorWithCode:MuziShieldErrorExpired message:@"授权已过期，请重新激活"]);
        });
        return;
    }
    [self forceRenewForProduct:productID completion:completion];
}

- (void)forceRenewForProduct:(NSString *)productID completion:(MuziShieldCompletion)completion {
    productID = productID ?: self.productID;
    void (^done)(BOOL, NSError *) = ^(BOOL ok, NSError *e) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(ok, e); });
    };

    NSDictionary *state = [self loadState:productID];
    NSString *token = state[@"token"];
    if (token.length == 0) {
        done(NO, [self errorWithCode:MuziShieldErrorNotActivated message:@"尚未激活"]);
        return;
    }

    int64_t ts = (int64_t)[[NSDate date] timeIntervalSince1970];
    NSString *nonce = [[[NSUUID UUID] UUIDString] stringByReplacingOccurrencesOfString:@"-" withString:@""].lowercaseString;
    NSDictionary *body = @{
        @"token": token,
        @"udid": self.deviceUDID ?: @"",
        @"duuid": self.deviceUUID ?: @"",
        @"ts": @(ts),
        @"nonce": nonce,
    };

    // 请求签名：HMAC(sha256(token), "POST\n/api.php?renew\nts\nnonce\nsha256(body)")
    NSData *rawBody = DXDataFromJSON(body);
    NSString *bodyHash = [DXShieldCrypto hexFromData:[DXShieldCrypto sha256:rawBody]];
    NSString *msg = [NSString stringWithFormat:@"POST\n/api.php?renew\n%lld\n%@\n%@", (long long)ts, nonce, bodyHash];
    NSData *key = [DXShieldCrypto sha256:[token dataUsingEncoding:NSUTF8StringEncoding]];
    NSString *sig = [DXShieldCrypto hexFromData:[DXShieldCrypto hmacSHA256:[msg dataUsingEncoding:NSUTF8StringEncoding] key:key]];

    __weak typeof(self) weakSelf = self;
    [self postAction:@"renew" body:body headers:@{@"X-Shield-Sig": sig}
          completion:^(NSDictionary *resp, NSInteger status, NSError *err) {
        __strong typeof(weakSelf) self = weakSelf;
        if (err) {
            // 网络失败：不立即撤销，交给过期/宽限逻辑兜底
            done(NO, [self errorWithCode:MuziShieldErrorNetwork message:err.localizedDescription]);
            return;
        }
        if ([resp[@"ok"] boolValue]) {
            [self handleTokenResponse:resp product:productID];
            [DXTweakGuard noteAuthSuccess];
            done(YES, nil);
            return;
        }

        NSError *mapped = [self mapServerError:resp status:status];
        switch (mapped.code) {
            case MuziShieldErrorRevoked: {
                NSMutableDictionary *st2 = [state mutableCopy] ?: [NSMutableDictionary dictionary];
                st2[@"revoked"] = @YES;
                st2[@"revoked_reason"] = resp[@"message"] ?: @"";
                st2[@"token"] = @"";
                [self saveState:st2 product:productID];
                break;
            }
            case MuziShieldErrorTokenInvalid:
            case MuziShieldErrorNotActivated: {
                // 令牌作废/未激活：清空，要求重新激活
                [self resetForProduct:productID];
                break;
            }
            default:
                break;
        }
        done(NO, mapped);
    }];
}

#pragma mark 功能数据

- (nullable NSDictionary *)featureDataForProduct:(NSString *)productID error:(NSError **)error {
    productID = productID ?: self.productID;
    MuziShieldStatus st = [self statusForProduct:productID];
    if (st != MuziShieldStatusActive && st != MuziShieldStatusGrace) {
        if (error) *error = [self errorWithCode:MuziShieldErrorNotActivated message:@"无有效授权"];
        return nil;
    }
    NSDictionary *state = [self loadState:productID];
    NSString *plain = state[@"feature_plain"];
    if (plain.length == 0) {
        if (error) *error = [self errorWithCode:MuziShieldErrorNotActivated message:@"无功能数据"];
        return nil;
    }
    NSData *d = [plain dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *obj = DXJSONFromData(d);
    if (!obj && error) *error = [self errorWithCode:MuziShieldErrorServer message:@"功能数据格式错误"];
    return obj;
}

#pragma mark 自动续期

- (void)startAutoRenew {
    if (_timer) return;
    __weak typeof(self) weakSelf = self;

    // 启动即检查一次
    dispatch_async(_queue, ^{
        [weakSelf renewIfNeededForProduct:weakSelf.productID completion:nil];
    });

    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _queue);
    dispatch_source_set_timer(_timer,
                              dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kMuziCheckInterval * NSEC_PER_SEC)),
                              (uint64_t)(kMuziCheckInterval * NSEC_PER_SEC),
                              (uint64_t)(60 * NSEC_PER_SEC));
    dispatch_source_set_event_handler(_timer, ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self renewIfNeededForProduct:self.productID completion:nil];
        // 已彻底过期且无网络 → 本地失效（清除令牌，避免"过期的令牌被继续使用"）
        if ([self statusForProduct:self.productID] == MuziShieldStatusExpired) {
            [self resetForProduct:self.productID];
        }
    });
    dispatch_resume(_timer);
}

- (void)stopAutoRenew {
    if (_timer) {
        dispatch_source_cancel(_timer);
        _timer = nil;
    }
}

#pragma mark 重置

- (void)resetForProduct:(NSString *)productID {
    productID = productID ?: self.productID;
    DXKVRemove([self stateAccount:productID]);
    SecItemDelete((__bridge CFDictionaryRef)@{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kKeychainService,
        (__bridge id)kSecAttrAccount: [self stateAccount:productID],
    });
    if (gSharedPrefsDomain.length == 0) {
        [[NSFileManager defaultManager] removeItemAtPath:[self fallbackPath:productID] error:nil];
    }
}

@end
