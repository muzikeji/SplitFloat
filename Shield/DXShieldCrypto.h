//
//  DXShieldCrypto.h
//  MuziAuthShield
//
//  客户端密码学原语：Ed25519 验签、HKDF-SHA256、AES-256-CBC + HMAC 解密、
//  Base64URL / Hex 编解码。全部基于 CommonCrypto + 内置 ed25519 ref10 实现。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface DXShieldCrypto : NSObject

/// Base64URL 解码（无填充；容忍尾部 '='）
+ (nullable NSData *)dataFromBase64URL:(NSString *)b64u;

/// Base64URL 编码（无填充）
+ (NSString *)base64URLFromData:(NSData *)data;

/// 十六进制（小写）
+ (NSString *)hexFromData:(NSData *)data;

/// 用内置公钥验证 token 签名；msg 为令牌载荷字符串
+ (BOOL)verifyEd25519Signature:(NSData *)signature message:(NSData *)message publicKey:(NSData *)publicKey;

/// SHA-256
+ (NSData *)sha256:(NSData *)data;

/// HMAC-SHA256
+ (NSData *)hmacSHA256:(NSData *)data key:(NSData *)key;

/// HKDF-SHA256（extract + expand）
+ (NSData *)hkdfSHA256:(NSData *)ikm salt:(NSData *)salt info:(NSData *)info length:(NSUInteger)length;

/// AES-256-CBC 解密（无填充剥离，由调用方处理 PKCS7）
+ (nullable NSData *)aes256CBCDecrypt:(NSData *)cipher key:(NSData *)key iv:(NSData *)iv;

/// 解析 feature_blob: base64(iv16 | ciphertext | mac32)，验证 EtM 后解密，返回 UTF-8 JSON 数据
+ (nullable NSData *)openFeatureBlob:(NSString *)blobB64 key:(NSData *)key;

/// 常量时间比较
+ (BOOL)constantTimeEqual:(NSData *)a b:(NSData *)b;

@end

NS_ASSUME_NONNULL_END
