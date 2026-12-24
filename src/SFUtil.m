#import "SFUtil.h"
#import <objc/message.h>

UIWindowScene *SFActiveWindowScene(void) {
    UIApplication *app = [UIApplication sharedApplication];
    UIWindowScene *fallback = nil;

    for (UIScene *scene in app.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *windowScene = (UIWindowScene *)scene;
        if (windowScene.activationState == UISceneActivationStateForegroundActive) return windowScene;
        if (!fallback) fallback = windowScene;
    }
    return fallback;
}

UIWindowScene *SFKeyboardWindowScene(void) {
    UIApplication *app = [UIApplication sharedApplication];

    // 1. SpringBoard 的 key window 所在场景 —— 最可靠的一条。
    //    SpringBoard 的窗口没有挂在 connectedScenes 上（那个集合经常是空的），
    //    只有 -_applicationKeyWindow 能拿到真正在屏上的那个窗口。
    UIWindow *applicationKeyWindow = nil;
    SEL keySelector = NSSelectorFromString(@"_applicationKeyWindow");
    if ([(id)[UIWindow class] respondsToSelector:keySelector]) {
        applicationKeyWindow = ((id (*)(id, SEL))objc_msgSend)((id)[UIWindow class], keySelector);
    }
    if (!applicationKeyWindow) {
        SEL legacyKey = NSSelectorFromString(@"keyWindow");
        if ([app respondsToSelector:legacyKey]) {
            applicationKeyWindow = ((id (*)(id, SEL))objc_msgSend)(app, legacyKey);
        }
    }
    if (applicationKeyWindow.windowScene) return applicationKeyWindow.windowScene;

    // 2. 老式 windows 数组里任一有场景的（UIKit 早就标 deprecated，但 SpringBoard 上很管用）
    SEL legacyWindows = NSSelectorFromString(@"windows");
    if ([app respondsToSelector:legacyWindows]) {
        NSArray *legacy = ((id (*)(id, SEL))objc_msgSend)(app, legacyWindows);
        for (id candidate in legacy) {
            if (![candidate isKindOfClass:[UIWindow class]]) continue;
            UIWindowScene *scene = ((UIWindow *)candidate).windowScene;
            if (scene) return scene;
        }
    }

    // 3. connectedScenes 里挑前台 / key
    UIWindowScene *foregroundScene = nil;
    UIWindowScene *keyScene = nil;
    for (UIScene *scene in app.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *windowScene = (UIWindowScene *)scene;
        if (windowScene.activationState == UISceneActivationStateForegroundActive && !foregroundScene) {
            foregroundScene = windowScene;
        }
        for (UIWindow *window in windowScene.windows) {
            if (window.isKeyWindow && !keyScene) keyScene = windowScene;
        }
    }
    return foregroundScene ?: keyScene ?: SFActiveWindowScene();
}

NSUInteger SFSpringBoardWindowCount(void) {
    UIApplication *app = [UIApplication sharedApplication];
    SEL selector = NSSelectorFromString(@"windows");
    if (![app respondsToSelector:selector]) return 0;
    NSArray *windows = ((id (*)(id, SEL))objc_msgSend)(app, selector);
    return [windows isKindOfClass:[NSArray class]] ? windows.count : 0;
}

NSArray<UIWindow *> *SFAllWindows(void) {
    NSMutableArray<UIWindow *> *windows = [NSMutableArray array];
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        [windows addObjectsFromArray:((UIWindowScene *)scene).windows];
    }
    return windows;
}

UIView *SFFixedReferenceView(void) {
    NSArray<UIWindow *> *windows = SFAllWindows();
    UIView *best = nil;
    CGFloat lowestLevel = CGFLOAT_MAX;

    Class floatingCls = NSClassFromString(@"SFFloatingWindow");
    Class handleCls   = NSClassFromString(@"SFEdgeHandleWindow");

    for (UIWindow *window in windows) {
        if (floatingCls && [window isKindOfClass:floatingCls]) continue;
        if (handleCls && [window isKindOfClass:handleCls]) continue;
        if (window.hidden || window.alpha < 0.01) continue;
        if (window.windowLevel < lowestLevel) {
            lowestLevel = window.windowLevel;
            best = window;
        }
    }
    if (!best) best = windows.firstObject;
    return best;
}

CGRect SFScreenBounds(void) {
    UIWindowScene *scene = SFActiveWindowScene();
    if (scene) {
        CGRect bounds = scene.coordinateSpace.bounds;
        if (!CGRectIsEmpty(bounds)) return bounds;
        if (scene.screen) return scene.screen.bounds;
    }
    return [UIScreen mainScreen].bounds;
}

// 前台 App 的界面方向（SpringBoard 私有方法，最权威：横屏游戏跑起来时它一定是横的，
// 而 SpringBoard 自己的窗口空间往往还锁在竖屏）
static UIInterfaceOrientation SFFrontmostAppOrientation(void) {
    UIApplication *application = [UIApplication sharedApplication];
    SEL selector = NSSelectorFromString(@"_frontMostAppInterfaceOrientation");
    if ([application respondsToSelector:selector]) {
        @try {
            NSInteger value = ((NSInteger (*)(id, SEL))objc_msgSend)((id)application, selector);
            if (value >= UIInterfaceOrientationPortrait && value <= UIInterfaceOrientationLandscapeLeft) {
                return (UIInterfaceOrientation)value;
            }
        } @catch (NSException *e) {
        }
    }
    return UIInterfaceOrientationUnknown;
}

BOOL SFDeviceIsLandscape(void) {
    UIInterfaceOrientation front = SFFrontmostAppOrientation();
    if (front == UIInterfaceOrientationLandscapeLeft || front == UIInterfaceOrientationLandscapeRight) return YES;
    if (front == UIInterfaceOrientationPortrait || front == UIInterfaceOrientationPortraitUpsideDown) return NO;

    UIDeviceOrientation o = [UIDevice currentDevice].orientation;
    if (o == UIDeviceOrientationLandscapeLeft || o == UIDeviceOrientationLandscapeRight) return YES;
    if (o == UIDeviceOrientationPortrait || o == UIDeviceOrientationPortraitUpsideDown) return NO;

    // 设备方向未知（刚插上键盘、平放）时退回场景方向
    if (@available(iOS 13.0, *)) {
        UIWindowScene *scene = SFActiveWindowScene();
        if (scene) {
            UIInterfaceOrientation io = scene.interfaceOrientation;
            if (io == UIInterfaceOrientationLandscapeLeft || io == UIInterfaceOrientationLandscapeRight) return YES;
            if (io == UIInterfaceOrientationPortrait || io == UIInterfaceOrientationPortraitUpsideDown) return NO;
        }
    }
    return NO;
}

CGFloat SFContentRotationAngle(void) {
    UIInterfaceOrientation front = SFFrontmostAppOrientation();
    if (front == UIInterfaceOrientationLandscapeLeft)  return -M_PI_2;
    if (front == UIInterfaceOrientationLandscapeRight) return M_PI_2;

    UIDeviceOrientation orientation = [UIDevice currentDevice].orientation;
    // 真机反馈：LandscapeLeft 时给 +90° 是反的，这里取反
    if (orientation == UIDeviceOrientationLandscapeLeft)  return -M_PI_2;
    if (orientation == UIDeviceOrientationLandscapeRight) return M_PI_2;

    // 设备方向未知时退回场景方向
    if (@available(iOS 13.0, *)) {
        UIWindowScene *scene = SFActiveWindowScene();
        if (scene) {
            UIInterfaceOrientation io = scene.interfaceOrientation;
            if (io == UIInterfaceOrientationLandscapeLeft)  return -M_PI_2;
            if (io == UIInterfaceOrientationLandscapeRight) return M_PI_2;
        }
    }
    return 0.0;
}

CGSize SFVirtualScreenSize(void) {
    CGSize screen = SFScreenBounds().size;
    if (screen.width <= 1.0 || screen.height <= 1.0) return screen;
    // 屏幕坐标空间本身已经是横向（真横屏场景）时不再交换，避免翻两次
    BOOL boundsLandscape = screen.width > screen.height;
    if (SFDeviceIsLandscape() && !boundsLandscape) {
        return CGSizeMake(screen.height, screen.width);
    }
    return screen;
}

CGFloat SFTopInset(void) {
    UIView *reference = SFFixedReferenceView();
    if (reference && reference.safeAreaInsets.top > 0) return reference.safeAreaInsets.top;
    return 47.0;
}
