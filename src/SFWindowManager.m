#import "SFWindowManager.h"
#import "SFDiagnostics.h"
#import "SFCameraGrant.h"
#import "SFFloatingWindow.h"
#import "SFMinimizedIconWindow.h"
#import "SFEdgeHandleWindow.h"
#import "SFAppPickerViewController.h"
#import "SFAppListProvider.h"
#import "SFSettingsViewController.h"
#import "SFDiagnosticsViewController.h"
#import "SFDiagnostics.h"
#import "SFUtil.h"
#import "SFPreferences.h"
#import "SFSceneRegistry.h"
#import "SFConfig.h"

@interface SFWindowManager ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, SFFloatingWindow *> *windows;
@property (nonatomic, strong) NSMutableArray<NSString *> *openOrder;
@property (nonatomic, strong) NSMutableDictionary<NSString *, SFMinimizedIconWindow *> *minimizedIcons;
@property (nonatomic, strong) UIWindow *pickerWindow;
@property (nonatomic, strong) UIWindow *settingsWindow;
@property (nonatomic, strong) UIWindow *diagnosticsWindow;
@property (nonatomic, strong) NSHashTable<UIView *> *summonViews;
@property (nonatomic, strong) NSMutableArray<UIGestureRecognizer *> *summonGestures;
@property (nonatomic) BOOL started;

// 全局多指点击检测（不依赖任何视图，命令行/手势失效时的兜底）
@property (nonatomic) NSTimeInterval lastSummonTapTime;
@property (nonatomic) CGPoint summonStartCentroid;
@property (nonatomic) NSInteger summonDownCount;
@property (nonatomic) NSInteger summonPeakCount;
@property (nonatomic) CGPoint summonLastCentroid;

// 浮窗触摸路由状态
@property (nonatomic, weak) SFFloatingWindow *swipeTarget;
@property (nonatomic) CGPoint swipeStartPoint;
@property (nonatomic) CGPoint swipeStartLocal;   // 起点在卡片自身坐标系里的位置（横屏时和屏幕坐标不同）
@property (nonatomic) CGPoint swipeLastPoint;
@property (nonatomic) NSTimeInterval swipeLastTime;
@property (nonatomic) BOOL swipeTracking;
@property (nonatomic) BOOL swipeVetoed;
@property (nonatomic) BOOL lastLandscape;
@property (nonatomic) CGFloat lastAngle;
@end

@interface SFWindowManager ()
- (void)installSummonGestureOnView:(UIView *)view;
- (void)rebuildSummonGestures;
- (void)ensureUsableEntryPoint;
- (void)bringWindowToFront:(SFFloatingWindow *)window;
- (UIWindowLevel)stackBaseLevel;
@end

@implementation SFWindowManager

+ (instancetype)sharedInstance {
    static SFWindowManager *manager;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        manager = [[SFWindowManager alloc] init];
    });
    return manager;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _windows = [NSMutableDictionary dictionary];
        _openOrder = [NSMutableArray array];
        _minimizedIcons = [NSMutableDictionary dictionary];
        _summonViews = [NSHashTable weakObjectsHashTable];
        _summonGestures = [NSMutableArray array];
        _lastLandscape = SFDeviceIsLandscape();
        _lastAngle = SFContentRotationAngle();
    }
    return self;
}

#pragma mark - 启动

// lsd 拦到 URL 唤起后：写文件 + 发固定通知名，这里接住并开成小窗。
// 不依赖「这个 App 之前被注册过」，所以第一次唤起的 App 也能浮窗。
static void SFURLTargetCallback(CFNotificationCenterRef center, void *observer,
                                CFNotificationName name, const void *object,
                                CFDictionaryRef userInfo) {
    NSString *path = @"/var/mobile/Library/Caches/MuziSplit-url-target.txt";
    NSString *bundleIdentifier = [NSString stringWithContentsOfFile:path
                                                          encoding:NSUTF8StringEncoding
                                                             error:NULL];
    bundleIdentifier = [bundleIdentifier stringByTrimmingCharactersInSet:
                        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (bundleIdentifier.length == 0) return;
    if (![SFPreferences boolForKey:@"SFURLSchemeFloating" fallback:YES]) {
        SFFileLog(@"URL 唤起（lsd）%@：开关关着，走系统", bundleIdentifier);
        return;
    }
    if ([bundleIdentifier isEqualToString:@"com.apple.springboard"]) return;
    SFFileLog(@"URL 唤起（lsd）%@ → 小窗", bundleIdentifier);
    dispatch_async(dispatch_get_main_queue(), ^{
        [[SFWindowManager sharedInstance] openFloatingForBundleIdentifier:bundleIdentifier];
    });
}

- (void)installURLTargetObserver {
    static BOOL installed = NO;
    if (installed) return;
    installed = YES;
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
                                    SFURLTargetCallback,
                                    CFSTR("com.muzikeji.splitfloat.urltarget"), NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
    SFFileLog(@"URL 唤起监听已装（lsd 通道）");
}

- (void)start {
    NSString *selfBundle = [NSBundle mainBundle].bundleIdentifier;
    if ([selfBundle isEqualToString:@"com.apple.Preferences"]) {
        SFFileLog(@"在设置 App 里被手动 dlopen：dylib 加载正常，跳过 UI");
        return;
    }
    if (self.started) return;
    self.started = YES;

    SFLog(@"加载完成，等待 SpringBoard 就绪");
    [[UIDevice currentDevice] beginGeneratingDeviceOrientationNotifications];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleDeviceOrientationChange:)
                                                 name:UIDeviceOrientationDidChangeNotification
                                               object:nil];
    [self installURLTargetObserver];
    [SFSceneRegistry installCameraHelperHeartbeat];
    [SFSceneRegistry broadcastURLInterceptState];
    // 插件重启时先把牌子清掉，避免上一次的授权残留
    SFCameraGrantSet(nil);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        SFFileLog(@"入口状态：把手=%@ 手势=%@（%@ 指）",
                  [SFPreferences boolForKey:@"SFEnableEdgeHandle" fallback:YES] ? @"开" : @"关",
                  [SFPreferences boolForKey:@"SFEnableSummonGesture" fallback:YES] ? @"开" : @"关",
                  @([SFPreferences integerForKey:@"SFSummonTouchCount" fallback:3]));
        [self ensureUsableEntryPoint];
        [[SFEdgeHandleWindow sharedHandle] install];
        // 加载横幅默认关闭：每次注销都弹「已加载」很烦，只有显式把
        // SFShowLoadBanner 打开时才会闪一下（调试用）。
        if ([SFPreferences boolForKey:@"SFShowLoadBanner" fallback:NO]) {
            [self showLoadBanner];
        }

        // 也可以挂在 SpringBoard 主窗口上，桌面任意位置都能唤出
        UIView *reference = SFFixedReferenceView();
        if (reference) [self attachSummonGestureToView:reference];

        // 兜底巡检：把手没真的显示出来就重挂；端口稳定后自己停下
        __block NSInteger checks = 0;
        dispatch_source_t watchdog =
            dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        dispatch_source_set_timer(watchdog, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC),
                                  2 * NSEC_PER_SEC, NSEC_PER_SEC);
        dispatch_source_set_event_handler(watchdog, ^{
            checks++;
            SFEdgeHandleWindow *handle = [SFEdgeHandleWindow sharedHandle];
            if (![handle isVisibleOnScreen]) {
                SFFileLog(@"巡检：把手不在屏上，重新挂载（第 %ld 次）", (long)checks);
                [handle ensureAttachedToScene];
                [handle install];
            } else if (checks >= 3) {
                dispatch_source_cancel(watchdog);
            }
            if (checks >= 30) dispatch_source_cancel(watchdog);
        });
        dispatch_resume(watchdog);

        __weak typeof(self) weakSelf = self;
        [SFPreferences startObservingChanges:^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            [self ensureUsableEntryPoint];
            [[SFEdgeHandleWindow sharedHandle] applyPreferences];
            [self rebuildSummonGestures];
            [self layoutMinimizedIcons];   // 图标大小改完立刻生效
            [self restack];
        }];
    });
}

#pragma mark - 屏幕方向

// 手机横过来（横屏游戏）时长边在横向：小窗要跟着变横卡片，里面的 App 画面也要按横向尺寸重排，
// 否则卡片还是竖条、App 画面按竖屏渲染，手势坐标也被旋转过的窗口带偏。
- (void)handleDeviceOrientationChange:(NSNotification *)note {
    SFNoteDeviceOrientation([UIDevice currentDevice].orientation);
    UIDeviceOrientation o = [UIDevice currentDevice].orientation;
    if (o == UIDeviceOrientationUnknown ||
        o == UIDeviceOrientationFaceUp ||
        o == UIDeviceOrientationFaceDown) return;

    // 只有「横竖真的变了」或「横屏方向换了边」才重排，
    // 避免拿在手里轻微晃动就把卡片弹回默认位置
    CGFloat angle = SFContentRotationAngle();
    BOOL landscape = (angle != 0.0);
    BOOL flipped = (angle > 0.0) != (self.lastAngle > 0.0);
    if (landscape == self.lastLandscape && !flipped) return;
    self.lastLandscape = landscape;
    self.lastAngle = angle;

    // 小窗里的 App 也要跟着转，否则画面还是竖屏排版，塞进横卡里就被拉伸
    [SFSceneRegistry pinAllHostedScenesToContentOrientation];

    SFFileLog(@"设备方向变化：%ld 横屏=%@ virtual=%.0fx%.0f",
              (long)o, SFDeviceIsLandscape() ? @"是" : @"否",
              SFVirtualScreenSize().width, SFVirtualScreenSize().height);

    for (NSString *bundleIdentifier in [self.openOrder copy]) {
        SFFloatingWindow *window = self.windows[bundleIdentifier];
        if (!window) continue;
        [window relayoutForScreenRotation];
    }
    [[SFEdgeHandleWindow sharedHandle] applyPreferences];

    // App 自己也会在方向变化后按自己的 supportedInterfaceOrientations 改回去，
    // 稍后再兜一次，保证横屏画面是横的
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [SFSceneRegistry pinAllHostedScenesToContentOrientation];
        for (NSString *bundleIdentifier in [self.openOrder copy]) {
            SFFloatingWindow *window = self.windows[bundleIdentifier];
            if (window) [window relayoutForScreenRotation];
        }
    });
}

// 加载成功横幅：只要 dylib 被 SpringBoard 加载，就会在桌面顶部闪一下。
// 用户不需要看日志也能判断「插件到底有没有跑起来」。
- (void)showLoadBanner {
    CGRect screen = SFScreenBounds();
    CGFloat width = MIN(screen.size.width - 48.0, 360.0);
    CGFloat height = 40.0;

    UIWindow *banner = nil;
    UIWindowScene *scene = SFActiveWindowScene();
    if (scene) {
        banner = [[UIWindow alloc] initWithWindowScene:scene];
    } else {
        banner = [[UIWindow alloc] initWithFrame:CGRectMake(0, 0, width, height)];
    }
    banner.windowLevel = UIWindowLevelAlert + 800;
    banner.backgroundColor = [UIColor clearColor];
    banner.rootViewController = [[UIViewController alloc] init];
    banner.rootViewController.view.backgroundColor = [UIColor clearColor];

    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, width, height)];
    label.text = @"MuziSplit 已加载 · 右缘把手可唤出";
    label.textColor = [UIColor whiteColor];
    label.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    label.textAlignment = NSTextAlignmentCenter;
    label.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.78];
    label.layer.cornerRadius = height / 2.0;
    label.layer.masksToBounds = YES;
    label.frame = CGRectMake(0, 0, width, height);

    banner.rootViewController.view.frame = CGRectMake(0, 0, width, height);
    [banner.rootViewController.view addSubview:label];
    banner.frame = CGRectMake((screen.size.width - width) / 2.0,
                              screen.size.height - height - 96.0,
                              width,
                              height);
    banner.hidden = NO;
    banner.alpha = 1.0;

    SFFileLog(@"显示加载横幅");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [UIView animateWithDuration:0.35 animations:^{
            banner.alpha = 0.0;
        } completion:^(BOOL finished) {
            banner.hidden = YES;
            banner.rootViewController = nil;
        }];
    });
}

- (void)ensureHandleVisible {
    SFEdgeHandleWindow *handle = [SFEdgeHandleWindow sharedHandle];
    if ([handle isVisibleOnScreen]) return;
    [handle ensureAttachedToScene];
    [handle install];
    SFFileLog(@"ensureHandleVisible 补挂把手");
}

- (void)attachSummonGestureToView:(UIView *)view {
    if (!view) return;
    if (![SFPreferences boolForKey:@"SFEnableSummonGesture" fallback:YES]) return;
    if ([self.summonViews containsObject:view]) return;
    [self.summonViews addObject:view];
    [self installSummonGestureOnView:view];
}

- (void)installSummonGestureOnView:(UIView *)view {
    NSInteger touches = [SFPreferences integerForKey:@"SFSummonTouchCount"
                                            fallback:(NSInteger)SFSummonTouchCount];

    UITapGestureRecognizer *gesture =
        [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleSummonGesture:)];
    gesture.numberOfTapsRequired = SFSummonTapCount;
    gesture.numberOfTouchesRequired = MAX(2, MIN(touches, 5));
    gesture.cancelsTouchesInView = NO;
    gesture.delegate = self;
    [view addGestureRecognizer:gesture];
    [self.summonGestures addObject:gesture];

    SFLog(@"唤出手势已挂到 %@（%ld 指双击）", NSStringFromClass([view class]), (long)gesture.numberOfTouchesRequired);
}

- (void)rebuildSummonGestures {
    for (UIGestureRecognizer *gesture in self.summonGestures) {
        [gesture.view removeGestureRecognizer:gesture];
    }
    [self.summonGestures removeAllObjects];

    if (![SFPreferences boolForKey:@"SFEnableSummonGesture" fallback:YES]) return;

    for (UIView *view in self.summonViews.allObjects) {
        [self installSummonGestureOnView:view];
    }
}

#pragma mark - 全局多指点击检测

// 挂在 UIApplication sendEvent: 上，即使桌面视图被重建、手势被系统吞掉也能用
#pragma mark - 浮窗全局触摸路由

// 卡片里的 App 画面由 App 自己的 window 承接触摸，挂在卡片上的手势/ sendEvent 都收不到，
// 所以「按下即置顶」和「底部上划关闭」统一放到 UIApplication sendEvent: 里做，这里一定能看到。
- (SFFloatingWindow *)floatingWindowAtScreenPoint:(CGPoint)screenPoint {
    SFFloatingWindow *best = nil;
    for (NSString *bundleIdentifier in self.openOrder) {
        SFFloatingWindow *window = self.windows[bundleIdentifier];
        if (!window || window.hidden || window.minimized) continue;
        if (window.alpha < 0.2) continue;
        CGPoint point = [window convertPoint:screenPoint fromCoordinateSpace:window.screen.coordinateSpace];
        if (point.x < 0 || point.y < 0) continue;
        if (point.x > window.bounds.size.width || point.y > window.bounds.size.height) continue;
        if (!best || window.windowLevel >= best.windowLevel) best = window;
    }
    return best;
}

// 触摸点在屏幕坐标系里的位置：手指还没绑到窗口时 locationInView:nil 就是屏幕坐标，
// 已经绑到窗口时要再换算一次，否则多个小窗的位置会全算错。
- (CGPoint)screenPointForTouch:(UITouch *)touch {
    CGPoint point = [touch locationInView:nil];
    UIWindow *window = touch.window;
    if (window && window.screen) {
        return [window convertPoint:point toCoordinateSpace:window.screen.coordinateSpace];
    }
    return point;
}

- (void)handleFloatingTouchEvent:(UIEvent *)event {
    if (event.type != UIEventTypeTouches) return;
    if (self.windows.count == 0) return;

    for (UITouch *touch in [event allTouches]) {
        CGPoint point = [self screenPointForTouch:touch];

        switch (touch.phase) {
            case UITouchPhaseBegan: {
                SFFloatingWindow *hit = [self floatingWindowAtScreenPoint:point];
                if (!hit) break;

                // 1) 任意位置按下 → 立刻到最上层（这里在事件分发之前，改层级不会打断 App 手势）
                [self bringWindowToFront:hit];

                // 2) 起点在卡片底部热区、且不在右下角缩放手柄上 → 可能是上划关闭
                //    用卡片自身坐标系：手机横过来时卡片转过 90°，屏幕坐标里的「下」并不是卡片的下
                CGPoint local = [hit logicalPointForScreenPoint:point];
                CGFloat height = hit.cardLogicalSize.height;
                CGFloat width = hit.cardLogicalSize.width;
                CGFloat zone = MAX(72.0, MIN(height * 0.45, 110.0));
                BOOL inCorner = (local.x > width - 76.0) && (local.y > height - 76.0);
                if (local.y >= height - zone && !inCorner) {
                    self.swipeTarget = hit;
                    self.swipeStartLocal = local;
                    self.swipeStartPoint = point;
                    self.swipeLastPoint = point;
                    self.swipeLastTime = [NSDate timeIntervalSinceReferenceDate];
                    self.swipeTracking = YES;
                    self.swipeVetoed = NO;
                }
                break;
            }

            case UITouchPhaseMoved: {
                if (!self.swipeTracking) break;
                SFFloatingWindow *window = self.swipeTarget;
                if (!window || window.hidden) { self.swipeTracking = NO; self.swipeTarget = nil; break; }

                CGPoint local = [window logicalPointForScreenPoint:point];
                CGFloat dy = local.y - self.swipeStartLocal.y;
                CGFloat dx = local.x - self.swipeStartLocal.x;

                if (!self.swipeVetoed) {
                    // 先留 12pt 死区：刚按下时的几像素抖动不能当成「方向不对」
                    if (hypot(dx, dy) < 12.0) break;
                    // 方向不对（往下、或者明显是横划）立刻放弃，别抢 App 自己的滚动
                    if (dy > -6.0 || fabs(dy) < fabs(dx) * 1.2) {
                        self.swipeVetoed = YES;
                        [window swipeRestoreAnimated];
                    } else {
                        [window swipeUpdateWithOffset:dy];
                        // 3) 往上拖超过卡片高度一半 → 直接关，不用等松手
                        if (-dy >= window.cardLogicalSize.height * 0.5) {
                            self.swipeTracking = NO;
                            self.swipeTarget = nil;
                            [window swipeCloseFromCurrentOffset];
                            break;
                        }
                    }
                }
                self.swipeLastPoint = point;
                self.swipeLastTime = [NSDate timeIntervalSinceReferenceDate];
                break;
            }

            case UITouchPhaseEnded:
            case UITouchPhaseCancelled: {
                if (!self.swipeTracking) break;
                SFFloatingWindow *window = self.swipeTarget;
                self.swipeTracking = NO;
                self.swipeTarget = nil;
                if (!window) break;

                // 和 Moved 一样用卡片自身坐标，别在这里换回屏幕坐标（否则判定和速度会错）
                CGPoint local = [window logicalPointForScreenPoint:point];
                CGPoint lastLocal = [window logicalPointForScreenPoint:self.swipeLastPoint];
                CGFloat dy = local.y - self.swipeStartLocal.y;
                NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
                CGFloat dt = MAX(0.008, now - self.swipeLastTime);
                CGFloat velocity = (local.y - lastLocal.y) / dt;
                [window swipeFinishWithOffset:dy velocity:velocity];
                break;
            }

            default:
                break;
        }
    }
}

- (void)handleGlobalEvent:(UIEvent *)event {
    if (event.type != UIEventTypeTouches) return;
    if (![SFPreferences boolForKey:@"SFEnableSummonGesture" fallback:YES]) return;

    NSInteger fingers = [SFPreferences integerForKey:@"SFSummonTouchCount"
                                            fallback:(NSInteger)SFSummonTouchCount];
    fingers = MAX(2, MIN(fingers, 5));

    NSInteger down = 0;
    CGPoint centroid = CGPointZero;
    for (UITouch *touch in [event allTouches]) {
        switch (touch.phase) {
            case UITouchPhaseBegan:
            case UITouchPhaseMoved:
            case UITouchPhaseStationary: {
                CGPoint point = [touch locationInView:nil];
                centroid.x += point.x;
                centroid.y += point.y;
                down++;
                break;
            }
            default:
                break;
        }
    }

    if (down > 0) {
        centroid.x /= down;
        centroid.y /= down;

        if (self.summonDownCount == 0) {
            // 一组手指刚按下
            self.summonStartCentroid = centroid;
            self.summonPeakCount = 0;
        }
        if (down > self.summonPeakCount) self.summonPeakCount = down;
        self.summonDownCount = down;
        self.summonLastCentroid = centroid;
        return;
    }

    // 全部抬起：判断这一组是不是「原地多指点击」
    if (self.summonDownCount == 0) return;
    NSInteger peak = self.summonPeakCount;
    CGPoint endPoint = (centroid.x == 0 && centroid.y == 0) ? self.summonLastCentroid : centroid;
    CGFloat moved = hypot(endPoint.x - self.summonStartCentroid.x,
                          endPoint.y - self.summonStartCentroid.y);
    self.summonDownCount = 0;
    self.summonPeakCount = 0;

    if (peak != fingers || moved > 40.0) {
        self.lastSummonTapTime = 0;
        return;
    }

    NSTimeInterval now = CACurrentMediaTime();
    if (self.lastSummonTapTime > 0 && (now - self.lastSummonTapTime) < 0.6) {
        self.lastSummonTapTime = 0;
        SFLog(@"全局手势唤出（%ld 指双击）", (long)fingers);
        SFFileLog(@"全局手势命中：%ld 指双击", (long)fingers);
        [self summonAppPicker];
    } else {
        self.lastSummonTapTime = now;
    }
}

- (void)ensureUsableEntryPoint {
    BOOL handle = [SFPreferences boolForKey:@"SFEnableEdgeHandle" fallback:YES];
    BOOL gesture = [SFPreferences boolForKey:@"SFEnableSummonGesture" fallback:YES];
    if (!handle && !gesture) {
        SFLog(@"两个入口都关了，把手退化为小点保留入口");
        SFFileLog(@"两个入口都关了：把手退化为 4pt 小点，仍可点击");
    }
    [[SFEdgeHandleWindow sharedHandle] applyPreferences];
}

- (void)handleSummonGesture:(UITapGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateRecognized) {
        [self summonAppPicker];
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}

#pragma mark - 选择器

- (void)summonAppPicker {
    if (self.pickerWindow && !self.pickerWindow.hidden) {
        [self.pickerWindow makeKeyAndVisible];
        return;
    }

    // 选择器一出来就先把最近用过的两个 App 预热掉（后台队列，不会卡住选择器弹出）
    NSArray<NSString *> *recents = [SFAppListProvider recentBundleIdentifiers];
    NSUInteger warmCount = MIN(recents.count, 2);
    for (NSUInteger index = 0; index < warmCount; index++) {
        [SFSceneRegistry prewarmBundleIdentifier:recents[index]];
    }

    SFAppPickerViewController *picker = [[SFAppPickerViewController alloc] init];

    // 面板要系统键盘，必须挂在「前台且 key」的场景上；随便一个场景会出现
    // 输入框成了 first responder 但键盘永远不来的情况。
    UIWindowScene *pickerScene = SFKeyboardWindowScene();
    SFFileLog(@"面板场景 = %@ state=%ld windows=%lu scenes=%lu",
              pickerScene ? NSStringFromClass([pickerScene class]) : @"无（退化成老式窗口）",
              (long)(pickerScene ? pickerScene.activationState : -1),
              (unsigned long)SFSpringBoardWindowCount(),
              (unsigned long)[UIApplication sharedApplication].connectedScenes.count);
    if (!pickerScene) SFFileLog(@"⚠️ 拿不到窗口场景：系统键盘一定起不来");
    UIWindow *window = pickerScene ? [[UIWindow alloc] initWithWindowScene:pickerScene] : nil;
    if (!window) window = [[UIWindow alloc] initWithFrame:SFScreenBounds()];
    window.frame = SFScreenBounds();
    window.windowLevel = SFWindowLevelPicker;
    window.backgroundColor = [UIColor clearColor];
    window.rootViewController = picker;
    // makeKeyAndVisible 不能省：系统键盘只认当前 key window 所在的 scene，
    // 不 makeKey 的话输入框永远等不到键盘。
    [window makeKeyAndVisible];
    window.alpha = 0.0;

    __weak typeof(self) weakSelf = self;
    picker.onSelect = ^(SFAppInfo *info) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self hidePicker];
        // 等选择器淡出后再开窗，避免和动画抢主线程
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.02 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [self openAppInfo:info];
        });
    };
    picker.onOpenSettings = ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self hidePicker];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [self presentSettings];
        });
    };

    picker.onOpenDiagnostics = ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self hidePicker];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [self presentDiagnostics];
        });
    };

    picker.onDismiss = ^{
        __strong typeof(weakSelf) self = weakSelf;
        [self hidePicker];
    };

    self.pickerWindow = window;
    [UIView animateWithDuration:0.2 animations:^{
        window.alpha = 1.0;
    }];
}

#pragma mark - 设置面板

- (void)presentSettings {
    if (self.settingsWindow && !self.settingsWindow.hidden) {
        [self.settingsWindow makeKeyAndVisible];
        return;
    }

    SFSettingsViewController *settings = [[SFSettingsViewController alloc] init];

    UIWindowScene *scene = SFActiveWindowScene();
    UIWindow *window = scene ? [[UIWindow alloc] initWithWindowScene:scene]
                             : [[UIWindow alloc] initWithFrame:SFScreenBounds()];
    window.frame = SFScreenBounds();
    window.windowLevel = SFWindowLevelPicker - 10.0;
    window.backgroundColor = [UIColor clearColor];
    window.rootViewController = settings;
    window.hidden = NO;
    window.alpha = 0.0;

    __weak typeof(self) weakSelf = self;
    settings.onDismiss = ^{
        __strong typeof(weakSelf) self = weakSelf;
        [self hideSettings];
    };

    self.settingsWindow = window;
    [UIView animateWithDuration:0.2 animations:^{
        window.alpha = 1.0;
    }];
}

- (void)presentDiagnostics {
    if (self.diagnosticsWindow && !self.diagnosticsWindow.hidden) {
        [self.diagnosticsWindow makeKeyAndVisible];
        return;
    }

    SFDiagnosticsViewController *vc = [[SFDiagnosticsViewController alloc] init];
    vc.bundleIdentifier = [[SFDiagnostics shared] probeLastBundleIdentifier];

    UIWindowScene *scene = SFActiveWindowScene();
    UIWindow *window = scene ? [[UIWindow alloc] initWithWindowScene:scene]
                             : [[UIWindow alloc] initWithFrame:SFScreenBounds()];
    window.frame = SFScreenBounds();
    window.windowLevel = SFWindowLevelPicker - 5.0;
    window.backgroundColor = [UIColor clearColor];
    window.rootViewController = vc;
    window.hidden = NO;

    __weak typeof(self) weakSelf = self;
    vc.onDismiss = ^{
        __strong typeof(weakSelf) self = weakSelf;
        UIWindow *w = self.diagnosticsWindow;
        self.diagnosticsWindow = nil;
        w.hidden = YES;
        w.rootViewController = nil;
    };

    self.diagnosticsWindow = window;
}

- (void)hideSettings {
    UIWindow *window = self.settingsWindow;
    if (!window) return;
    self.settingsWindow = nil;

    [UIView animateWithDuration:0.18 animations:^{
        window.alpha = 0.0;
    } completion:^(BOOL finished) {
        window.hidden = YES;
        window.rootViewController = nil;
        @try {
            window.windowScene = nil;
        } @catch (NSException *e) {
            // 忽略
        }
    }];

    // 设置改完立刻回到插件状态
    [[SFEdgeHandleWindow sharedHandle] applyPreferences];
    [self rebuildSummonGestures];
    [self restack];
}

- (void)hidePicker {
    UIWindow *window = self.pickerWindow;
    if (!window) return;
    self.pickerWindow = nil;

    [UIView animateWithDuration:0.18 animations:^{
        window.alpha = 0.0;
    } completion:^(BOOL finished) {
        window.hidden = YES;
        window.rootViewController = nil;
        @try {
            window.windowScene = nil;
        } @catch (NSException *e) {
            // 忽略
        }
    }];
}

#pragma mark - 小窗

- (NSInteger)maxWindows {
    NSInteger value = [SFPreferences integerForKey:@"SFMaxWindows" fallback:5];
    if (value < 1) value = 5;
    return MIN(value, 8);
}

- (void)openAppInfo:(SFAppInfo *)info {
    if (info.bundleIdentifier.length == 0) return;
    NSString *bundleIdentifier = info.bundleIdentifier;

    SFFloatingWindow *existing = self.windows[bundleIdentifier];
    if (existing) {
        if (self.minimizedIcons[bundleIdentifier]) [self restoreWindowForBundleIdentifier:bundleIdentifier];
        [existing present];
        [self restack];
        return;
    }

    // 超过上限就先关掉最早打开的那个，保证新窗口总能开出来
    NSInteger maxWindows = [self maxWindows];
    while (self.openOrder.count >= (NSUInteger)maxWindows) {
        NSString *oldest = self.openOrder.firstObject;
        if (oldest.length == 0) break;
        SFFileLog(@"超出上限 %ld，收起最早的小窗 %@", (long)maxWindows, oldest);
        [self closeFloatingWindowForBundleIdentifier:oldest];
    }

    [[SFDiagnostics shared] rememberProbeBundleIdentifier:bundleIdentifier];

    SFFloatingWindow *window = [[SFFloatingWindow alloc] initWithAppInfo:info];
    window.levelOffset = (CGFloat)self.openOrder.count;

    __weak typeof(self) weakSelf = self;
    window.onClose = ^(SFFloatingWindow *closing) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        NSString *identifier = closing.appInfo.bundleIdentifier;
        [self.windows removeObjectForKey:identifier];
        [self.openOrder removeObject:identifier];
        [self removeMinimizedIconForBundleIdentifier:identifier];
        [self restack];
        [self refreshCameraGrant];
        if ([SFPreferences boolForKey:@"SFKillAppOnClose" fallback:NO]) {
            [SFSceneRegistry terminateBundleIdentifier:identifier];
        }
    };

    window.onOpenNative = ^(SFFloatingWindow *opening) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        NSString *identifier = opening.appInfo.bundleIdentifier;
        // 放大提速：先收小窗（presenter 立刻释放，系统不用为同一个场景做两次呈现），
        // 拉起放后台（同步 XPC），App 自己的放大动画马上接上，不再有 0.45s 的空等。
        SFFileLog(@"放大 %@：立即收小窗 + 后台切原生全屏", identifier);
        [self closeFloatingWindowForBundleIdentifier:identifier];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            [SFSceneRegistry openNatively:identifier];
        });
    };

    window.onRequestRaise = ^(SFFloatingWindow *touched) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self bringWindowToFront:touched];
    };

    window.onMinimize = ^(SFFloatingWindow *minimizing) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self minimizeWindow:minimizing];
    };

    self.windows[bundleIdentifier] = window;
    [self.openOrder addObject:bundleIdentifier];

    [window present];
    [self restack];
    [self refreshCameraGrant];

    SFLog(@"打开小窗 %@（当前 %lu 个）", bundleIdentifier, (unsigned long)self.windows.count);
}

- (void)expandToNativeForBundleIdentifier:(NSString *)bundleIdentifier {
    if (bundleIdentifier.length == 0) return;
    SFFloatingWindow *window = self.windows[bundleIdentifier];
    if (!window) {
        // 已经不在了，直接后台拉起来就好
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            [SFSceneRegistry openNatively:bundleIdentifier];
        });
        return;
    }
    SFFileLog(@"相机需要全屏：%@ 自动切回原生", bundleIdentifier);
    NSString *identifier = bundleIdentifier;
    [self closeFloatingWindowForBundleIdentifier:identifier];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [SFSceneRegistry openNatively:identifier];
    });
}

#pragma mark - 缩小到角落图标

- (void)minimizeWindow:(SFFloatingWindow *)window {
    NSString *bundleIdentifier = window.appInfo.bundleIdentifier;
    if (bundleIdentifier.length == 0) return;

    [window hideForMinimize];
    if (self.minimizedIcons[bundleIdentifier]) return;

    SFMinimizedIconWindow *icon = [[SFMinimizedIconWindow alloc] initWithAppInfo:window.appInfo];
    __weak typeof(self) weakSelf = self;
    icon.onTap = ^(SFMinimizedIconWindow *tapped) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self restoreWindowForBundleIdentifier:tapped.appInfo.bundleIdentifier];
    };
    icon.onLongPress = ^(SFMinimizedIconWindow *pressed) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        SFFileLog(@"长按缩小图标：关掉 %@", pressed.appInfo.bundleIdentifier);
        [self closeFloatingWindowForBundleIdentifier:pressed.appInfo.bundleIdentifier];
    };
    self.minimizedIcons[bundleIdentifier] = icon;
    [icon present];
    [self layoutMinimizedIcons];
    [self refreshCameraGrant];
    SFLog(@"%@ 已缩成角落图标", bundleIdentifier);
}

- (void)restoreWindowForBundleIdentifier:(NSString *)bundleIdentifier {
    if (bundleIdentifier.length == 0) return;
    SFFloatingWindow *window = self.windows[bundleIdentifier];
    SFMinimizedIconWindow *icon = self.minimizedIcons[bundleIdentifier];
    if (icon) {
        [icon remove];
        [self.minimizedIcons removeObjectForKey:bundleIdentifier];
        [self layoutMinimizedIcons];
    }
    if (!window) return;
    [window showFromMinimize];
    [self restack];
    [self refreshCameraGrant];
}

- (void)removeMinimizedIconForBundleIdentifier:(NSString *)bundleIdentifier {
    SFMinimizedIconWindow *icon = self.minimizedIcons[bundleIdentifier];
    if (!icon) return;
    [icon remove];
    [self.minimizedIcons removeObjectForKey:bundleIdentifier];
    [self layoutMinimizedIcons];
}

- (NSArray<SFMinimizedIconWindow *> *)autoHiddenIcons {
    NSMutableArray *hidden = [NSMutableArray array];
    for (NSString *bundleIdentifier in self.openOrder) {
        SFMinimizedIconWindow *icon = self.minimizedIcons[bundleIdentifier];
        if (icon && icon.collapsed) [hidden addObject:icon];
    }
    return hidden;
}

- (void)layoutMinimizedIcons {
    BOOL alignRight = [SFPreferences boolForKey:@"SFMinimizeTopRight" fallback:YES];
    NSUInteger slot = 0;
    for (NSString *bundleIdentifier in self.openOrder) {
        SFMinimizedIconWindow *icon = self.minimizedIcons[bundleIdentifier];
        if (!icon) continue;
        icon.slot = slot++;
        icon.alignRight = alignRight;
        [icon layoutInSlot];
    }
}

- (void)openFloatingForBundleIdentifier:(NSString *)bundleIdentifier {
    if (bundleIdentifier.length == 0) return;
    SFAppInfo *info = [[SFAppInfo alloc] init];
    info.bundleIdentifier = bundleIdentifier;
    info.displayName = nil;
    info.icon = [SFAppInfo iconForBundleIdentifier:bundleIdentifier];
    SFFileLog(@"图标菜单：悬浮启动 %@", bundleIdentifier);
    [self openAppInfo:info];
}

- (void)closeFloatingWindowForBundleIdentifier:(NSString *)bundleIdentifier {
    [self removeMinimizedIconForBundleIdentifier:bundleIdentifier];
    SFFloatingWindow *window = self.windows[bundleIdentifier];
    if (!window) return;
    [window dismiss];
    [self.windows removeObjectForKey:bundleIdentifier];
    [self.openOrder removeObject:bundleIdentifier];
    [self restack];
    [self refreshCameraGrant];
}

- (void)closeAllFloatingWindows {
    for (SFFloatingWindow *window in self.windows.allValues) {
        [window dismiss];
    }
    for (SFMinimizedIconWindow *icon in self.minimizedIcons.allValues) {
        [icon remove];
    }
    [self.minimizedIcons removeAllObjects];
    [self.windows removeAllObjects];
    [self.openOrder removeAllObjects];
    [self refreshCameraGrant];
}

- (UIWindowLevel)stackBaseLevel {
    BOOL high = [SFPreferences boolForKey:@"SFHighWindowLevel" fallback:NO];
    return high ? SFWindowLevelAggressive : SFWindowLevelBase;
}

// 点谁谁到最上层：把它的顺序挪到最后，再统一按顺序发层级。
// 这样 z 序和 openOrder 始终一致，不会出现「点了一下又沉下去」。
- (void)bringWindowToFront:(SFFloatingWindow *)window {
    if (!window) return;
    NSString *bundleIdentifier = window.appInfo.bundleIdentifier;
    if (bundleIdentifier.length == 0) return;

    BOOL alreadyTop = [self.openOrder.lastObject isEqualToString:bundleIdentifier];
    if (!alreadyTop) {
        [self.openOrder removeObject:bundleIdentifier];
        [self.openOrder addObject:bundleIdentifier];
    }
    // 即使已经在 openOrder 末尾也照着重排一次：窗口自己 becomeKeyWindow 时会把
    // windowLevel 往上顶（highest+1），不重排就会和 openOrder 脱节，出现「点了不动」。
    [self restack];
    [self refreshCameraGrant];

    if (!alreadyTop) {
        // 缩小图标也要跟着换个槽位，视觉顺序才和 z 序一致
        [self layoutMinimizedIcons];
    }
}

- (void)refreshCameraGrant {
    // 相机守护进程只肯给「一个」App 开后门，所以选最上层、没被缩成图标的那个：
    // 用户看得见谁，就等于谁在用相机。
    NSString *target = nil;
    for (NSString *bundleIdentifier in [self.openOrder reverseObjectEnumerator]) {
        SFFloatingWindow *window = self.windows[bundleIdentifier];
        if (!window) continue;
        if (window.minimized) continue;
        if (self.minimizedIcons[bundleIdentifier]) continue;
        target = bundleIdentifier;
        break;
    }

    SFCameraGrantSet(target);
    SFFileLog(@"相机前台授权 -> %@", target ?: @"（无）");
}

- (void)restack {
    UIWindowLevel base = [self stackBaseLevel];
    NSUInteger index = 0;
    for (NSString *bundleIdentifier in self.openOrder) {
        SFFloatingWindow *window = self.windows[bundleIdentifier];
        if (!window) continue;
        window.windowLevel = base + (CGFloat)index * 10.0;
        index++;
    }
}

@end
