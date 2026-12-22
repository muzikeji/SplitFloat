#import "SFPreferences.h"
#import "SFConfig.h"
#import <notify.h>
#import "SFSettingsFile.h"
#import <dirent.h>

NSArray<NSString *> *SFAllSettingsPaths(void) {
    NSMutableArray *paths = [NSMutableArray array];
    [paths addObject:SF_SETTINGS_RELATIVE];

    NSArray *roots = @[@"/var/containers/Bundle/Application", @"/var/jb"];
    for (NSString *root in roots) {
        DIR *dir = opendir(root.UTF8String);
        if (!dir) continue;
        struct dirent *entry;
        while ((entry = readdir(dir)) != NULL) {
            NSString *name = [NSString stringWithUTF8String:entry->d_name];
            if (![name hasPrefix:@".jbroot"]) continue;
            NSString *candidate = [[root stringByAppendingPathComponent:name]
                                   stringByAppendingString:SF_SETTINGS_RELATIVE];
            if (![paths containsObject:candidate]) [paths addObject:candidate];
        }
        closedir(dir);
    }
    return paths;
}

NSString *SFResolvedSettingsPath(void) {
    static NSString *cached = nil;
    static NSTimeInterval cachedAt = 0;
    NSTimeInterval now = CACurrentMediaTime();
    if (cached && (now - cachedAt) < 3.0) return cached;

    NSString *best = nil;
    NSTimeInterval bestStamp = -1;
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *path in SFAllSettingsPaths()) {
        NSDictionary *attrs = [fm attributesOfItemAtPath:path error:NULL];
        if (!attrs) continue;
        NSTimeInterval stamp = [[attrs fileModificationDate] timeIntervalSince1970];
        if (stamp > bestStamp) {
            bestStamp = stamp;
            best = path;
        }
    }
    cached = best ?: SF_SETTINGS_RELATIVE;
    cachedAt = now;
    return cached;
}

void SFWriteSettingsToAllPaths(NSDictionary *settings) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray *targets = [SFAllSettingsPaths() mutableCopy];
    for (NSString *path in targets) {
        NSString *dir = [path stringByDeletingLastPathComponent];
        if (![fm fileExistsAtPath:dir]) {
            if (![dir containsString:@".jbroot"]) continue;   // 普通路径的目录一定存在
        }
        [settings writeToFile:path atomically:YES];
    }
}

NSString *const SFPreferencesDomain = @"com.muzikeji.splitfloat";
NSString *const SFPreferencesChangedNotification = @"com.muzikeji.splitfloat.prefschanged";

@interface SFPreferences (Storage)
+ (NSMutableDictionary *)settingsDictionary;
+ (void)flushSettings:(NSDictionary *)settings;
@end

@implementation SFPreferences

+ (NSMutableDictionary *)settingsDictionary {
    static NSMutableDictionary *cache = nil;
    static NSTimeInterval cacheStamp = 0;
    NSString *path = SFResolvedSettingsPath();
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
    NSTimeInterval stamp = attrs ? [[attrs fileModificationDate] timeIntervalSince1970] : 0;
    if (cache && stamp == cacheStamp) return cache;

    NSDictionary *disk = [NSDictionary dictionaryWithContentsOfFile:path];
    cache = disk ? [disk mutableCopy] : [NSMutableDictionary dictionary];
    cacheStamp = stamp;
    return cache;
}

+ (void)flushSettings:(NSDictionary *)settings {
    NSString *path = SFResolvedSettingsPath();
    [[NSFileManager defaultManager] createDirectoryAtPath:[path stringByDeletingLastPathComponent]
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:NULL];
    [settings writeToFile:path atomically:YES];
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
    (void)attrs;
}

+ (id)valueForKey:(NSString *)key {
    if (key.length == 0) return nil;
    id value = [self settingsDictionary][key];
    if (value) return value;

    // 兼容旧版本写在 CFPreferences 里的值
    CFPreferencesAppSynchronize((__bridge CFStringRef)SFPreferencesDomain);
    CFPropertyListRef legacy = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                         (__bridge CFStringRef)SFPreferencesDomain);
    return (__bridge_transfer id)legacy;
}

+ (CGFloat)floatForKey:(NSString *)key fallback:(CGFloat)fallback {
    id value = [self valueForKey:key];
    if (![value respondsToSelector:@selector(doubleValue)]) return fallback;
    return (CGFloat)[value doubleValue];
}

+ (BOOL)boolForKey:(NSString *)key fallback:(BOOL)fallback {
    id value = [self valueForKey:key];
    if (![value respondsToSelector:@selector(boolValue)]) return fallback;
    return [value boolValue];
}

+ (NSInteger)integerForKey:(NSString *)key fallback:(NSInteger)fallback {
    id value = [self valueForKey:key];
    if (![value respondsToSelector:@selector(integerValue)]) return fallback;
    return [value integerValue];
}

+ (NSString *)stringForKey:(NSString *)key fallback:(NSString *)fallback {
    id value = [self valueForKey:key];
    if ([value isKindOfClass:[NSString class]] && [value length] > 0) return value;
    return fallback;
}

+ (void)setString:(NSString *)value forKey:(NSString *)key {
    [self setValue:value forKey:key];
}

+ (NSDictionary *)dictionaryForKey:(NSString *)key {
    id value = [self valueForKey:key];
    return [value isKindOfClass:[NSDictionary class]] ? value : nil;
}

+ (void)setDictionary:(NSDictionary *)value forKey:(NSString *)key {
    [self setValue:value forKey:key];
}

+ (NSArray *)arrayForKey:(NSString *)key {
    id value = [self valueForKey:key];
    return [value isKindOfClass:[NSArray class]] ? value : nil;
}

+ (void)setArray:(NSArray *)value forKey:(NSString *)key {
    [self setValue:value forKey:key];
}

+ (void)setValue:(id)value forKey:(NSString *)key {
    if (key.length == 0) return;
    NSMutableDictionary *settings = [self settingsDictionary];
    if (value) {
        settings[key] = value;
    } else {
        [settings removeObjectForKey:key];
    }
    [self flushSettings:settings];
}

+ (void)setBool:(BOOL)value forKey:(NSString *)key {
    [self setValue:@(value) forKey:key];
    notify_post(SF_SETTINGS_NOTIFY);
}

+ (void)setFloat:(CGFloat)value forKey:(NSString *)key {
    [self setValue:@((double)value) forKey:key];
    notify_post(SF_SETTINGS_NOTIFY);
}

+ (void)setInteger:(NSInteger)value forKey:(NSString *)key {
    [self setValue:@(value) forKey:key];
    notify_post(SF_SETTINGS_NOTIFY);
}

+ (void)removeValueForKey:(NSString *)key {
    if (key.length == 0) return;
    [self setValue:nil forKey:key];
    notify_post(SF_SETTINGS_NOTIFY);
}

+ (void)startObservingChanges:(void (^)(void))handler {
    static int token = 0;
    if (token) return;

    notify_register_dispatch(SFPreferencesChangedNotification.UTF8String,
                             &token,
                             dispatch_get_main_queue(), ^(int t) {
        SFLog(@"设置已更新，重新读取");
        if (handler) handler();
    });

    // 设置 App 里改的键不会发我们的通知，这里轮询一次快照做兜底
    __block NSString *lastSnapshot = nil;
    dispatch_source_t timer =
        dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC),
                              2 * NSEC_PER_SEC, NSEC_PER_SEC / 2);
    dispatch_source_set_event_handler(timer, ^{
        CFPreferencesAppSynchronize((__bridge CFStringRef)SFPreferencesDomain);
        NSMutableString *snapshot = [NSMutableString string];
        for (NSString *key in @[@"SFEnableEdgeHandle", @"SFEdgeHandleAlpha", @"SFEnableSummonGesture",
                                @"SFSummonTouchCount", @"SFWindowWidthRatio", @"SFWindowHeightRatio",
                                @"SFEnableExternalLayerWindow", @"SFHighWindowLevel", @"SFKillAppOnClose"]) {
            id value = [self valueForKey:key];
            [snapshot appendFormat:@"%@=%@;", key, value ?: @"nil"];
        }
        if (lastSnapshot && ![lastSnapshot isEqualToString:snapshot]) {
            SFLog(@"检测到外部设置变更");
            if (handler) handler();
        }
        lastSnapshot = [snapshot copy];
    });
    dispatch_resume(timer);
}

@end
