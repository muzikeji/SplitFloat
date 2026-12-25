//
//  SFDiagnostics.h
//  插件自检：把定位场景、取图层、保活这些关键步骤的结果留在内存里，
//  用户可以在手机上直接看（并截图给开发者），不用连电脑抓 syslog。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif
/// 落盘日志：SpringBoard 里 UI 全挂时也能取到证据
void SFFileLog(NSString *format, ...);
/// 每次 SpringBoard 启动写一次心跳文件（含时间戳），用于确认 tweak 到底有没有加载
void SFWriteHeartbeat(void);
/// 装一个自检应答：设置面板发 Darwin 通知过来时，回写一份运行状态到日志
void SFInstallSelfCheckResponder(void);
#ifdef __cplusplus
}
#endif

@interface SFDiagnostics : NSObject

+ (instancetype)shared;

- (void)addLine:(NSString *)line;
- (NSArray<NSString *> *)lines;
- (void)clear;

// 针对某个 App 做一次完整探测，返回可直接展示的多行文本
- (NSString *)probeBundleIdentifier:(NSString *)bundleIdentifier;
- (NSString *)probeLastBundleIdentifier;
- (void)rememberProbeBundleIdentifier:(NSString *)bundleIdentifier;

@end
