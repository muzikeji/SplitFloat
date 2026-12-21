#import "SFAppInfo.h"
#import "SFPrivateAPI.h"
#import "SFConfig.h"
#include <math.h>

// ============================================================
// 图标获取
// iOS 15/16 起 LSApplicationProxy 的 -iconDataForVariant: 大多数情况下返回 nil
// （图标已经搬进 Assets.car / IconServices），于是列表和缩小图标全是空白方块。
// 这里按「成功率从高到低」串了四条路，最后一定会给一张自绘的圆角字母图标，
// 保证任何 App 都不会再出现空白。
// ============================================================

static NSCache<NSString *, UIImage *> *SFIconCache(void) {
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 120;
    });
    return cache;
}

static NSString *SFLocalizedNameForBundleIdentifier(NSString *bundleIdentifier) {
    Class proxyCls = NSClassFromString(@"LSApplicationProxy");
    @try {
        if (proxyCls) {
            id proxy = [proxyCls applicationProxyForIdentifier:bundleIdentifier];
            if ([proxy respondsToSelector:@selector(localizedName)]) {
                NSString *name = [proxy localizedName];
                if (name.length) return name;
            }
        }
    } @catch (NSException *e) {
    }
    return nil;
}

// 自绘占位图标：按 bundle id 取一个稳定的色相，画圆角渐变 + 首字
static UIImage *SFPlaceholderIcon(NSString *bundleIdentifier, NSString *name) {
    NSString *key = bundleIdentifier.length ? bundleIdentifier : @"app";
    NSUInteger hash = [key hash];
    CGFloat hue = (CGFloat)(hash % 360) / 360.0;

    UIColor *top = [UIColor colorWithHue:hue saturation:0.52 brightness:0.86 alpha:1.0];
    UIColor *bottom = [UIColor colorWithHue:fmod(hue + 0.06, 1.0) saturation:0.62 brightness:0.62 alpha:1.0];

    CGSize size = CGSizeMake(60.0, 60.0);
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGRect rect = CGRectMake(0, 0, size.width, size.height);
        UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:size.width * 0.225];
        [path addClip];

        CGContextRef ctx = context.CGContext;
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        NSArray *colors = @[(id)top.CGColor, (id)bottom.CGColor];
        CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, NULL);
        CGContextDrawLinearGradient(ctx, gradient, CGPointMake(0, 0), CGPointMake(size.width * 0.35, size.height), 0);
        CGGradientRelease(gradient);
        CGColorSpaceRelease(space);

        NSString *letter = @"?";
        NSString *source = name.length ? name : key;
        if (source.length) {
            letter = [[source substringToIndex:1] uppercaseString];
        }
        NSDictionary *attrs = @{
            NSFontAttributeName: [UIFont systemFontOfSize:size.width * 0.46 weight:UIFontWeightSemibold],
            NSForegroundColorAttributeName: [UIColor colorWithWhite:1.0 alpha:0.95],
        };
        CGSize textSize = [letter sizeWithAttributes:attrs];
        [letter drawAtPoint:CGPointMake((size.width - textSize.width) / 2.0,
                                        (size.height - textSize.height) / 2.0)
             withAttributes:attrs];
    }];
}

// ① 老接口：LSApplicationProxy -iconDataForVariant:
static UIImage *SFIconFromIconData(id proxy) {
    if (!proxy) return nil;
    NSArray<NSString *> *variants = @[@"@3x", @"@2x", @"@1x", @"@2x~iphone", @"@3x~iphone"];
    for (NSString *variant in variants) {
        @try {
            if (![proxy respondsToSelector:@selector(iconDataForVariant:)]) return nil;
            NSData *data = ((id (*)(id, SEL, id))objc_msgSend)(proxy, @selector(iconDataForVariant:), variant);
            if ([data isKindOfClass:[NSData class]] && data.length > 0) {
                UIImage *image = [[UIImage alloc] initWithData:data];
                if (image) return image;
            }
        } @catch (NSException *e) {
            break;
        }
    }
    return nil;
}

// ② IconServices（iOS 13+ 真正在用的图标服务），成功率高但接口随系统版本有差异
static UIImage *SFIconFromIconServices(NSString *bundleIdentifier) {
    Class iconCls = NSClassFromString(@"ISIcon");
    Class descriptorCls = NSClassFromString(@"ISImageDescriptor");
    if (!iconCls || !descriptorCls) return nil;

    id icon = nil;
    @try {
        // kISIconTypeApplication = 0
        SEL factory = NSSelectorFromString(@"iconWithType:bundleIdentifier:");
        if ([iconCls respondsToSelector:factory]) {
            icon = ((id (*)(id, SEL, NSUInteger, id))objc_msgSend)(iconCls, factory, 0, bundleIdentifier);
        }
        if (!icon) {
            SEL initSel = NSSelectorFromString(@"initWithBundleIdentifier:");
            if ([iconCls instancesRespondToSelector:initSel]) {
                icon = ((id (*)(id, SEL, id))objc_msgSend)([iconCls alloc], initSel, bundleIdentifier);
            }
        }
    } @catch (NSException *e) {
        icon = nil;
    }
    if (!icon) return nil;

    CGFloat scale = [UIScreen mainScreen].scale;
    id descriptor = nil;
    @try {
        SEL factory = NSSelectorFromString(@"imageDescriptorWithSize:scale:");
        if ([descriptorCls respondsToSelector:factory]) {
            descriptor = ((id (*)(id, SEL, CGSize, CGFloat))objc_msgSend)(descriptorCls, factory,
                                                                          CGSizeMake(60.0, 60.0), scale);
        }
        if (!descriptor) {
            SEL initSel = NSSelectorFromString(@"initWithSize:scale:");
            if ([descriptorCls instancesRespondToSelector:initSel]) {
                descriptor = ((id (*)(id, SEL, CGSize, CGFloat))objc_msgSend)([descriptorCls alloc], initSel,
                                                                              CGSizeMake(60.0, 60.0), scale);
            }
        }
    } @catch (NSException *e) {
        descriptor = nil;
    }
    if (!descriptor) return nil;

    @try {
        // 优先拿 CGImage，不用跟 ISImage 打交道
        SEL cgSel = NSSelectorFromString(@"CGImageForDescriptor:");
        if ([icon respondsToSelector:cgSel]) {
            CGImageRef cgImage = ((CGImageRef (*)(id, SEL, id))objc_msgSend)(icon, cgSel, descriptor);
            if (cgImage) {
                return [UIImage imageWithCGImage:cgImage scale:scale orientation:UIImageOrientationUp];
            }
        }
        SEL prepareSel = NSSelectorFromString(@"prepareImageForDescriptor:");
        if ([icon respondsToSelector:prepareSel]) {
            id isImage = ((id (*)(id, SEL, id))objc_msgSend)(icon, prepareSel, descriptor);
            SEL imageSel = NSSelectorFromString(@"CGImage");
            if (isImage && [isImage respondsToSelector:imageSel]) {
                CGImageRef cgImage = ((CGImageRef (*)(id, SEL))objc_msgSend)(isImage, imageSel);
                if (cgImage) {
                    return [UIImage imageWithCGImage:cgImage scale:scale orientation:UIImageOrientationUp];
                }
            }
        }
    } @catch (NSException *e) {
    }
    return nil;
}

// ③ UIKit 私有快捷方法（部分系统版本仍然可用）
static UIImage *SFIconFromUIKitSPI(NSString *bundleIdentifier) {
    Class imageCls = [UIImage class];
    SEL selector = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    if (![imageCls respondsToSelector:selector]) return nil;
    @try {
        id image = ((id (*)(id, SEL, id, NSUInteger, CGFloat))objc_msgSend)(imageCls, selector,
                                                                           bundleIdentifier, 2,
                                                                           [UIScreen mainScreen].scale);
        return [image isKindOfClass:[UIImage class]] ? image : nil;
    } @catch (NSException *e) {
        return nil;
    }
}

// ④ 直接读 App 包里的 png（系统 App、TrollStore/侧载 App 基本都走这条）
static UIImage *SFIconFromBundleFiles(NSString *bundleIdentifier) {
    Class proxyCls = NSClassFromString(@"LSApplicationProxy");
    if (!proxyCls) return nil;

    NSString *bundlePath = nil;
    @try {
        id proxy = [proxyCls applicationProxyForIdentifier:bundleIdentifier];
        if ([proxy respondsToSelector:@selector(bundleURL)]) {
            NSURL *url = ((id (*)(id, SEL))objc_msgSend)(proxy, @selector(bundleURL));
            if ([url isKindOfClass:[NSURL class]]) bundlePath = url.path;
        }
        if (bundlePath.length == 0 && [proxy respondsToSelector:@selector(bundleIdentifier)]) {
            // 兜底：用 apps 目录 + bundle id 猜
            bundlePath = nil;
        }
    } @catch (NSException *e) {
    }
    if (bundlePath.length == 0) return nil;

    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:
                          [bundlePath stringByAppendingPathComponent:@"Info.plist"]];
    id iconsDict = info[@"CFBundleIcons"];
    if ([iconsDict isKindOfClass:[NSDictionary class]]) {
        id primary = iconsDict[@"CFBundlePrimaryIcon"];
        if ([primary isKindOfClass:[NSDictionary class]]) {
            id files = primary[@"CFBundleIconFiles"];
            if ([files isKindOfClass:[NSArray class]]) [candidates addObjectsFromArray:files];
            id iconName = primary[@"CFBundleIconName"];
            if ([iconName isKindOfClass:[NSString class]]) [candidates addObject:iconName];
        }
    }
    id legacyFiles = info[@"CFBundleIconFiles"];
    if ([legacyFiles isKindOfClass:[NSArray class]]) [candidates addObjectsFromArray:legacyFiles];
    id iconName = info[@"CFBundleIconName"];
    if ([iconName isKindOfClass:[NSString class]]) [candidates addObject:iconName];

    for (NSString *base in candidates) {
        if (![base isKindOfClass:[NSString class]] || base.length == 0) continue;
        NSString *trimmed = [base stringByDeletingPathExtension];
        for (NSString *suffix in @[@"@3x.png", @"@2x.png", @".png", @"@3x~iphone.png", @"@2x~iphone.png"]) {
            NSString *fileName = [trimmed stringByAppendingString:suffix];
            NSString *path = [bundlePath stringByAppendingPathComponent:fileName];
            UIImage *image = [UIImage imageWithContentsOfFile:path];
            if (image) return image;
        }
    }

    // 兜底：扫包里名字像图标的 png，取文件最大的那个
    NSArray<NSString *> *contents = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:bundlePath error:nil];
    NSString *bestPath = nil;
    unsigned long long bestSize = 0;
    for (NSString *fileName in contents) {
        if (![[fileName lowercaseString] hasSuffix:@".png"]) continue;
        NSString *lower = [fileName lowercaseString];
        if (!([lower hasPrefix:@"appicon"] || [lower hasPrefix:@"icon"] || [lower containsString:@"icon60"])) continue;
        NSString *path = [bundlePath stringByAppendingPathComponent:fileName];
        NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil];
        unsigned long long size = [attrs fileSize];
        if (size > bestSize) {
            bestSize = size;
            bestPath = path;
        }
    }
    if (bestPath.length) {
        UIImage *image = [UIImage imageWithContentsOfFile:bestPath];
        if (image) return image;
    }
    return nil;
}

static UIImage *SFRawIconForBundleIdentifier(NSString *bundleIdentifier) {
    Class proxyCls = NSClassFromString(@"LSApplicationProxy");

    @try {
        if (proxyCls) {
            id proxy = [proxyCls applicationProxyForIdentifier:bundleIdentifier];
            UIImage *image = SFIconFromIconData(proxy);
            if (image) return image;
        }
    } @catch (NSException *e) {
        SFLog(@"取图标(iconData)失败 %@: %@", bundleIdentifier, e.reason);
    }

    UIImage *image = SFIconFromIconServices(bundleIdentifier);
    if (image) return image;

    image = SFIconFromUIKitSPI(bundleIdentifier);
    if (image) return image;

    image = SFIconFromBundleFiles(bundleIdentifier);
    if (image) return image;

    return nil;
}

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

    UIImage *cached = [SFIconCache() objectForKey:bundleIdentifier];
    if (cached) return cached;

    UIImage *icon = SFRawIconForBundleIdentifier(bundleIdentifier);
    if (!icon) {
        icon = SFPlaceholderIcon(bundleIdentifier, SFLocalizedNameForBundleIdentifier(bundleIdentifier));
    }
    if (icon) [SFIconCache() setObject:icon forKey:bundleIdentifier];
    return icon;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<SFAppInfo %@ (%@)>", self.displayName, self.bundleIdentifier];
}

@end
