#import "SFPreferences.h"
#import "SFConfig.h"
#import <notify.h>

NSString *const SFPreferencesDomain = @"com.muzikeji.splitfloat";
NSString *const SFPreferencesChangedNotification = @"com.muzikeji.splitfloat.prefschanged";

@implementation SFPreferences

+ (id)valueForKey:(NSString *)key {
    if (key.length == 0) return nil;
    CFPreferencesAppSynchronize((__bridge CFStringRef)SFPreferencesDomain);
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                        (__bridge CFStringRef)SFPreferencesDomain);
    return (__bridge_transfer id)value;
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

+ (void)setValue:(id)value forKey:(NSString *)key {
    if (key.length == 0) return;
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
                             (__bridge CFPropertyListRef)value,
                             (__bridge CFStringRef)SFPreferencesDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)SFPreferencesDomain);
}

+ (void)setBool:(BOOL)value forKey:(NSString *)key {
    [self setValue:@(value) forKey:key];
    notify_post(SFPreferencesChangedNotification.UTF8String);
}

+ (void)setFloat:(CGFloat)value forKey:(NSString *)key {
    [self setValue:@((double)value) forKey:key];
    notify_post(SFPreferencesChangedNotification.UTF8String);
}

+ (void)setInteger:(NSInteger)value forKey:(NSString *)key {
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
                             (__bridge CFNumberRef)@(value),
                             (__bridge CFStringRef)SFPreferencesDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)SFPreferencesDomain);
    notify_post(SFPreferencesChangedNotification.UTF8String);
}

+ (void)removeValueForKey:(NSString *)key {
    if (key.length == 0) return;
    CFPreferencesSetAppValue((__bridge CFStringRef)key, NULL,
                             (__bridge CFStringRef)SFPreferencesDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)SFPreferencesDomain);
    notify_post(SFPreferencesChangedNotification.UTF8String);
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
