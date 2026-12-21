//
//  SFAppListProvider.h
//  枚举可被小窗托管的 App（只保留用户安装的 App，过滤系统 / 隐藏 / 当前进程）。
//

#import <Foundation/Foundation.h>
#import "SFAppInfo.h"

@interface SFAppListProvider : NSObject

+ (NSArray<SFAppInfo *> *)allUserApps;      // 已排序，最近用过的排最前
+ (NSArray<NSString *> *)recentBundleIdentifiers;
+ (void)rememberBundleIdentifier:(NSString *)bundleIdentifier;

@end
