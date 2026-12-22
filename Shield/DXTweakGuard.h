//
//  DXTweakGuard.h
//  MuziAuthShield
//
//  辅助层防护：提升逆向/动态调试成本。
//
//  ⚠️ 明确边界：调试器检测与混淆只能提高攻击者成本，**不能作为安全边界**。
//  真正的安全边界是：
//    - 私钥只在服务端（Ed25519 无法伪造）
//    - 功能数据无有效令牌不可解
//  本层仅用于抬高价破解门槛、延迟破解时间窗。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface DXTweakGuard : NSObject

/// 阻止调试器附加（调试环境下调用之后立即退出亦可）
+ (void)denyDebuggerAttach;

/// 当前是否被调试（P_TRACED）
+ (BOOL)isDebuggerAttached;

/// 是否检测到常见注入框架（Frida / Cycript）
+ (BOOL)isInjectionDetected;

/// 综合判定：环境可疑（被调试、被注入、关键反调试符号被 hook）
+ (BOOL)isEnvironmentSuspicious;

/// 授权成功后调用：记录时间点，供自检与异常行为检测使用
+ (void)noteAuthSuccess;

/// 关键校验通过计数（分散校验点让"单点 patch"不足以绕过）
+ (NSUInteger)integrityCheckpoints;

@end

NS_ASSUME_NONNULL_END
