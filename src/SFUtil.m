#import "SFUtil.h"
#import "SFDiagnostics.h"
#import "SFPreferences.h"
#import <objc/message.h>
#import <objc/runtime.h>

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

// 前台 App 场景设置里的界面方向（最后兜底）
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
                if (io < UIInterfaceOrientationPortrait || io > UIInterfaceOrientationLandscapeLeft) continue;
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

// 前台 App 的界面方向（MUPill 验证过的取法）：
// 1) UIApplication 私有 _frontMostAppOrientation —— 直接就是前台 App 的方向，
//    不依赖 SpringBoard 自己的场景/状态栏（那两样在 SpringBoard 里恒报竖屏）；
// 2) 退回 statusBarOrientation；
// 3) 再退回前台场景设置里的 interfaceOrientation。
UIInterfaceOrientation SFAppInterfaceOrientation(void) {
    UIApplication *application = [UIApplication sharedApplication];
    NSArray<NSString *> *selectors = @[@"_frontMostAppOrientation", @"statusBarOrientation"];
    for (NSString *name in selectors) {
        SEL selector = NSSelectorFromString(name);
        if (![application respondsToSelector:selector]) continue;
        @try {
            NSInteger value = ((NSInteger (*)(id, SEL))objc_msgSend)((id)application, selector);
            if (value >= UIInterfaceOrientationPortrait && value <= UIInterfaceOrientationLandscapeLeft) {
                return (UIInterfaceOrientation)value;
            }
        } @catch (NSException *e) {
        }
    }

    NSInteger front = SFFrontSceneInterfaceOrientation();
    if (front != UIInterfaceOrientationUnknown) return (UIInterfaceOrientation)front;

    UIDeviceOrientation cached = gSFLastKnownOrientation;
    if (cached == UIDeviceOrientationLandscapeLeft)  return UIInterfaceOrientationLandscapeRight;
    if (cached == UIDeviceOrientationLandscapeRight) return UIInterfaceOrientationLandscapeLeft;
    return UIInterfaceOrientationPortrait;
}

// 关掉承载窗口的系统自动旋转（MUPill 同一套做法）。窗口坐标空间保持不变，
// 小窗就不会跟着重力转；要「横着显示」由内容层自己转，角度可精确推导。
void SFDisableWindowAutorotate(UIWindow *window) {
    if (!window) return;

    // 只在主队列的下一次循环里调用一次：窗口此时已经建好并且即将/已经显示，
    // 和 MUPill 的调用时机一致（rootViewController 已就位、窗口已 w.hidden = NO），
    // 绝不在 -init 里同步打这个私有方法，否则窗口可能整个不显示。
    static char kSFAutorotateFlagKey;
    if (objc_getAssociatedObject(window, &kSFAutorotateFlagKey)) return;
    objc_setAssociatedObject(window, &kSFAutorotateFlagKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    UIWindow *target = window;
    dispatch_async(dispatch_get_main_queue(), ^{
        // 默认关：这个私有方法在真机上疑似会让窗口/SpringBoard 出问题，
        // 只有设置里显式勾上「锁定窗口不跟随旋转」才调，便于对比排错。
        if (![SFPreferences boolForKey:@"SFLockWindowRotation" fallback:NO]) {
            SFFileLog(@"关自动旋转：开关未打开，跳过 %@", NSStringFromClass([target class]));
            return;
        }
        SEL selector = NSSelectorFromString(@"setAutorotates:forceUpdateInterfaceOrientation:");
        if (![target respondsToSelector:selector]) {
            SFFileLog(@"关自动旋转：%@ 没有 setAutorotates，跳过", NSStringFromClass([target class]));
            return;
        }
        if (!target.windowScene) {
            SFFileLog(@"关自动旋转：%@ 还没有 windowScene，跳过", NSStringFromClass([target class]));
            return;
        }
        @try {
            ((void (*)(id, SEL, BOOL, BOOL))objc_msgSend)(target, selector, NO, YES);
            SFFileLog(@"关自动旋转成功：%@ level=%.0f", NSStringFromClass([target class]), target.windowLevel);
        } @catch (NSException *e) {
            SFFileLog(@"关自动旋转异常：%@", e.reason);
        }
    });
}

// 内容要转的角度：只由「手机怎么拿」决定，两个确定的横屏状态，不给第三种。
// 卡片本身不跟重力转（窗口已关自动旋转），这里只是把竖屏内容摆正：
//   手机竖着                    → 0°   顶部朝灵动岛
//   手机向左转（灵动岛在右）    → -90° 顶部朝远端宽边
//   手机向右转（灵动岛在左）    → +90° 顶部朝远端宽边
// 倒扣/平放/未知一律按 0°，所以绝不会转成顶部朝灵动岛或倒过来。
CGFloat SFContentRotationAngle(void) {
    // 只认当前这一次的朝向：读不到/平放/倒扣就当竖屏（0°）。
    // 不要用缓存值兜底——缓存里留着上一次横屏，会出现「明明竖着却转 90°」。
    UIDeviceOrientation orientation = [UIDevice currentDevice].orientation;
    switch (orientation) {
        case UIDeviceOrientationLandscapeLeft:  return -M_PI_2;
        case UIDeviceOrientationLandscapeRight: return  M_PI_2;
        default: return 0.0;
    }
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
