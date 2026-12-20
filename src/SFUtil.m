#import "SFUtil.h"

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

UIView *SFFixedReferenceView(void) {
    NSArray<UIWindow *> *windows = [UIApplication sharedApplication].windows;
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

CGFloat SFTopInset(void) {
    UIView *reference = SFFixedReferenceView();
    if (reference && reference.safeAreaInsets.top > 0) return reference.safeAreaInsets.top;
    return 47.0;
}
