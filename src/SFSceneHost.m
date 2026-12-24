#import "SFSceneHost.h"
#import <objc/runtime.h>
#import "SFSceneRegistry.h"
#import "SFExternalLayerWindow.h"
#import "SFPrivateAPI.h"
#import "SFUtil.h"
#import "SFPreferences.h"
#import "SFConfig.h"
#import "SFDiagnostics.h"

// 图层宿主视图分两类：普通图层（含相机预览）挂进卡片；只有键盘必须单独放大窗口。
// 相机预览以前也被按「External」扔进全屏外部窗口，结果宿主换了、尺寸被拉成整屏，
// AVCaptureVideoPreviewLayer 直接不出图 —— 用户看到的就是「相机叫不醒」。
static BOOL SFClassNameMatches(UIView *view, NSArray<NSString *> *keywords) {
    for (Class cls = [view class]; cls; cls = class_getSuperclass(cls)) {
        NSString *name = NSStringFromClass(cls);
        for (NSString *keyword in keywords) {
            if ([name rangeOfString:keyword].location != NSNotFound) return YES;
        }
    }
    return NO;
}

static BOOL SFIsKeyboardLayerHostView(UIView *view) {
    return SFClassNameMatches(view, @[@"Keyboard"]);
}

// 相机预览不一定体现在宿主视图类名上，往下扫几层子视图/图层兜底
static BOOL SFViewTreeContainsCamera(UIView *view, NSInteger depth) {
    if (!view || depth < 0) return NO;
    if (SFClassNameMatches(view, @[@"Camera", @"Capture", @"Preview"])) return YES;
    if ([view.layer isKindOfClass:NSClassFromString(@"AVCaptureVideoPreviewLayer")]) return YES;
    for (CALayer *sublayer in view.layer.sublayers) {
        NSString *name = NSStringFromClass([sublayer class]);
        if ([name containsString:@"Capture"] || [name containsString:@"Preview"]) return YES;
    }
    for (UIView *sub in view.subviews) {
        if (SFViewTreeContainsCamera(sub, depth - 1)) return YES;
    }
    return NO;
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
// 已经走系统 presenter 通道（原生呈现）时，不再去拆挂图层，避免画面闪
@property (nonatomic) BOOL usingPresenter;

- (void)lookupAttempt:(NSUInteger)attempt completion:(SFSceneStartCompletion)completion;
- (void)attachScene:(id)scene completion:(SFSceneStartCompletion)completion;
- (void)rebuildLayers;
- (NSUInteger)currentLayerCount;
- (UIView *)presenterViewForScene:(id)scene;
- (void)mountPresenterView:(UIView *)view;
- (void)teardownPresenter;
- (void)verifyPresenterViewEventually;
- (void)verifyPresenterViewAttempt:(NSInteger)attempt;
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
        // 挂起态拉起：App 在后台起来，不抢你的前台界面，画面直接进小窗
        SFLog(@"%@ 未运行，挂起态拉起（不进前台）", self.bundleIdentifier);
        self.launchedByUs = YES;
        // 拉起是同步 XPC，丢到后台：小窗的动画/加载页立刻就能画出来，不会先卡一下
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            [SFSceneRegistry launchInBackground:self.bundleIdentifier];
        });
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

    // 已经在跑的几乎立刻就能拿到；刚拉起的用 0.05s 快速轮询（前 12 次），之后 0.12s
    NSUInteger limit = self.launchedToForeground ? 30 : (self.launchedByUs ? 60 : 12);
    double interval = (attempt < 12) ? 0.05 : (self.launchedByUs ? 0.12 : 0.1);

    // 挂起态拉起的 App 需要断言把它真正唤醒，pid 一出现就抢一次
    if (self.launchedByUs && !self.launchedToForeground) {
        if (attempt % 3 == 0) {
            [SFSceneRegistry acquireProcessAssertionForBundleIdentifier:self.bundleIdentifier];
        }
        id existing = [SFSceneRegistry sceneForBundleIdentifier:self.bundleIdentifier];
        if (existing) [SFSceneRegistry setScene:existing foreground:YES];
    }



    if (attempt >= limit) {
        SFLog(@"%@ 没有找到正在运行中的场景", self.bundleIdentifier);
        if (completion) {
            completion(NO, @"这个 App 没能从后台起来\n\n可以再试一次，或先从桌面打开它一次");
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

    // 场景推进到前台态，App 才会继续渲染
    [SFSceneRegistry setScene:scene foreground:YES];
    // 方向钉竖屏：小窗不跟随重力旋转
    [SFSceneRegistry pinSceneToPortrait:scene];

    // ① 先走系统原生呈现通道：iOS 16 上 App 真正出画面用的就是这条，
    //    直接接管它比「等宿主图层建出来」快得多，也不用等 0.4s 兜底。
    UIView *immediatePresenter = [self presenterViewForScene:scene];
    if (immediatePresenter) {
        [self mountPresenterView:immediatePresenter];
        self.lastLayerCount = 1;
        SFFileLog(@"%@ 直接走系统 presenter（已挂载）", self.bundleIdentifier);
        if (self.onLayersUpdated) self.onLayersUpdated(1);
        [self verifyPresenterViewEventually];

        if (completion) completion(YES, nil);
        return;
    }

    // ② presenter 不可用时退回图层宿主：补几次同步就够，不做长期轮询
    [self rebuildLayers];
    NSArray<NSNumber *> *delays = @[@0.15, @0.45, @1.0, @2.0];
    for (NSNumber *delay in delays) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [self rebuildLayersIfNeeded];
        });
    }

    SFLog(@"%@ 场景已挂载，图层 %lu 个", self.bundleIdentifier, (unsigned long)self.lastLayerCount);

    // 图层一直是 0 时再试一次 presenter（场景可能还没激活完）
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (!self.started || !self.container || self.usingPresenter) return;
        UIView *view = [self presenterViewForScene:self.scene];
        if (view) {
            [self mountPresenterView:view];
            self.lastLayerCount = 1;
            SFFileLog(@"%@ presenter 通道已挂载（二次尝试）", self.bundleIdentifier);
            if (self.onLayersUpdated) self.onLayersUpdated(1);
        }
    });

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
    if (self.usingPresenter) return;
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
        // 标识符必须唯一：以前所有小窗共用一个 "SplitFloat"，第二个窗口、以及关掉再开
        // 同一个 App 都会撞成「already in use」，presenter 建不出来，只能退回图层通道。
        static NSUInteger presenterSeq = 0;
        NSString *presenterID = [NSString stringWithFormat:@"MuziSplit-%@-%lu",
                                 self.bundleIdentifier, (unsigned long)(++presenterSeq)];
        id presenter = ((id (*)(id, SEL, id, NSUInteger))objc_msgSend)(pm, createSel, presenterID, 0);
        SFFileLog(@"%@ presenter 创建结果: %@", self.bundleIdentifier,
                  presenter ? NSStringFromClass([presenter class]) : @"(nil)");
        if (!presenter) return nil;

        if ([presenter respondsToSelector:@selector(activate)]) {
            ((void (*)(id, SEL))objc_msgSend)(presenter, @selector(activate));
            SFFileLog(@"%@ presenter 已激活", self.bundleIdentifier);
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

- (void)mountPresenterView:(UIView *)view {
    if (!self.container || !view) return;
    self.usingPresenter = YES;
    UIView *containerView = (UIView *)self.container;
    for (UIView *sub in [containerView.subviews copy]) [sub removeFromSuperview];
    view.frame = containerView.bounds;
    view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [containerView addSubview:view];
    self.presenterView = view;
}

- (void)teardownPresenter {
    @try {
        if (self.presenter && [self.presenter respondsToSelector:@selector(deactivate)]) {
            ((void (*)(id, SEL))objc_msgSend)(self.presenter, @selector(deactivate));
        }
        // 标识符占着不还，同一个 App 下次再开就报 "already in use"，只能退回图层通道
        if (self.presenter && [self.presenter respondsToSelector:@selector(invalidate)]) {
            ((void (*)(id, SEL))objc_msgSend)(self.presenter, @selector(invalidate));
        }
    } @catch (NSException *e) {
    }
    self.presenter = nil;
    [self.presenterView removeFromSuperview];
    self.presenterView = nil;
    self.usingPresenter = NO;
}

// presenter 建出来但一直没内容（场景还没激活完就会这样）：隔 0.6s 重挂一次，
// 两次都空才退回图层通道。这样既拿到了「立刻开始挂载」的速度，又不会停在黑屏。
- (void)verifyPresenterViewEventually {
    [self verifyPresenterViewAttempt:0];
}

- (void)verifyPresenterViewAttempt:(NSInteger)attempt {
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || !self.started) return;
        if (self.usingPresenter && self.presenterView.subviews.count > 0) return;

        if (attempt >= 2) {
            SFFileLog(@"%@ presenter 三次都是空的，退回图层通道", self.bundleIdentifier);
            [self teardownPresenter];
            [self rebuildLayers];
            return;
        }

        [self teardownPresenter];
        UIView *view = [self presenterViewForScene:self.scene];
        if (view) {
            [self mountPresenterView:view];
            self.lastLayerCount = 1;
            SFFileLog(@"%@ presenter 重挂（第 %ld 次）", self.bundleIdentifier, (long)(attempt + 2));
            if (self.onLayersUpdated) self.onLayersUpdated(1);
        }
        [self verifyPresenterViewAttempt:attempt + 1];
    });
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
    if (self.usingPresenter) return;

    UIView *containerView = (UIView *)self.container;
    [[SFExternalLayerWindow sharedInstance] removeAllForOwner:self.bundleIdentifier];

    for (UIView *sub in [containerView.subviews copy]) {
        [sub removeFromSuperview];
    }

    NSUInteger added = 0;
    BOOL sawCamera = NO;
    NSMutableArray<NSString *> *names = [NSMutableArray array];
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
            [names addObject:NSStringFromClass([hostView class])];

            if (SFViewTreeContainsCamera(hostView, 3)) sawCamera = YES;

            if (externalEnabled && SFIsKeyboardLayerHostView(hostView)) {
                // 键盘是真正的外部图层窗口，塞进卡片会被裁掉，只能放全屏穿透窗口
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
    SFFileLog(@"%@ 宿主图层 %lu 个：%@", self.bundleIdentifier, (unsigned long)added,
              [names componentsJoinedByString:@", "]);

    // 一旦发现相机预览，就把场景的「前台激活」再顶一次：
    // 相机比画面渲染挑剔得多，deactivationReasons 没清干净时 AVCaptureSession 直接失败，
    // 界面照常显示，只是永远不出图。
    if (sawCamera) {
        SFFileLog(@"%@ 检测到相机预览图层，唤起相机所需的前台激活", self.bundleIdentifier);
        for (NSNumber *delay in @[@0.0, @0.25, @0.8, @2.0]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                         (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                if (!self.started) return;
                [SFSceneRegistry wakeCameraForBundleIdentifier:self.bundleIdentifier];
            });
        }
    }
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
    self.usingPresenter = NO;

    self.container = nil;
    self.contentView = nil;
    self.scene = nil;
    self.lastLayerCount = 0;

    SFLog(@"%@ 小窗场景已释放", self.bundleIdentifier);
}

@end
