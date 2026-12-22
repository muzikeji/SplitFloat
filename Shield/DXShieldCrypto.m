//
//  DXShieldCrypto.m
//  MuziAuthShield
//

#import "DXShieldCrypto.h"
#import <CommonCrypto/CommonCrypto.h>
#import <CommonCrypto/CommonHMAC.h>
#import "ed25519.h"

@implementation DXShieldCrypto

+ (nullable NSData *)dataFromBase64URL:(NSString *)b64u {
    if (b64u.length == 0) return nil;
    NSMutableString *s = [b64u mutableCopy];
    [s replaceOccurrencesOfString:@"-" withString:@"+" options:0 range:NSMakeRange(0, s.length)];
    [s replaceOccurrencesOfString:@"_" withString:@"/" options:0 range:NSMakeRange(0, s.length)];
    NSUInteger pad = s.length % 4;
    if (pad == 2) [s appendString:@"=="];
    else if (pad == 3) [s appendString:@"="];
    else if (pad == 1) return nil;
    return [[NSData alloc] initWithBase64EncodedString:s options:0];
}

+ (NSString *)base64URLFromData:(NSData *)data {
    NSString *b64 = [data base64EncodedStringWithOptions:0];
    NSMutableString *s = [b64 mutableCopy];
    [s replaceOccurrencesOfString:@"+" withString:@"-" options:0 range:NSMakeRange(0, s.length)];
    [s replaceOccurrencesOfString:@"/" withString:@"_" options:0 range:NSMakeRange(0, s.length)];
    while ([s hasSuffix:@"="]) [s deleteCharactersInRange:NSMakeRange(s.length - 1, 1)];
    return s;
}

+ (NSString *)hexFromData:(NSData *)data {
    const unsigned char *b = data.bytes;
    NSMutableString *out = [NSMutableString stringWithCapacity:data.length * 2];
    for (NSUInteger i = 0; i < data.length; i++) [out appendFormat:@"%02x", b[i]];
    return out;
}

+ (BOOL)verifyEd25519Signature:(NSData *)signature message:(NSData *)message publicKey:(NSData *)publicKey {
    if (signature.length != 64 || publicKey.length != 32) return NO;
    int rc = ed25519_verify((const unsigned char *)signature.bytes,
                            (const unsigned char *)message.bytes,
                            message.length,
                            (const unsigned char *)publicKey.bytes);
    return rc == 1;
}

+ (NSData *)sha256:(NSData *)data {
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    return [NSData dataWithBytes:digest length:CC_SHA256_DIGEST_LENGTH];
}

+ (NSData *)hmacSHA256:(NSData *)data key:(NSData *)key {
    unsigned char out[CC_SHA256_DIGEST_LENGTH];
    CCHmac(kCCHmacAlgSHA256, key.bytes, key.length, data.bytes, data.length, out);
    return [NSData dataWithBytes:out length:CC_SHA256_DIGEST_LENGTH];
}

+ (NSData *)hkdfSHA256:(NSData *)ikm salt:(NSData *)salt info:(NSData *)info length:(NSUInteger)length {
    // RFC 5869: PRK = HMAC(salt, ikm); OKM = T(1)|T(2)...
    NSData *prk = [self hmacSHA256:ikm key:(salt.length ? salt : [NSMutableData dataWithLength:32])];
    NSMutableData *okm = [NSMutableData dataWithLength:length];
    NSMutableData *t = [NSMutableData data];
    NSUInteger done = 0;
    unsigned char counter = 1;
    while (done < length) {
        NSMutableData *input = [NSMutableData dataWithData:t];
        [input appendData:info];
        unsigned char c = counter;
        [input appendBytes:&c length:1];
        t = [[self hmacSHA256:input key:prk] mutableCopy];
        NSUInteger n = MIN(t.length, length - done);
        [okm replaceBytesInRange:NSMakeRange(done, n) withBytes:t.bytes];
        done += n;
        counter++;
    }
    return okm;
}

+ (nullable NSData *)aes256CBCDecrypt:(NSData *)cipher key:(NSData *)key iv:(NSData *)iv {
    if (key.length != kCCKeySizeAES256 || iv.length != kCCBlockSizeAES128) return nil;
    size_t outLen = 0;
    NSMutableData *plain = [NSMutableData dataWithLength:cipher.length + kCCBlockSizeAES128];
    CCCryptorStatus st = CCCrypt(kCCDecrypt,
                                 kCCAlgorithmAES,
                                 0,                 // 不自动去 padding，返回原始 PKCS7 数据
                                 key.bytes, key.length,
                                 iv.bytes,
                                 cipher.bytes, cipher.length,
                                 plain.mutableBytes, plain.length,
                                 &outLen);
    if (st != kCCSuccess) return nil;
    plain.length = outLen;

    // 手动去除 PKCS7 padding（严格校验，防 padding oracle）
    if (plain.length == 0) return nil;
    const unsigned char *p = plain.bytes;
    unsigned char pad = p[plain.length - 1];
    if (pad == 0 || pad > 16 || pad > plain.length) return nil;
    for (NSUInteger i = 0; i < pad; i++) {
        if (p[plain.length - 1 - i] != pad) return nil;
    }
    plain.length = plain.length - pad;
    return plain;
}

+ (nullable NSData *)openFeatureBlob:(NSString *)blobB64 key:(NSData *)key {
    NSData *raw = [[NSData alloc] initWithBase64EncodedString:blobB64 options:0];
    if (raw.length < 16 + 16 + 32) return nil;
    NSData *iv  = [raw subdataWithRange:NSMakeRange(0, 16)];
    NSData *mac = [raw subdataWithRange:NSMakeRange(raw.length - 32, 32)];
    NSData *ct  = [raw subdataWithRange:NSMakeRange(16, raw.length - 16 - 32)];

    NSMutableData *macInput = [NSMutableData dataWithData:iv];
    [macInput appendData:ct];
    NSData *expect = [self hmacSHA256:macInput key:key];
    if (![self constantTimeEqual:expect b:mac]) return nil;

    return [self aes256CBCDecrypt:ct key:key iv:iv];
}

+ (BOOL)constantTimeEqual:(NSData *)a b:(NSData *)b {
    if (a.length != b.length) return NO;
    const unsigned char *pa = a.bytes, *pb = b.bytes;
    unsigned char diff = 0;
    for (NSUInteger i = 0; i < a.length; i++) diff |= (unsigned char)(pa[i] ^ pb[i]);
    return diff == 0;
}

@end
