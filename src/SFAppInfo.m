#import "SFAppInfo.h"
#import "SFPrivateAPI.h"
#import "SFConfig.h"

@implementation SFAppInfo

+ (instancetype)infoWithProxy:(id)proxy {
    if (!proxy) return nil;

    SFAppInfo *info = [[SFAppInfo alloc] init];
    info.bundleIdentifier = [proxy respondsToSelector:@selector(bundleIdentifier)]
        ? [proxy bundleIdentifier] : nil;
    info.displayName = [proxy respondsToSelector:@selector(localizedName)]
        ? [proxy localizedName] : info.bundleIdentifier;
    if (info.displayName.length == 0) info.displayName = info.bundleIdentifier;
    if (info.bundleIdentifier.length == 0) return nil;
    return info;
}

+ (UIImage *)iconForBundleIdentifier:(NSString *)bundleIdentifier {
    if (bundleIdentifier.length == 0) return nil;

    Class proxyCls = NSClassFromString(@"LSApplicationProxy");
    @try {
        if (!proxyCls) return nil;
        id proxy = [proxyCls applicationProxyForIdentifier:bundleIdentifier];
        if (![proxy respondsToSelector:@selector(iconDataForVariant:)]) return nil;

        NSData *data = [proxy iconDataForVariant:@"@2x"];
        if (data.length == 0) data = [proxy iconDataForVariant:@"@3x"];
        if (data.length == 0) return nil;

        return [[UIImage alloc] initWithData:data scale:[UIScreen mainScreen].scale];
    } @catch (NSException *e) {
        SFLog(@"取图标失败 %@: %@", bundleIdentifier, e.reason);
        return nil;
    }
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<SFAppInfo %@ (%@)>", self.displayName, self.bundleIdentifier];
}

@end
