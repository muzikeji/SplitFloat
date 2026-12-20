#import "SFExternalLayerWindow.h"
#import "SFUtil.h"
#import "SFConfig.h"

@interface SFExternalLayerWindow ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, UIView *> *hostViews;
@end

@implementation SFExternalLayerWindow

+ (instancetype)sharedInstance {
    static SFExternalLayerWindow *window;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        UIWindowScene *scene = SFActiveWindowScene();
        if (scene) {
            window = [[SFExternalLayerWindow alloc] initWithWindowScene:scene];
        } else {
            window = [[SFExternalLayerWindow alloc] initWithFrame:SFScreenBounds()];
        }
        window.frame = SFScreenBounds();
        window.windowLevel = SFWindowLevelExternalLayer;
        window.backgroundColor = [UIColor clearColor];
        window.hidden = YES;
        window.rootViewController = [[UIViewController alloc] init];
        window.rootViewController.view.backgroundColor = [UIColor clearColor];
        window.hostViews = [NSMutableDictionary dictionary];
    });
    return window;
}

// 空白区域不拦截触摸，只让子视图（键盘按键、相机预览）接收
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *view = [super hitTest:point withEvent:event];
    return (view == self) ? nil : view;
}

- (void)setHostView:(UIView *)hostView forKey:(NSString *)key {
    if (!hostView || key.length == 0) return;
    if (self.hostViews[key] == hostView) return;

    [self.hostViews[key] removeFromSuperview];
    self.hostViews[key] = hostView;

    [self.rootViewController.view addSubview:hostView];
    self.hidden = NO;
    SFLog(@"外部图层已挂载: %@ (%@)", key, NSStringFromClass([hostView class]));
}

- (void)removeHostViewForKey:(NSString *)key {
    if (key.length == 0) return;
    UIView *view = self.hostViews[key];
    if (!view) return;
    [view removeFromSuperview];
    [self.hostViews removeObjectForKey:key];
    if (self.hostViews.count == 0) self.hidden = YES;
}

- (void)removeAllHostViews {
    for (UIView *view in self.hostViews.allValues) [view removeFromSuperview];
    [self.hostViews removeAllObjects];
    self.hidden = YES;
}

@end
