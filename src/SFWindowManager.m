#import "SFWindowManager.h"
#import "SFFloatingWindow.h"
#import "SFEdgeHandleWindow.h"
#import "SFAppPickerViewController.h"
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
@property (nonatomic, strong) UIWindow *pickerWindow;
@property (nonatomic, strong) UIWindow *settingsWindow;
@property (nonatomic, strong) UIWindow *diagnosticsWindow;
@property (nonatomic, strong) NSHashTable<UIView *> *summonViews;
@property (nonatomic, strong) NSMutableArray<UIGestureRecognizer *> *summonGestures;
@property (nonatomic) BOOL started;
@end

@interface SFWindowManager ()
- (void)installSummonGestureOnView:(UIView *)view;
- (void)rebuildSummonGestures;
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
        _summonViews = [NSHashTable weakObjectsHashTable];
        _summonGestures = [NSMutableArray array];
    }
    return self;
}

#pragma mark - 启动

- (void)start {
    if (self.started) return;
    self.started = YES;

    SFLog(@"加载完成，等待 SpringBoard 就绪");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [[SFEdgeHandleWindow sharedHandle] install];

        // 也可以挂在 SpringBoard 主窗口上，桌面任意位置都能唤出
        UIView *reference = SFFixedReferenceView();
        if (reference) [self attachSummonGestureToView:reference];

        __weak typeof(self) weakSelf = self;
        [SFPreferences startObservingChanges:^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            [[SFEdgeHandleWindow sharedHandle] applyPreferences];
            [self rebuildSummonGestures];
            [self restack];
        }];
    });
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

    SFAppPickerViewController *picker = [[SFAppPickerViewController alloc] init];

    UIWindow *window = [[UIWindow alloc] initWithWindowScene:SFActiveWindowScene()];
    if (!window) window = [[UIWindow alloc] initWithFrame:SFScreenBounds()];
    window.frame = SFScreenBounds();
    window.windowLevel = SFWindowLevelPicker;
    window.backgroundColor = [UIColor clearColor];
    window.rootViewController = picker;
    window.hidden = NO;
    window.alpha = 0.0;

    __weak typeof(self) weakSelf = self;
    picker.onSelect = ^(SFAppInfo *info) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self hidePicker];
        // 等选择器淡出后再开窗，避免和动画抢主线程
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)),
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
    window.windowLevel = SFWindowLevelExternalLayer - 100.0;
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
    window.windowLevel = SFWindowLevelExternalLayer - 90.0;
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

- (void)openAppInfo:(SFAppInfo *)info {
    if (info.bundleIdentifier.length == 0) return;

    SFFloatingWindow *existing = self.windows[info.bundleIdentifier];
    if (existing) {
        [existing present];
        [self restack];
        return;
    }

    [[SFDiagnostics shared] rememberProbeBundleIdentifier:info.bundleIdentifier];

    SFFloatingWindow *window = [[SFFloatingWindow alloc] initWithAppInfo:info];
    window.levelOffset = (CGFloat)self.windows.count;

    __weak typeof(self) weakSelf = self;
    window.onClose = ^(SFFloatingWindow *closing) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        NSString *bundleIdentifier = closing.appInfo.bundleIdentifier;
        [self.windows removeObjectForKey:bundleIdentifier];
        [self.openOrder removeObject:bundleIdentifier];
        [self restack];

        if ([SFPreferences boolForKey:@"SFKillAppOnClose" fallback:NO]) {
            [SFSceneRegistry terminateBundleIdentifier:bundleIdentifier];
        }
    };

    window.onOpenNative = ^(SFFloatingWindow *opening) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        NSString *bundleIdentifier = opening.appInfo.bundleIdentifier;
        // 先把小窗收掉（释放图层宿主），再让 App 自己以原生全屏出现
        [self closeFloatingWindowForBundleIdentifier:bundleIdentifier];
        [SFSceneRegistry openNatively:bundleIdentifier];
    };

    self.windows[info.bundleIdentifier] = window;
    [self.openOrder addObject:info.bundleIdentifier];

    [window present];
    [self restack];

    SFLog(@"打开小窗 %@（当前 %lu 个）", info.bundleIdentifier, (unsigned long)self.windows.count);
}

- (void)closeFloatingWindowForBundleIdentifier:(NSString *)bundleIdentifier {
    SFFloatingWindow *window = self.windows[bundleIdentifier];
    if (!window) return;
    [window dismiss];
    [self.windows removeObjectForKey:bundleIdentifier];
    [self.openOrder removeObject:bundleIdentifier];
    [self restack];
}

- (void)closeAllFloatingWindows {
    for (SFFloatingWindow *window in self.windows.allValues) {
        [window dismiss];
    }
    [self.windows removeAllObjects];
    [self.openOrder removeAllObjects];
}

- (UIWindowLevel)stackBaseLevel {
    BOOL high = [SFPreferences boolForKey:@"SFHighWindowLevel" fallback:YES];
    return high ? SFWindowLevelBase : (UIWindowLevel)1000000.0;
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
