#import "SFExternalLayerWindow.h"
#import "SFUtil.h"
#import "SFConfig.h"

// 只要命中的是容器自己就返回 nil —— 透明区域必须把触摸漏给下层
// （否则全屏的透明宿主视图会把小窗底部的缩放热区一起吃掉）
@interface SFPassthroughView : UIView
@end

@implementation SFPassthroughView

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *view = [super hitTest:point withEvent:event];
    return (view == self) ? nil : view;
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    for (UIView *sub in self.subviews) {
        if ([sub pointInside:[sub convertPoint:point fromView:self] withEvent:event]) return YES;
    }
    return NO;
}

@end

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
        SFDisableWindowAutorotate(window);
        window.frame = SFScreenBounds();
        window.windowLevel = SFWindowLevelExternalLayer;
        window.backgroundColor = [UIColor clearColor];
        window.hidden = YES;
        window.rootViewController = [[UIViewController alloc] init];
        window.rootViewController.view = [[SFPassthroughView alloc] initWithFrame:SFScreenBounds()];
        window.rootViewController.view.backgroundColor = [UIColor clearColor];
        window.hostViews = [NSMutableDictionary dictionary];
    });
    return window;
}

// 空白区域不拦截触摸，只让子视图（键盘、相机预览）接收
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *view = [super hitTest:point withEvent:event];
    return (view == self) ? nil : view;
}

#pragma mark - 宿主管理

- (void)addHostView:(UIView *)hostView owner:(NSString *)owner {
    if (!hostView) return;
    NSString *key = [NSString stringWithFormat:@"%@#%p", owner ?: @"-", hostView];
    if (self.hostViews[key]) return;

    hostView.frame = self.bounds;
    hostView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.hostViews[key] = hostView;
    [self.rootViewController.view addSubview:hostView];

    self.hidden = NO;
    SFLog(@"外部图层已挂载: %@ (%@)", owner, NSStringFromClass([hostView class]));
}

- (void)removeAllForOwner:(NSString *)owner {
    if (owner.length == 0) return;
    NSString *prefix = [owner stringByAppendingString:@"#"];
    for (NSString *key in self.hostViews.allKeys) {
        if (![key hasPrefix:prefix]) continue;
        [self.hostViews[key] removeFromSuperview];
        [self.hostViews removeObjectForKey:key];
    }
    if (self.hostViews.count == 0) self.hidden = YES;
}

- (void)removeAllHostViews {
    for (UIView *view in self.hostViews.allValues) [view removeFromSuperview];
    [self.hostViews removeAllObjects];
    self.hidden = YES;
}

@end
