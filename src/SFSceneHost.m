#import "SFSceneHost.h"
#import "SFSceneRegistry.h"
#import "SFExternalLayerWindow.h"
#import "SFPrivateAPI.h"
#import "SFUtil.h"
#import "SFPreferences.h"
#import "SFConfig.h"

// 图层宿主视图分两类：普通图层挂进容器；键盘/相机这类外部图层要单独放大窗口，
// 否则会被小窗裁剪掉
static BOOL SFIsExternalLayerHostView(UIView *view) {
    if (!view) return NO;
    NSString *className = NSStringFromClass([view class]);
    return [className containsString:@"External"];
}

@interface SFSceneHost ()
@property (nonatomic, copy, readwrite) NSString *bundleIdentifier;
@property (nonatomic, strong, readwrite) UIView *contentView;
@property (nonatomic, strong, readwrite) id scene;
@property (nonatomic, strong) id container;
@property (nonatomic) BOOL started;
@property (nonatomic) NSUInteger lastLayerCount;

- (void)lookupAttempt:(NSUInteger)attempt completion:(SFSceneStartCompletion)completion;
- (void)attachScene:(id)scene completion:(SFSceneStartCompletion)completion;
- (void)rebuildLayers;
- (NSUInteger)currentLayerCount;
@end

@implementation SFSceneHost

- (instancetype)initWithBundleIdentifier:(NSString *)bundleIdentifier {
    self = [super init];
    if (self) {
        _bundleIdentifier = [bundleIdentifier copy];
    }
    return self;
}

- (BOOL)running {
    return _started && self.container != nil;
}

#pragma mark - 启动（不主动拉起 App）

// 只接管已经在跑的场景。没跑就让用户自己先打开一次，避免点一下就被弹去别的 App。
- (void)startWithCompletion:(SFSceneStartCompletion)completion {
    if (self.started) {
        if (completion) completion(self.running, self.running ? nil : @"场景未就绪");
        return;
    }
    self.started = YES;

    if (self.bundleIdentifier.length == 0) {
        if (completion) completion(NO, @"没有指定 App");
        return;
    }

    if (![SFSceneRegistry isRunning:self.bundleIdentifier]) {
        // 没在跑就别去拉起它，直接告诉用户怎么做
        SFLog(@"%@ 未运行，跳过挂载", self.bundleIdentifier);
        if (completion) {
            completion(NO, @"这个 App 现在没在运行\n\n请先从桌面打开它一次，按 Home 回到桌面，再回来选它开小窗");
        }
        return;
    }

    [self lookupAttempt:0 completion:completion];
}

- (void)lookupAttempt:(NSUInteger)attempt completion:(SFSceneStartCompletion)completion {
    if (!self.started) return;

    id scene = [SFSceneRegistry sceneForBundleIdentifier:self.bundleIdentifier];
    if (scene) {
        [self attachScene:scene completion:completion];
        return;
    }

    // 8 次 × 0.15s ≈ 1.2s，够覆盖「刚按 Home 场景还在收尾」的情况
    if (attempt >= 8) {
        SFLog(@"%@ 没有找到正在运行中的场景", self.bundleIdentifier);
        if (completion) {
            completion(NO, @"这个 App 现在没在运行\n\n请先从桌面打开它一次，按 Home 回到桌面后，再选它开小窗");
        }
        return;
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self lookupAttempt:attempt + 1 completion:completion];
    });
}

#pragma mark - 挂载图层

- (void)attachScene:(id)scene completion:(SFSceneStartCompletion)completion {
    self.scene = scene;

    Class containerCls = NSClassFromString(@"_UISceneLayerHostContainerView");
    if (!containerCls) {
        if (completion) completion(NO, @"系统没有 _UISceneLayerHostContainerView");
        return;
    }

    id container = nil;
    @try {
        if ([containerCls instancesRespondToSelector:@selector(initWithScene:debugDescription:)]) {
            container = ((id (*)(id, SEL, id, id))objc_msgSend)([containerCls alloc],
                                                               @selector(initWithScene:debugDescription:),
                                                               scene, @"SplitFloat");
        } else if ([containerCls instancesRespondToSelector:@selector(initWithScene:)]) {
            container = ((id (*)(id, SEL, id))objc_msgSend)([containerCls alloc],
                                                            @selector(initWithScene:),
                                                            scene);
        }
    } @catch (NSException *e) {
        SFLog(@"创建图层容器异常: %@", e.reason);
    }

    if (!container) {
        if (completion) completion(NO, @"图层容器创建失败");
        return;
    }

    CGRect screen = SFScreenBounds();
    UIView *containerView = (UIView *)container;
    containerView.frame = CGRectMake(0, 0, screen.size.width, screen.size.height);
    containerView.backgroundColor = [UIColor blackColor];
    containerView.clipsToBounds = YES;

    self.container = container;
    self.contentView = containerView;

    [self rebuildLayers];

    // 场景推进到前台态，App 才会继续渲染
    [SFSceneRegistry setScene:scene foreground:YES];
    [SFSceneRegistry startKeepAliveForBundleIdentifier:self.bundleIdentifier];
    [SFSceneRegistry acquireProcessAssertionForBundleIdentifier:self.bundleIdentifier];

    // 图层是陆续建出来的，补几次同步就够，不做长期轮询（轮询会把 SpringBoard 拖慢）
    NSArray<NSNumber *> *delays = @[@0.25, @0.6, @1.2, @2.4];
    for (NSNumber *delay in delays) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [self rebuildLayersIfNeeded];
        });
    }

    SFLog(@"%@ 场景已挂载，图层 %lu 个", self.bundleIdentifier, (unsigned long)self.lastLayerCount);

    if (completion) {
        completion(self.lastLayerCount > 0, self.lastLayerCount > 0
                   ? nil
                   : @"场景拿到了，但还没有任何图层\nApp 可能刚启动还没画完，点这里重试");
    }
}

// 整批重建。图层数量没变就不动，避免频繁摘挂导致画面闪。
- (void)rebuildLayersIfNeeded {
    if (!self.started || !self.container || !self.scene) return;
    NSUInteger count = [self currentLayerCount];
    if (count == self.lastLayerCount && count > 0) return;
    [self rebuildLayers];
}

- (NSUInteger)currentLayerCount {
    @try {
        if (![self.scene respondsToSelector:@selector(layerManager)]) return 0;
        id layerManager = ((id (*)(id, SEL))objc_msgSend)(self.scene, @selector(layerManager));
        if (![layerManager respondsToSelector:@selector(layers)]) return 0;
        NSArray *layers = ((id (*)(id, SEL))objc_msgSend)(layerManager, @selector(layers));
        return [layers isKindOfClass:[NSArray class]] ? layers.count : 0;
    } @catch (NSException *e) {
        return 0;
    }
}

- (void)rebuildLayers {
    if (!self.container || !self.scene) return;

    UIView *containerView = (UIView *)self.container;
    [[SFExternalLayerWindow sharedInstance] removeAllForOwner:self.bundleIdentifier];

    for (UIView *sub in [containerView.subviews copy]) {
        [sub removeFromSuperview];
    }

    NSUInteger added = 0;
    @try {
        if (![self.scene respondsToSelector:@selector(layerManager)]) return;
        id layerManager = ((id (*)(id, SEL))objc_msgSend)(self.scene, @selector(layerManager));
        if (![layerManager respondsToSelector:@selector(layers)]) return;
        NSArray *layers = ((id (*)(id, SEL))objc_msgSend)(layerManager, @selector(layers));
        if (![layers isKindOfClass:[NSArray class]]) return;

        BOOL externalEnabled = [SFPreferences boolForKey:@"SFEnableExternalLayerWindow" fallback:YES];

        for (id layer in layers) {
            UIView *hostView = nil;
            if ([self.container respondsToSelector:@selector(_createHostViewForLayer:)]) {
                hostView = ((id (*)(id, SEL, id))objc_msgSend)(self.container,
                                                               @selector(_createHostViewForLayer:),
                                                               layer);
            }
            if (!hostView) continue;
            added++;

            if (externalEnabled && SFIsExternalLayerHostView(hostView)) {
                // 键盘、相机预览、系统 Alert：走全屏穿透窗口，位置和尺寸由图层自己决定
                [[SFExternalLayerWindow sharedInstance] addHostView:hostView
                                                              owner:self.bundleIdentifier];
            } else {
                hostView.frame = containerView.bounds;
                hostView.autoresizingMask =
                    UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                [containerView addSubview:hostView];
            }
        }
    } @catch (NSException *e) {
        SFLog(@"同步图层异常: %@", e.reason);
    }

    self.lastLayerCount = added;
    SFLog(@"%@ 宿主图层 %lu 个", self.bundleIdentifier, (unsigned long)added);
    if (self.onLayersUpdated) self.onLayersUpdated(added);
}

#pragma mark - 关闭

- (void)stop {
    self.started = NO;

    [SFSceneRegistry stopKeepAliveForBundleIdentifier:self.bundleIdentifier];
    [SFSceneRegistry releaseProcessAssertionForBundleIdentifier:self.bundleIdentifier];
    [[SFExternalLayerWindow sharedInstance] removeAllForOwner:self.bundleIdentifier];

    // 容器必须先 invalidate 再摘掉，直接释放会挂在图层管理器里（这是 safe mode 的常见来源）
    @try {
        if ([self.container respondsToSelector:@selector(invalidate)]) {
            [(id)self.container invalidate];
        }
    } @catch (NSException *e) {
        SFLog(@"invalidate 容器异常: %@", e.reason);
    }

    UIView *containerView = (UIView *)self.container;
    for (UIView *sub in [containerView.subviews copy]) {
        [sub removeFromSuperview];
    }
    [containerView removeFromSuperview];

    self.container = nil;
    self.contentView = nil;
    self.scene = nil;
    self.lastLayerCount = 0;

    SFLog(@"%@ 小窗场景已释放", self.bundleIdentifier);
}

@end
