#import "SFDiagnostics.h"
#import "SFSceneRegistry.h"
#import "SFPrivateAPI.h"
#import "SFUtil.h"
#import "SFConfig.h"

@interface SFDiagnostics ()
@property (nonatomic, strong) NSMutableArray<NSString *> *buffer;
@property (nonatomic, copy) NSString *lastBundleIdentifier;
@end

void SFDiagAddLine(NSString *line) {
    [[SFDiagnostics shared] addLine:line];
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
        for (id layer in layers) {
            [out addObject:[NSString stringWithFormat:@"  · %@", NSStringFromClass([layer class])]];
        }

        id presentation = SFGetIvar(scene, "_uiPresentationManager");
        [out addObject:[NSString stringWithFormat:@"uiPresentationManager: %@",
                        presentation ? NSStringFromClass([presentation class]) : @"(nil)"]];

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
