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

// 设备方向的「最后已知值」。SpringBoard 的 UI 锁竖屏时 [UIDevice orientation]
// 有时会短暂返回 Unknown，这时候不能当成竖屏，否则小窗方向会跳来跳去。
static UIDeviceOrientation gSFLastKnownOrientation = UIDeviceOrientationPortrait;

void SFNoteDeviceOrientation(UIDeviceOrientation orientation) {
    if (orientation == UIDeviceOrientationLandscapeLeft ||
        orientation == UIDeviceOrientationLandscapeRight ||
        orientation == UIDeviceOrientationPortrait ||
        orientation == UIDeviceOrientationPortraitUpsideDown) {
        gSFLastKnownOrientation = orientation;
    }
}

// 前台 App 场景的界面方向：横屏游戏跑起来时，它的场景设置里一定写着横屏，
// 而 SpringBoard 自己的窗口空间往往还锁在竖屏（这就是以前判断不出横屏的原因）。
static NSInteger SFFrontSceneInterfaceOrientation(void) {
    @try {
        Class workspaceClass = NSClassFromString(@"SBMainWorkspace");
        id workspace = nil;
        SEL sharedSel = NSSelectorFromString(@"sharedInstance");
        if ([workspaceClass respondsToSelector:sharedSel]) {
            workspace = ((id (*)(id, SEL))objc_msgSend)((id)workspaceClass, sharedSel);
        }
        id manager = nil;
        SEL managerSel = NSSelectorFromString(@"sceneManager");
        if ([workspace respondsToSelector:managerSel]) {
            manager = ((id (*)(id, SEL))objc_msgSend)(workspace, managerSel);
        }
        SEL scenesSel = NSSelectorFromString(@"allScenes");
        if (![manager respondsToSelector:scenesSel]) return UIInterfaceOrientationUnknown;
        NSSet *scenes = ((id (*)(id, SEL))objc_msgSend)(manager, scenesSel);

        NSInteger fallback = UIInterfaceOrientationUnknown;
        for (id scene in scenes) {
            @try {
                SEL settingsSel = NSSelectorFromString(@"settings");
                if (![scene respondsToSelector:settingsSel]) continue;
                id settings = ((id (*)(id, SEL))objc_msgSend)(scene, settingsSel);
                if (!settings) continue;

                SEL ioSel = NSSelectorFromString(@"interfaceOrientation");
                if (![settings respondsToSelector:ioSel]) continue;
                NSInteger io = ((NSInteger (*)(id, SEL))objc_msgSend)(settings, ioSel);
                if (io != UIInterfaceOrientationLandscapeLeft &&
                    io != UIInterfaceOrientationLandscapeRight) continue;

                SEL fgSel = NSSelectorFromString(@"isForeground");
                BOOL foreground = [settings respondsToSelector:fgSel]
                    ? ((BOOL (*)(id, SEL))objc_msgSend)(settings, fgSel) : NO;
                if (foreground) return io;
                if (fallback == UIInterfaceOrientationUnknown) fallback = io;
            } @catch (NSException *e) {
            }
        }
        return fallback;
    } @catch (NSException *e) {
        return UIInterfaceOrientationUnknown;
    }
}

// 横屏时把内容转多少度，才能让 App 的「顶部」朝远离用户的宽边（绝不朝灵动岛）：
// 竖屏空间里任一 ±90° 都会让顶部指向左右宽边，不会指向灵动岛；具体左右由场景方向决定。
CGFloat SFContentRotationAngle(void) {
    NSInteger front = SFFrontSceneInterfaceOrientation();
    // UIInterfaceOrientation 与设备方向是反着命名的（界面说是 LandscapeRight，
    // 设备就是向左转），所以这里两个来源用同一套符号。
    if (front == UIInterfaceOrientationLandscapeRight) return M_PI_2;
    if (front == UIInterfaceOrientationLandscapeLeft)  return -M_PI_2;

    UIDeviceOrientation orientation = [UIDevice currentDevice].orientation;
    if (orientation == UIDeviceOrientationUnknown) orientation = gSFLastKnownOrientation;
    if (orientation == UIDeviceOrientationLandscapeLeft)  return M_PI_2;
    if (orientation == UIDeviceOrientationLandscapeRight) return -M_PI_2;

    // 再退一步看 SpringBoard 自己的场景
    if (@available(iOS 13.0, *)) {
        UIWindowScene *scene = SFActiveWindowScene();
        if (scene) {
            UIInterfaceOrientation io = scene.interfaceOrientation;
            if (io == UIInterfaceOrientationLandscapeRight) return M_PI_2;
            if (io == UIInterfaceOrientationLandscapeLeft)  return -M_PI_2;
        }
    }
    return 0.0;
}

NSString *SFWindowOrientationDebugInfo(void) {
    CGRect space = SFScreenBounds();
    return [NSString stringWithFormat:@"场景方向=%ld 设备方向=%ld 角度=%.0f 空间=%.0fx%.0f",
            (long)SFFrontSceneInterfaceOrientation(),
            (long)([UIDevice currentDevice].orientation),
            SFContentRotationAngle() * 180.0 / M_PI,
            space.size.width, space.size.height];
}

BOOL SFDeviceIsLandscape(void) {
    if (SFContentRotationAngle() != 0.0) return YES;
    if (@available(iOS 13.0, *)) {
        UIWindowScene *scene = SFActiveWindowScene();
        if (scene) {
            CGRect bounds = scene.coordinateSpace.bounds;
            if (bounds.size.width > bounds.size.height) return YES;
        }
    }
    return NO;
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

// 小窗只挂在 SpringBoard 自己的窗口场景上：桌面这一层永远和用户看到的一致，
// 不会因为前台是个横屏 App 就把小窗塞进那个被转过的场景里（那就是「卡片躺着 + 一半在屏幕外」的根因）。
UIWindowScene *SFSpringBoardWindowScene(void) {
    UIApplication *app = [UIApplication sharedApplication];

    UIWindow *keyWindow = nil;
    SEL keySelector = NSSelectorFromString(@"_applicationKeyWindow");
    if ([(id)[UIWindow class] respondsToSelector:keySelector]) {
        keyWindow = ((id (*)(id, SEL))objc_msgSend)((id)[UIWindow class], keySelector);
    }

    SEL legacyWindows = NSSelectorFromString(@"windows");
    NSArray *windows = nil;
    if ([app respondsToSelector:legacyWindows]) {
        id result = ((id (*)(id, SEL))objc_msgSend)(app, legacyWindows);
        if ([result isKindOfClass:[NSArray class]]) windows = result;
    }

    if (windows.count) {
        // 桌面那一层的窗口层级最低、而且没隐藏：优先用它所在的场景
        UIWindow *best = nil;
        CGFloat lowest = CGFLOAT_MAX;
        Class floatingCls = NSClassFromString(@"SFFloatingWindow");
        Class handleCls   = NSClassFromString(@"SFEdgeHandleWindow");
        for (id candidate in windows) {
            if (![candidate isKindOfClass:[UIWindow class]]) continue;
            UIWindow *window = (UIWindow *)candidate;
            if (window.hidden || window.alpha < 0.01) continue;
            if (floatingCls && [window isKindOfClass:floatingCls]) continue;
            if (handleCls && [window isKindOfClass:handleCls]) continue;
            if (!window.windowScene) continue;
            if (window.windowLevel < lowest) {
                lowest = window.windowLevel;
                best = window;
            }
        }
        if (best.windowScene) return best.windowScene;
    }

    if (keyWindow.windowScene) return keyWindow.windowScene;
    return SFActiveWindowScene();
}
