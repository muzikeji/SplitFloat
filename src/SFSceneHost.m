#import "SFSceneHost.h"
#import "SFSceneRegistry.h"
#import "SFExternalLayerWindow.h"
#import "SFPrivateAPI.h"
#import "SFUtil.h"
#import "SFPreferences.h"
#import "SFConfig.h"
#import "SFDiagnostics.h"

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
@property (nonatomic) BOOL launchedByUs;
@property (nonatomic) BOOL launchedToForeground;
@property (nonatomic, strong) id presenter;
@property (nonatomic, strong) UIView *presenterView;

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
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(handleLayersChanged:)
                                                     name:@"SFSceneLayersChanged"
                                                   object:nil];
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

    // 先登记保活：场景一旦被系统去激活，图层就被拆了，再挂也是空的
    [SFSceneRegistry beginManagingBundleIdentifier:self.bundleIdentifier];

    if (![SFSceneRegistry isRunning:self.bundleIdentifier]) {
        // 先挂起态拉起：这样不会把你的界面顶掉，能出场景就最理想
        SFLog(@"%@ 未运行，先挂起态拉起", self.bundleIdentifier);
        self.launchedByUs = YES;
        if (![SFSceneRegistry launchInBackground:self.bundleIdentifier]) {
            self.launchedToForeground = YES;
            [SFSceneRegistry launchInForeground:self.bundleIdentifier];
        }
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

    // 已在跑的：8 × 0.15s ≈ 1.2s；刚拉起的：30 × 0.2s ≈ 6s（冷启动要等它起来）
    NSUInteger limit = self.launchedToForeground ? 30 : (self.launchedByUs ? 24 : 8);
    double interval = self.launchedByUs ? 0.2 : 0.15;

    // 挂起态拉起的 App 需要断言把它真正唤醒，pid 一出现就抢一次
    if (self.launchedByUs && !self.launchedToForeground) {
        if (attempt % 3 == 0) {
            [SFSceneRegistry acquireProcessAssertionForBundleIdentifier:self.bundleIdentifier];
        }
        id existing = [SFSceneRegistry sceneForBundleIdentifier:self.bundleIdentifier];
        if (existing) [SFSceneRegistry setScene:existing foreground:YES];
    }

    // 挂起态拉起拿不到场景，就退回前台拉一次（会短暂切到 App）
    if (self.launchedByUs && !self.launchedToForeground && attempt >= 24) {
        SFLog(@"%@ 挂起态拉不出场景，改为前台启动", self.bundleIdentifier);
        self.launchedToForeground = YES;
        [SFSceneRegistry launchInForeground:self.bundleIdentifier];
        [self lookupAttempt:0 completion:completion];
        return;
    }

    if (attempt >= limit) {
        SFLog(@"%@ 没有找到正在运行中的场景", self.bundleIdentifier);
        if (completion) {
            completion(NO, @"这个 App 现在没在运行\n\n请先从桌面打开它一次，按 Home 回到桌面后，再选它开小窗");
        }
        return;
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(interval * NSEC_PER_SEC)),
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

    // 图层是陆续建出来的，补几次同步就够，不做长期轮询（轮询会把 SpringBoard 拖慢）
    NSArray<NSNumber *> *delays = @[@0.25, @0.6, @1.2, @2.4];
    for (NSNumber *delay in delays) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [self rebuildLayersIfNeeded];
        });
    }

    SFLog(@"%@ 场景已挂载，图层 %lu 个", self.bundleIdentifier, (unsigned long)self.lastLayerCount);

    // 图层 0 时换一条系统通道：用 scene 自己的呈现管理器把场景挂进一个 presenter 视图。
    // iOS 16 上普通 App 的 scene 不会给 _UISceneLayerHostContainerView 产出 layer，
    // 但 presenter 是系统自己用来把「非全屏场景」画进别的进程的官方机制。
    if (self.lastLayerCount == 0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (!self.started || !self.container || self.lastLayerCount > 0) return;
            UIView *view = [self presenterViewForScene:self.scene];
            if (view) {
                for (UIView *sub in [((UIView *)self.container).subviews copy]) [sub removeFromSuperview];
                view.frame = ((UIView *)self.container).bounds;
                view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                [((UIView *)self.container) addSubview:view];
                self.presenterView = view;
                self.lastLayerCount = 1;
                SFFileLog(@"%@ presenter 通道已挂载", self.bundleIdentifier);
                if (self.onLayersUpdated) self.onLayersUpdated(1);
            }
        });
    }

    if (self.launchedToForeground) {
        // 前台拉起时切到了 App，挂好后回桌面，小窗留在最上层
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [SFSceneRegistry goHomeIfPossible];
        });
    }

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
    // 已经是 0 就一直重试（App 刚启动时图层还没建出来）；有图层了只在数量变化时重建
    if (count == self.lastLayerCount && count > 0) return;

    if (count == 0) {
        // 兜底：让容器自己重建一次图层宿主
        @try {
            SEL rebuild = NSSelectorFromString(@"_rebuildLayersForReason:");
            if ([self.container respondsToSelector:rebuild]) {
                ((void (*)(id, SEL, id))objc_msgSend)(self.container, rebuild, @"SplitFloat");
            }
        } @catch (NSException *e) {
            // 忽略
        }
    }
    [self rebuildLayers];
}

- (UIView *)presenterViewForScene:(id)scene {
    @try {
        id pm = nil;
        SEL pmSel = NSSelectorFromString(@"uiPresentationManager");
        if ([scene respondsToSelector:pmSel]) {
            pm = ((id (*)(id, SEL))objc_msgSend)(scene, pmSel);
        }
        if (!pm) pm = SFGetIvar(scene, "_uiPresentationManager");
        SFFileLog(@"%@ presenter: uiPresentationManager=%@", self.bundleIdentifier,
                  pm ? NSStringFromClass([pm class]) : @"(nil)");
        if (!pm) return nil;

        SEL createSel = NSSelectorFromString(@"createPresenterWithIdentifier:priority:");
        if (![pm respondsToSelector:createSel]) {
            SFFileLog(@"%@ presenter: 没有 createPresenterWithIdentifier:priority:", self.bundleIdentifier);
            return nil;
        }
        id presenter = ((id (*)(id, SEL, id, NSUInteger))objc_msgSend)(pm, createSel, @"SplitFloat", 0);
        SFFileLog(@"%@ presenter 创建结果: %@", self.bundleIdentifier,
                  presenter ? NSStringFromClass([presenter class]) : @"(nil)");
        if (!presenter) return nil;

        if ([presenter respondsToSelector:@selector(activate)]) {
            BOOL ok = ((BOOL (*)(id, SEL))objc_msgSend)(presenter, @selector(activate));
            SFFileLog(@"%@ presenter activate -> %d", self.bundleIdentifier, ok);
        }
        if (![presenter respondsToSelector:@selector(presentationView)]) {
            SFFileLog(@"%@ presenter 没有 presentationView", self.bundleIdentifier);
            return nil;
        }
        UIView *view = ((id (*)(id, SEL))objc_msgSend)(presenter, @selector(presentationView));
        SFFileLog(@"%@ presenter view = %@", self.bundleIdentifier,
                  view ? NSStringFromClass([view class]) : @"(nil)");
        if (!view) return nil;
        self.presenter = presenter;
        return view;
    } @catch (NSException *e) {
        SFFileLog(@"presenter 通道异常: %@", e.reason);
    }
    return nil;
}

- (void)handleLayersChanged:(NSNotification *)note {
    if (!self.started) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self rebuildLayersIfNeeded];
    });
}

- (NSUInteger)currentLayerCount {
    return [SFSceneRegistry layersForScene:self.scene].count;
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
        NSArray *layers = [SFSceneRegistry layersForScene:self.scene];
        if (layers.count == 0) {
            SFLog(@"%@ scene=%@ 暂时没有图层", self.bundleIdentifier,
                  NSStringFromClass([self.scene class]));
            return;
        }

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
    [[NSNotificationCenter defaultCenter] removeObserver:self name:@"SFSceneLayersChanged" object:nil];

    [SFSceneRegistry endManagingBundleIdentifier:self.bundleIdentifier];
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

    @try {
        if (self.presenter && [self.presenter respondsToSelector:@selector(deactivate)]) {
            ((void (*)(id, SEL))objc_msgSend)(self.presenter, @selector(deactivate));
        }
    } @catch (NSException *e) {
    }
    self.presenter = nil;
    self.presenterView = nil;

    self.container = nil;
    self.contentView = nil;
    self.scene = nil;
    self.lastLayerCount = 0;

    SFLog(@"%@ 小窗场景已释放", self.bundleIdentifier);
}

@end
