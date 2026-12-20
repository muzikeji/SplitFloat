#import "SFWindowManager.h"
#import "SFFloatingWindow.h"
#import "SFEdgeHandleWindow.h"
#import "SFAppPickerViewController.h"
#import "SFUtil.h"
#import "SFConfig.h"

@interface SFWindowManager ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, SFFloatingWindow *> *windows;
@property (nonatomic, strong) NSMutableArray<NSString *> *openOrder;
@property (nonatomic, strong) UIWindow *pickerWindow;
@property (nonatomic, strong) NSHashTable<UIView *> *summonViews;
@property (nonatomic) BOOL started;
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
        if (SFEnableEdgeHandle) {
            [[SFEdgeHandleWindow sharedHandle] install];
        }
        // 也可以挂在 SpringBoard 主窗口上，桌面任意位置都能唤出
        UIView *reference = SFFixedReferenceView();
        if (reference) [self attachSummonGestureToView:reference];
    });
}

- (void)attachSummonGestureToView:(UIView *)view {
    if (!view) return;
    if ([self.summonViews containsObject:view]) return;
    [self.summonViews addObject:view];

    UITapGestureRecognizer *gesture =
        [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleSummonGesture:)];
    gesture.numberOfTapsRequired = SFSummonTapCount;
    gesture.numberOfTouchesRequired = SFSummonTouchCount;
    gesture.cancelsTouchesInView = NO;
    gesture.delegate = self;
    [view addGestureRecognizer:gesture];

    SFLog(@"唤出手势已挂到 %@", NSStringFromClass([view class]));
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
    picker.onDismiss = ^{
        __strong typeof(weakSelf) self = weakSelf;
        [self hidePicker];
    };

    self.pickerWindow = window;
    [UIView animateWithDuration:0.2 animations:^{
        window.alpha = 1.0;
    }];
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

    SFFloatingWindow *window = [[SFFloatingWindow alloc] initWithAppInfo:info];
    window.levelOffset = (CGFloat)self.windows.count;

    __weak typeof(self) weakSelf = self;
    window.onClose = ^(SFFloatingWindow *closing) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self.windows removeObjectForKey:closing.appInfo.bundleIdentifier];
        [self.openOrder removeObject:closing.appInfo.bundleIdentifier];
        [self restack];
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

- (void)restack {
    NSUInteger index = 0;
    for (NSString *bundleIdentifier in self.openOrder) {
        SFFloatingWindow *window = self.windows[bundleIdentifier];
        if (!window) continue;
        window.windowLevel = SFWindowLevelBase + (CGFloat)index * 10.0;
        index++;
    }
}

@end
