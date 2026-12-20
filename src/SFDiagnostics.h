//
//  SFDiagnostics.h
//  插件自检：把定位场景、取图层、保活这些关键步骤的结果留在内存里，
//  用户可以在手机上直接看（并截图给开发者），不用连电脑抓 syslog。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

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
