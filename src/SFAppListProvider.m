#import "SFAppListProvider.h"
#import "SFPrivateAPI.h"
#import "SFConfig.h"

// 这些 App 不适合放进小窗（会接管系统 UI 或本身是弹窗宿主）
static NSArray *SFBlacklistedBundleIdentifiers(void) {
    static NSArray *list;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        list = @[
            @"com.apple.springboard",
            @"com.apple.Preferences",
            @"com.apple.InCallService",
            @"com.apple.CarPlay",
        ];
    });
    return list;
}

static NSString *SFRecentAppsDefaultsKey = @"SFRecentBundleIdentifiers";

@implementation SFAppListProvider

+ (NSArray<NSString *> *)recentBundleIdentifiers {
    NSArray *arr = [[NSUserDefaults standardUserDefaults] arrayForKey:SFRecentAppsDefaultsKey];
    return [arr isKindOfClass:[NSArray class]] ? arr : @[];
}

+ (void)rememberBundleIdentifier:(NSString *)bundleIdentifier {
    if (bundleIdentifier.length == 0) return;
    NSMutableArray *arr = [[self recentBundleIdentifiers] mutableCopy];
    [arr removeObject:bundleIdentifier];
    [arr insertObject:bundleIdentifier atIndex:0];
    while (arr.count > 6) [arr removeLastObject];
    [[NSUserDefaults standardUserDefaults] setObject:arr forKey:SFRecentAppsDefaultsKey];
}

+ (NSArray<SFAppInfo *> *)allUserApps {
    NSMutableArray<SFAppInfo *> *result = [NSMutableArray array];

    Class workspaceCls = NSClassFromString(@"LSApplicationWorkspace");
    if (!workspaceCls) {
        SFLog(@"LSApplicationWorkspace 不可用");
        return result;
    }

    NSArray *proxies = nil;
    @try {
        id workspace = [workspaceCls defaultWorkspace];
        if ([workspace respondsToSelector:@selector(allInstalledApplications)]) {
            proxies = [workspace allInstalledApplications];
        } else if ([workspace respondsToSelector:@selector(allApplications)]) {
            proxies = [workspace allApplications];
        }
    } @catch (NSException *e) {
        SFLog(@"枚举 App 失败: %@", e.reason);
    }

    NSArray *blacklist = SFBlacklistedBundleIdentifiers();
    NSString *selfBundle = [[NSBundle mainBundle] bundleIdentifier];

    for (id proxy in proxies) {
        @autoreleasepool {
            NSString *bid = [proxy respondsToSelector:@selector(bundleIdentifier)]
                ? [proxy bundleIdentifier] : nil;
            if (bid.length == 0) continue;
            if ([blacklist containsObject:bid]) continue;
            if (selfBundle && [bid isEqualToString:selfBundle]) continue;

            // 只要用户安装的 App
            if ([proxy respondsToSelector:@selector(applicationType)]) {
                NSString *type = [proxy applicationType];
                if (type.length && ![type isEqualToString:@"User"]) continue;
            }
            // 过滤掉「隐藏」的 App
            if ([proxy respondsToSelector:@selector(appTags)]) {
                NSArray *tags = [proxy appTags];
                if ([tags isKindOfClass:[NSArray class]] && [tags containsObject:@"hidden"]) continue;
            }

            SFAppInfo *info = [SFAppInfo infoWithProxy:proxy];
            if (info) [result addObject:info];
        }
    }

    // 排序：最近使用 > 拼音/字母序
    NSArray *recents = [self recentBundleIdentifiers];
    [result sortUsingComparator:^NSComparisonResult(SFAppInfo *a, SFAppInfo *b) {
        NSUInteger ia = [recents indexOfObject:a.bundleIdentifier];
        NSUInteger ib = [recents indexOfObject:b.bundleIdentifier];
        if (ia == NSNotFound) ia = NSUIntegerMax;
        if (ib == NSNotFound) ib = NSUIntegerMax;
        if (ia != ib) return ia < ib ? NSOrderedAscending : NSOrderedDescending;
        return [a.displayName localizedStandardCompare:b.displayName];
    }];

    return result;
}

@end
