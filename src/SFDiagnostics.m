#import "SFDiagnostics.h"
#include <stdarg.h>
#import "SFSceneRegistry.h"
#import "SFPrivateAPI.h"
#import "SFUtil.h"
#import "SFConfig.h"
#import "SFWindowManager.h"
#import "SFEdgeHandleWindow.h"

@interface SFDiagnostics ()
@property (nonatomic, strong) NSMutableArray<NSString *> *buffer;
@property (nonatomic, copy) NSString *lastBundleIdentifier;
@end

void SFDiagAddLine(NSString *line) {
    [[SFDiagnostics shared] addLine:line];
}

__attribute__((unused)) static NSString *SFLogFilePath(void) {
    return @"/var/mobile/Library/Caches/SplitFloat.log";
}

static NSArray<NSString *> *SFLogPaths(void) {
    NSMutableArray *paths = [NSMutableArray arrayWithObject:@"/var/mobile/Library/Caches/SplitFloat.log"];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *base = @"/var/containers/Bundle/Application";
    for (NSString *name in [fm contentsOfDirectoryAtPath:base error:NULL]) {
        if (![name hasPrefix:@".jbroot"]) continue;
        NSString *path = [NSString stringWithFormat:@"%@/%@/var/mobile/Library/Caches/SplitFloat.log", base, name];
        if (![paths containsObject:path]) [paths addObject:path];
    }
    return paths;
}

void SFFileLog(NSString *format, ...) {
    @autoreleasepool {
        va_list args;
        va_start(args, format);
        NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
        va_end(args);

        NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
        formatter.dateFormat = @"HH:mm:ss.SSS";
        NSString *line = [NSString stringWithFormat:@"%@ %@\n", [formatter stringFromDate:[NSDate date]], message];

        NSFileManager *fm = [NSFileManager defaultManager];
        for (NSString *path in SFLogPaths()) {
            NSString *dir = [path stringByDeletingLastPathComponent];
            if (![fm fileExistsAtPath:dir]) continue;
            NSDictionary *attrs = [fm attributesOfItemAtPath:path error:NULL];
            if (attrs && [attrs fileSize] > 512 * 1024) {
                [fm removeItemAtPath:path error:NULL];
            }
            if (![fm fileExistsAtPath:path]) {
                [line writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
                continue;
            }
            NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
            if (!handle) continue;
            @try {
                [handle seekToEndOfFile];
                [handle writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
            } @catch (NSException *e) {
            }
            [handle closeFile];
        }
    }
}

void SFWriteHeartbeat(void) {
    @autoreleasepool {
        NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
        formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss";
        NSString *stamp = [NSString stringWithFormat:@"SplitFloat loaded at %@\n",
                           [formatter stringFromDate:[NSDate date]]];
        for (NSString *path in SFLogPaths()) {
            NSString *dir = [path stringByDeletingLastPathComponent];
            if (![[NSFileManager defaultManager] fileExistsAtPath:dir]) continue;
            NSString *alive = [dir stringByAppendingPathComponent:@"SplitFloat.alive"];
            [stamp writeToFile:alive atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        }
        SFFileLog(@"===== SpringBoard 启动，插件已注入 =====");
    }
}

@implementation SFDiagnostics

+ (instancetype)shared {
    static SFDiagnostics *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [[SFDiagnostics alloc] init]; });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _buffer = [NSMutableArray array];
    }
    return self;
}

- (void)addLine:(NSString *)line {
    if (line.length == 0) return;
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.dateFormat = @"HH:mm:ss";
    NSString *stamped = [NSString stringWithFormat:@"%@  %@", [formatter stringFromDate:[NSDate date]], line];

    dispatch_async(dispatch_get_main_queue(), ^{
        [self.buffer addObject:stamped];
        while (self.buffer.count > 300) [self.buffer removeObjectAtIndex:0];
    });
}

- (NSArray<NSString *> *)lines {
    return [self.buffer copy];
}

- (void)clear {
    [self.buffer removeAllObjects];
}

- (void)rememberProbeBundleIdentifier:(NSString *)bundleIdentifier {
    self.lastBundleIdentifier = bundleIdentifier;
}

- (NSString *)probeLastBundleIdentifier {
    return self.lastBundleIdentifier.length ? self.lastBundleIdentifier : @"com.tencent.xin";
}

#pragma mark - 探测

- (NSString *)probeBundleIdentifier:(NSString *)bundleIdentifier {
    if (bundleIdentifier.length == 0) bundleIdentifier = [self probeLastBundleIdentifier];

    NSMutableArray<NSString *> *out = [NSMutableArray array];
    [out addObject:[NSString stringWithFormat:@"目标 App: %@", bundleIdentifier]];
    [out addObject:[NSString stringWithFormat:@"保活 hook: %@", [SFSceneRegistry hooksInstalled] ? @"已装" : @"未装"]];
    [out addObject:[NSString stringWithFormat:@"在保活的 App: %@",
                    [[SFSceneRegistry managedBundleIdentifiers] componentsJoinedByString:@", "]]];
    [out addObject:[NSString stringWithFormat:@"进程在跑: %@", [SFSceneRegistry isRunning:bundleIdentifier] ? @"是" : @"否"]];
    [out addObject:[NSString stringWithFormat:@"pid: %d", [SFSceneRegistry pidForBundleIdentifier:bundleIdentifier]]];

    id manager = [SFSceneRegistry sceneManager];
    [out addObject:[NSString stringWithFormat:@"sceneManager: %@", manager ? NSStringFromClass([manager class]) : @"(nil)"]];

    id scene = [SFSceneRegistry sceneForBundleIdentifier:bundleIdentifier];
    if (!scene) {
        [out addObject:@"FBScene: 未找到"];
        [out addObject:@"→ 说明场景定位失败，需要换查找路径"];
        return [out componentsJoinedByString:@"\n"];
    }

    [out addObject:[NSString stringWithFormat:@"FBScene: %@", NSStringFromClass([scene class])]];

    @try {
        if ([scene respondsToSelector:@selector(identifier)]) {
            id identifier = ((id (*)(id, SEL))objc_msgSend)(scene, @selector(identifier));
            [out addObject:[NSString stringWithFormat:@"scene.identifier: %@", identifier]];
        }
        NSInteger state = -1;
        if ([scene respondsToSelector:@selector(isActive)]) {
            state = ((BOOL (*)(id, SEL))objc_msgSend)(scene, @selector(isActive)) ? 1 : 0;
        }
        [out addObject:[NSString stringWithFormat:@"isActive: %@", state < 0 ? @"?" : (state ? @"是" : @"否")]];

        id settings = SFGetIvar(scene, "_settings") ?: ([scene respondsToSelector:@selector(settings)]
            ? ((id (*)(id, SEL))objc_msgSend)(scene, @selector(settings)) : nil);
        if (settings) {
            [out addObject:[NSString stringWithFormat:@"settings: %@", NSStringFromClass([settings class])]];
            if ([settings respondsToSelector:@selector(isForeground)]) {
                BOOL fg = ((BOOL (*)(id, SEL))objc_msgSend)(settings, @selector(isForeground));
                [out addObject:[NSString stringWithFormat:@"settings.isForeground: %@", fg ? @"是" : @"否"]];
            }
        }

        id layerManager = SFGetIvar(scene, "_layerManager");
        if (!layerManager && [scene respondsToSelector:@selector(layerManager)]) {
            layerManager = ((id (*)(id, SEL))objc_msgSend)(scene, @selector(layerManager));
        }
        [out addObject:[NSString stringWithFormat:@"layerManager: %@",
                        layerManager ? NSStringFromClass([layerManager class]) : @"(nil)"]];

        NSArray *layers = [SFSceneRegistry layersForScene:scene];
        [out addObject:[NSString stringWithFormat:@"layers: %lu 个", (unsigned long)layers.count]];
        [out addObject:[NSString stringWithFormat:@"图层容器原始值: %@",
                        [SFSceneRegistry layerStorageDescriptionForScene:scene]]];
        for (id layer in layers) {
            [out addObject:[NSString stringWithFormat:@"  · %@", NSStringFromClass([layer class])]];
        }

        id presentation = SFGetIvar(scene, "_uiPresentationManager");
        [out addObject:[NSString stringWithFormat:@"uiPresentationManager(ivar): %@",
                        presentation ? NSStringFromClass([presentation class]) : @"(nil)"]];
        id pm = nil;
        if ([scene respondsToSelector:NSSelectorFromString(@"uiPresentationManager")]) {
            pm = ((id (*)(id, SEL))objc_msgSend)(scene, NSSelectorFromString(@"uiPresentationManager"));
        }
        [out addObject:[NSString stringWithFormat:@"uiPresentationManager(getter): %@",
                        pm ? NSStringFromClass([pm class]) : @"(nil)"]];
        [out addObject:[NSString stringWithFormat:@"presenter 可建: %@",
                        (pm && [pm respondsToSelector:NSSelectorFromString(@"createPresenterWithIdentifier:priority:")]) ? @"是" : @"否"]];

        id sceneSettings = [scene respondsToSelector:@selector(settings)]
            ? ((id (*)(id, SEL))objc_msgSend)(scene, @selector(settings)) : nil;
        if (sceneSettings) {
            if ([sceneSettings respondsToSelector:NSSelectorFromString(@"deactivationReasons")]) {
                unsigned long long reasons = ((unsigned long long (*)(id, SEL))objc_msgSend)(sceneSettings, NSSelectorFromString(@"deactivationReasons"));
                [out addObject:[NSString stringWithFormat:@"deactivationReasons: %llu", reasons]];
            }
            if ([sceneSettings respondsToSelector:NSSelectorFromString(@"level")]) {
                double level = ((double (*)(id, SEL))objc_msgSend)(sceneSettings, NSSelectorFromString(@"level"));
                [out addObject:[NSString stringWithFormat:@"level: %.3f", level]];
            }
        }

        Class containerCls = NSClassFromString(@"_UISceneLayerHostContainerView");
        [out addObject:[NSString stringWithFormat:@"容器类可用: %@", containerCls ? @"是" : @"否"]];
        if (containerCls) {
            [out addObject:[NSString stringWithFormat:@"initWithScene:debugDescription: %@",
                            [containerCls instancesRespondToSelector:@selector(initWithScene:debugDescription:)] ? @"有" : @"无"]];
            [out addObject:[NSString stringWithFormat:@"_createHostViewForLayer: %@",
                            [containerCls instancesRespondToSelector:@selector(_createHostViewForLayer:)] ? @"有" : @"无"]];
        }
    } @catch (NSException *e) {
        [out addObject:[NSString stringWithFormat:@"探测异常: %@", e.reason]];
    }

    if ([out.lastObject hasPrefix:@"  "]) {
        [out addObject:@"→ 有图层才可能出画面；layers 为 0 就是黑屏的直接原因"];
    }
    return [out componentsJoinedByString:@"\n"];
}

@end

#pragma mark - 自检应答

// 复用 Darwin 通知当「跨进程回话」通道：设置面板发 ping，
// SpringBoard 侧按自己的运行状态回不同的通知名。不依赖文件、不依赖日志能否写盘。
static void SFPostDarwin(NSString *name) {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)name, NULL, NULL, true);
}

static void SFCheckNotifyCallback(CFNotificationCenterRef center, void *observer,
                                  CFNotificationName name, const void *object,
                                  CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            // 1) 先回「我活着」：能收到这条，就证明 dylib 在 SpringBoard 里加载并跑了回调
            SFPostDarwin(@"com.muzikeji.splitfloat.selfcheck.alive");

            SFWindowManager *manager = [SFWindowManager sharedInstance];
            BOOL started = [[manager valueForKey:@"started"] boolValue];
            id windowsObject = [manager valueForKey:@"windows"];
            NSUInteger windowCount = [windowsObject respondsToSelector:@selector(count)]
                ? (NSUInteger)[windowsObject count] : 0;
            BOOL handleVisible = [[SFEdgeHandleWindow sharedHandle] isVisibleOnScreen];

            CGSize space = CGSizeZero;
            @try {
                for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
                    if (![scene isKindOfClass:[UIWindowScene class]]) continue;
                    space = ((UIWindowScene *)scene).coordinateSpace.bounds.size;
                    break;
                }
            } @catch (NSException *e) {
            }

            // 2) 再按状态回不同的名字
            if (started && handleVisible) {
                SFPostDarwin(@"com.muzikeji.splitfloat.selfcheck.a");
            } else if (started) {
                SFPostDarwin(@"com.muzikeji.splitfloat.selfcheck.b");
            } else {
                SFPostDarwin(@"com.muzikeji.splitfloat.selfcheck.c");
            }

            // 备用通道：把关态写进 CFPreferences，面板侧即使收不到通知也能读到
            NSDictionary *state = @{@"time": @([[NSDate date] timeIntervalSince1970]),
                                    @"started": @(started),
                                    @"windows": @(windowCount),
                                    @"handle": @(handleVisible),
                                    @"space": NSStringFromCGSize(space)};
            CFPreferencesSetAppValue(CFSTR("SFSelfCheckState"),
                                     (__bridge CFPropertyListRef)state,
                                     CFSTR("com.muzikeji.splitfloat.prefs"));
            CFPreferencesAppSynchronize(CFSTR("com.muzikeji.splitfloat.prefs"));

            SFFileLog(@"SELFCHECK started=%d 小窗=%lu 把手=%@ 空间=%.0fx%.0f 方向=%ld 角=%.0f°",
                      started, (unsigned long)windowCount,
                      handleVisible ? @"在屏上" : @"不在屏上",
                      space.width, space.height,
                      (long)[UIDevice currentDevice].orientation,
                      SFContentRotationAngle() * 180.0 / M_PI);
        }
    });
}

void SFInstallSelfCheckResponder(void) {
    static BOOL installed = NO;
    if (installed) return;
    installed = YES;
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                    NULL,
                                    SFCheckNotifyCallback,
                                    CFSTR("com.muzikeji.splitfloat.selfcheck"),
                                    NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
    SFFileLog(@"自检应答已安装");
}

__attribute__((constructor)) static void SFDiagnosticsBootstrap(void) {
    @autoreleasepool {
        SFFileLog(@"===== dylib 已加载（constructor，进程=%@）=====",
                  [[NSProcessInfo processInfo] processName]);
        SFInstallSelfCheckResponder();
    }
}
