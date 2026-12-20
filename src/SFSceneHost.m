#import "SFSceneHost.h"
#import "SFSceneRegistry.h"
#import "SFExternalLayerWindow.h"
#import "SFPrivateAPI.h"
#import "SFUtil.h"
#import "SFPreferences.h"
#import "SFConfig.h"

static NSString *SFLayerKey(id layer) {
    if (!layer) return nil;
    for (NSString *selectorName in @[@"identifier", @"layerIdentifier", @"sceneLayerIdentifier"]) {
        SEL selector = NSSelectorFromString(selectorName);
        if (![layer respondsToSelector:selector]) continue;
        id value = ((id (*)(id, SEL))objc_msgSend)(layer, selector);
        if (value) return [value description];
    }
    return [NSString stringWithFormat:@"%p", layer];
}

static BOOL SFIsExternalLayerHostView(UIView *view) {
    if (!view) return NO;
    NSString *className = NSStringFromClass([view class]);
    return [className containsString:@"External"] ||
           [className containsString:@"Keyboard"] ||
           [className containsString:@"Camera"];
}

@interface SFSceneHost ()
@property (nonatomic, copy, readwrite) NSString *bundleIdentifier;
@property (nonatomic, strong, readwrite) UIView *contentView;
@property (nonatomic, strong, readwrite) id scene;
@property (nonatomic, strong) id container;
@property (nonatomic, strong) NSMutableDictionary<NSString *, UIView *> *layerViews;
@property (nonatomic) dispatch_source_t refreshTimer;
@property (nonatomic) BOOL started;
@property (nonatomic) BOOL openedFromForeground;
@end

@implementation SFSceneHost

- (instancetype)initWithBundleIdentifier:(NSString *)bundleIdentifier {
    self = [super init];
    if (self) {
        _bundleIdentifier = [bundleIdentifier copy];
        _layerViews = [NSMutableDictionary dictionary];
    }
    return self;
}

- (BOOL)running {
    return _started && self.container != nil;
}

#pragma mark - 启动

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

    // 已经在跑就直接挂；没跑先挂起态拉起，拿不到 scene 再前台拉一次
    [SFSceneRegistry launchInBackground:self.bundleIdentifier];
    [self pollSceneAttempt:0 foregroundFallbackTried:NO completion:completion];
}

- (void)pollSceneAttempt:(NSUInteger)attempt
 foregroundFallbackTried:(BOOL)foregroundTried
              completion:(SFSceneStartCompletion)completion {
    id scene = [SFSceneRegistry sceneForBundleIdentifier:self.bundleIdentifier];
    if (scene) {
        [self attachScene:scene completion:completion];
        return;
    }

    const NSUInteger backgroundAttempts = 6;    // ~1.2s
    const NSUInteger foregroundAttempts = 25;   // ~5s

    if (!foregroundTried && attempt >= backgroundAttempts) {
        SFLog(@"%@ 后台拉不起 scene，改为前台启动一次", self.bundleIdentifier);
        [SFSceneRegistry launchInForeground:self.bundleIdentifier];
        self.openedFromForeground = YES;
        [self pollSceneAttempt:0 foregroundFallbackTried:YES completion:completion];
        return;
    }

    if (foregroundTried && attempt >= foregroundAttempts) {
        SFLog(@"%@ 始终没有 scene", self.bundleIdentifier);
        if (completion) {
            completion(NO, @"拿不到该 App 的场景\n请先手动打开它一次，再重新选");
        }
        return;
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self pollSceneAttempt:attempt + 1
        foregroundFallbackTried:foregroundTried
                     completion:completion];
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
    ((UIView *)container).frame = CGRectMake(0, 0, screen.size.width, screen.size.height);
    ((UIView *)container).clipsToBounds = YES;
    ((UIView *)container).backgroundColor = [UIColor blackColor];
    self.container = container;
    self.contentView = (UIView *)container;

    [self refreshLayers];

    [SFSceneRegistry setScene:scene foreground:YES];
    [SFSceneRegistry startKeepAliveForBundleIdentifier:self.bundleIdentifier];
    [SFSceneRegistry acquireProcessAssertionForBundleIdentifier:self.bundleIdentifier];

    [self startRefreshTimer];

    SFLog(@"%@ 场景已挂载，图层 %lu 个", self.bundleIdentifier,
          (unsigned long)self.layerViews.count);

    if (completion) completion(YES, nil);

    if (self.openedFromForeground) {
        // 刚才是前台拉起来的，挂好之后退回桌面，小窗就是唯一可见的画面
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.55 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [SFSceneRegistry goHomeIfPossible];
        });
    }
}

- (void)startRefreshTimer {
    if (self.refreshTimer) return;

    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
                                                    dispatch_get_main_queue());
    dispatch_source_set_timer(timer, dispatch_walltime(NULL, 0),
                              0.4 * NSEC_PER_SEC, 0.1 * NSEC_PER_SEC);
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(timer, ^{
        [weakSelf refreshLayers];
    });
    dispatch_resume(timer);
    self.refreshTimer = timer;
}

- (void)refreshLayers {
    id scene = self.scene;
    if (!scene || !self.container) return;

    @try {
        if (![scene respondsToSelector:@selector(layerManager)]) return;
        id layerManager = ((id (*)(id, SEL))objc_msgSend)(scene, @selector(layerManager));
        if (![layerManager respondsToSelector:@selector(layers)]) return;

        NSArray *layers = ((id (*)(id, SEL))objc_msgSend)(layerManager, @selector(layers));
        if (![layers isKindOfClass:[NSArray class]]) return;

        NSMutableSet<NSString *> *aliveKeys = [NSMutableSet set];

        for (id layer in layers) {
            NSString *key = SFLayerKey(layer);
            if (key.length == 0) continue;
            [aliveKeys addObject:key];

            if (self.layerViews[key]) continue;

            UIView *hostView = nil;
            if ([self.container respondsToSelector:@selector(_createHostViewForLayer:)]) {
                hostView = ((id (*)(id, SEL, id))objc_msgSend)(self.container,
                                                               @selector(_createHostViewForLayer:),
                                                               layer);
            }
            if (!hostView) {
                Class contextViewCls = NSClassFromString(@"_UIContextLayerHostView");
                if (contextViewCls &&
                    [contextViewCls instancesRespondToSelector:@selector(initWithSceneLayer:)]) {
                    hostView = ((id (*)(id, SEL, id))objc_msgSend)([contextViewCls alloc],
                                                                   @selector(initWithSceneLayer:),
                                                                   layer);
                }
            }
            if (!hostView) continue;

            self.layerViews[key] = hostView;

            BOOL externalEnabled = [SFPreferences boolForKey:@"SFEnableExternalLayerWindow" fallback:YES];

            if (externalEnabled && SFIsExternalLayerHostView(hostView)) {
                // 键盘、相机预览这类外部图层：独立高层级窗口，位置由图层自己决定
                NSString *externalKey = [self.bundleIdentifier stringByAppendingFormat:@".%@", key];
                [[SFExternalLayerWindow sharedInstance] setHostView:hostView forKey:externalKey];
            } else {
                hostView.frame = ((UIView *)self.container).bounds;
                hostView.autoresizingMask =
                    UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                [(UIView *)self.container addSubview:hostView];
            }
        }

        // 清掉已经消失的图层（键盘收起、相机退出等）
        for (NSString *key in self.layerViews.allKeys) {
            if ([aliveKeys containsObject:key]) continue;
            UIView *view = self.layerViews[key];
            if (SFIsExternalLayerHostView(view)) {
                NSString *externalKey = [self.bundleIdentifier stringByAppendingFormat:@".%@", key];
                [[SFExternalLayerWindow sharedInstance] removeHostViewForKey:externalKey];
            }
            [view removeFromSuperview];
            [self.layerViews removeObjectForKey:key];
        }
    } @catch (NSException *e) {
        SFLog(@"同步图层异常: %@", e.reason);
    }
}

#pragma mark - 关闭

- (void)stop {
    [self stopRefreshTimer];
    [SFSceneRegistry stopKeepAliveForBundleIdentifier:self.bundleIdentifier];
    [SFSceneRegistry releaseProcessAssertionForBundleIdentifier:self.bundleIdentifier];

    for (NSString *key in self.layerViews.allKeys) {
        UIView *view = self.layerViews[key];
        if (SFIsExternalLayerHostView(view)) {
            NSString *externalKey = [self.bundleIdentifier stringByAppendingFormat:@".%@", key];
            [[SFExternalLayerWindow sharedInstance] removeHostViewForKey:externalKey];
        }
        [view removeFromSuperview];
    }
    [self.layerViews removeAllObjects];

    [((UIView *)self.container) removeFromSuperview];
    self.container = nil;
    self.contentView = nil;
    self.scene = nil;
    self.started = NO;

    SFLog(@"%@ 小窗场景已释放", self.bundleIdentifier);
}

- (void)stopRefreshTimer {
    if (!self.refreshTimer) return;
    dispatch_source_cancel(self.refreshTimer);
    self.refreshTimer = nil;
}

@end
