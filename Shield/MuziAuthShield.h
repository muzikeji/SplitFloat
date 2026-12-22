//
//  MuziAuthShield.h
//  MuziAuthShield — 高强度在线授权 SDK
//
//  核心设计：
//   1. 客户端只内置 Ed25519 **公钥**，无法伪造授权令牌（与旧 HMAC 方案的根本区别）。
//   2. 令牌有效期 7 天，到期前自动向服务端重新鉴权并续期；续期失败即本地撤销。
//   3. 功能数据（feature_blob）由令牌签名派生密钥加密，无有效令牌不可解。
//   4. 所有时间判断基于"服务端时间偏移 + 单调时钟交叉校验"，改本地时间无效。
//   5. 令牌 epoch 严格单调，旧令牌/备份回滚一律拒绝。
//
//  集成（tweak 侧最短路径）：
//     [MuziAuthShield configureWithServerURL:@"https://auth.example.com" productID:@"com.muzi.reachplayer"];
//     [[MuziAuthShield shared] startAutoRenew];
//     if ([[MuziAuthShield shared] isAuthorizedForProduct:@"com.muzi.reachplayer"]) { ... }
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString * const MuziShieldErrorDomain;

typedef NS_ENUM(NSInteger, MuziShieldErrorCode) {
    MuziShieldErrorNetwork       = 1,
    MuziShieldErrorRevoked       = 2,
    MuziShieldErrorDeviceMismatch= 3,
    MuziShieldErrorInvalidCode   = 4,
    MuziShieldErrorTokenInvalid  = 5,
    MuziShieldErrorExpired       = 6,
    MuziShieldErrorServer        = 7,
    MuziShieldErrorClockAnomaly  = 8,
    MuziShieldErrorNotActivated  = 9,
};

typedef NS_ENUM(NSInteger, MuziShieldStatus) {
    MuziShieldStatusUnlicensed   = 0,  // 从未激活
    MuziShieldStatusActive       = 1,  // 有效（token 未过期）
    MuziShieldStatusGrace        = 2,  // 已过有效期但在宽限期内（可继续尝试续期）
    MuziShieldStatusExpired      = 3,  // 超出宽限期，本地已失效
    MuziShieldStatusRevoked      = 4,  // 被服务端吊销
    MuziShieldStatusClockAnomaly = 5,  // 检测到时间异常，需在线重新鉴权
};

typedef void (^MuziShieldCompletion)(BOOL success, NSError * _Nullable error);

@interface MuziAuthShield : NSObject

+ (instancetype)shared;

/// 配置服务端地址与产品 ID。应在启动时尽早调用（越早越好，避免首次校验延迟）。
+ (void)configureWithServerURL:(NSString *)serverURL productID:(NSString *)productID;

/// 共享存储模式（多进程 tweak 专用）。
/// 默认状态存宿主进程 Keychain / 沙盒 Caches，注入到不同进程的同一插件互不可见；
/// 调用本方法后，授权状态与设备 UUID 统一写入指定 plist 并经 CFPreferences 同步，
/// 保证 SpringBoard / 设置 / 电话等进程读到同一份授权。
/// 必须在任何状态查询或激活前调用。
+ (void)configureSharedStorageWithDomain:(NSString *)prefsDomain
                               plistPath:(NSString *)plistPath
                                 udidKey:(NSString *)udidKey;

/// 是否已启用共享存储模式
+ (BOOL)sharedStorageEnabled;

/// 当前配置的产品 ID
@property (nonatomic, copy, readonly) NSString *productID;
@property (nonatomic, copy, readonly) NSString *serverURL;

// ---------------------------------------------------------------- 状态查询

/// 本地快速判定（验签 + 时间 + 吊销缓存），不发网络请求，可高频调用。
- (MuziShieldStatus)statusForProduct:(NSString *)productID;

/// 是否已授权（Active 或 Grace 视为可用；默认 Grace 可用，如需严格可传 allowGrace:NO）
- (BOOL)isAuthorizedForProduct:(NSString *)productID;
- (BOOL)isAuthorizedForProduct:(NSString *)productID allowGrace:(BOOL)allowGrace;

/// 剩余有效秒数（负数表示已过期）
- (NSTimeInterval)remainingSecondsForProduct:(NSString *)productID;

// ---------------------------------------------------------------- 激活/续期

/// 用激活码激活。成功后立即获得 7 天令牌。
- (void)activateWithCode:(NSString *)code
                 product:(NSString *)productID
              completion:(MuziShieldCompletion)completion;

/// 按需续期：剩余时间 < 24h 时才发请求，否则直接回调成功。
- (void)renewIfNeededForProduct:(NSString *)productID completion:(MuziShieldCompletion)completion;

/// 强制立即续期（用于"手动刷新授权"按钮）。
- (void)forceRenewForProduct:(NSString *)productID completion:(MuziShieldCompletion)completion;

// ---------------------------------------------------------------- 功能数据

/// 解密后的功能数据（NSDictionary），无有效授权返回 nil。
/// 服务端在激活/续期响应中下发 feature_blob，密钥由令牌签名派生。
- (nullable NSDictionary *)featureDataForProduct:(NSString *)productID error:(NSError **)error;

// ---------------------------------------------------------------- 生命周期

/// 启动自动续期：立即检查一次 + 每 6 小时检查一次。进程重启后需重新调用。
- (void)startAutoRenew;
- (void)stopAutoRenew;

// ---------------------------------------------------------------- 设备标识

/// 设备 UDID（越狱环境取 MobileGestalt，否则退回 IDFV）
- (NSString *)deviceUDID;

/// 本机持久 UUID（首次生成存入 Keychain，抹机才会丢失）
- (NSString *)deviceUUID;

/// 清除本地授权状态（用于"注销设备"或调试）
- (void)resetForProduct:(NSString *)productID;

@end

NS_ASSUME_NONNULL_END
