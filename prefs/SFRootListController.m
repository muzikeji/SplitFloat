#import "SFRootListController.h"
#import <Preferences/PSSpecifier.h>
#import <Preferences/PSTableCell.h>
#import <notify.h>

static NSString *const kSFPreferencesDomain = @"com.muzikeji.splitfloat";
static NSString *const kSFPreferencesChanged = @"com.muzikeji.splitfloat.prefschanged";

@implementation SFRootListController

- (instancetype)init {
    self = [super init];
    if (self) {
        self.title = @"SplitFloat";
    }
    return self;
}

#pragma mark - 读写偏好（固定写到一个域里，SpringBoard 侧同步读）

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key = specifier.properties[@"key"];
    if (key.length == 0) return nil;

    CFPreferencesAppSynchronize((__bridge CFStringRef)kSFPreferencesDomain);
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                        (__bridge CFStringRef)kSFPreferencesDomain);
    if (value) return (__bridge_transfer id)value;

    return specifier.properties[@"default"];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = specifier.properties[@"key"];
    if (key.length == 0) return;

    CFPreferencesSetAppValue((__bridge CFStringRef)key,
                             (__bridge CFTypeRef)value,
                             (__bridge CFStringRef)kSFPreferencesDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kSFPreferencesDomain);

    notify_post(kSFPreferencesChanged.UTF8String);
}

#pragma mark - 重载 / 恢复默认

- (void)reloadSpecifiers {
    [super reloadSpecifiers];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    // 让 SpringBoard 侧立刻重新读一遍
    notify_post(kSFPreferencesChanged.UTF8String);
}

@end
