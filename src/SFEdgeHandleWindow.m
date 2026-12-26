#import "SFEdgeHandleWindow.h"
#import "SFWindowManager.h"
#import "SFUtil.h"
#import "SFPreferences.h"
#import "SFConfig.h"
#import "SFDiagnostics.h"

@interface SFEdgeHandleWindow ()
@property (nonatomic, strong) UIView *canvas;   // 直接挂窗口的画布，避免系统按方向再转一次
@property (nonatomic, strong) UIView *pill;
@property (nonatomic) CGPoint panStartCenter;
@property (nonatomic) CGPoint panStartPoint;
@property (nonatomic) BOOL swipedInward;
@property (nonatomic) BOOL onLeft;
@end

// 把手窗口的根控制器：强制竖屏，窗口就不跟着 App 的方向一起转了，
// 把手永远贴在物理屏幕的左右边缘（不再随重力/界面方向飘）。
@interface SFHandleRootViewController : UIViewController
@end
@implementation SFHandleRootViewController
- (BOOL)shouldAutorotate { return NO; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskPortrait; }
- (UIInterfaceOrientation)preferredInterfaceOrientationForPresentation { return UIInterfaceOrientationPortrait; }
@end

// 贴左边还是右边：SFEdgeHandleSide = "left" / "right"（默认右边）
static BOOL SFHandlePrefersLeft(void) {
    NSString *side = [SFPreferences stringForKey:@"SFEdgeHandleSide" fallback:@"right"];
    return [side isEqualToString:@"left"];
}

static UIColor *SFColorFromHex(NSString *hex, UIColor *fallback) {
    if (hex.length == 0) return fallback;
    NSString *clean = [hex stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    clean = [clean stringByReplacingOccurrencesOfString:@"#" withString:@""];
    if (clean.length == 8) clean = [clean substringFromIndex:2];   // 忽略 alpha 通道
    if (clean.length != 6) return fallback;
    unsigned int value = 0;
    NSScanner *scanner = [NSScanner scannerWithString:clean];
    if (![scanner scanHexInt:&value]) return fallback;
    return [UIColor colorWithRed:((value >> 16) & 0xFF) / 255.0
                           green:((value >> 8) & 0xFF) / 255.0
                            blue:(value & 0xFF) / 255.0
                           alpha:1.0];
}

// 把手窗口自己所在的场景尺寸：把手是竖屏锁定的窗口，用 SFScreenBounds()
// 在横屏游戏里可能拿到宿主场景的横向尺寸，位置就会算到屏幕外面去。
static CGSize SFHandleSpaceSize(UIWindow *window) {
    if (window.windowScene) {
        CGRect bounds = window.windowScene.coordinateSpace.bounds;
        if (!CGRectIsEmpty(bounds)) return bounds.size;
    }
    return SFScreenBounds().size;
}

@implementation SFEdgeHandleWindow

+ (CGRect)pillScreenFrame {
    SFEdgeHandleWindow *handle = [SFEdgeHandleWindow sharedHandle];
    if (!handle || !handle.pill) return CGRectZero;
    CGRect rect = [handle.canvas convertRect:handle.pill.bounds
                                                     fromView:handle.pill];
    if (handle.screen) {
        rect = [handle convertRect:rect toCoordinateSpace:handle.screen.coordinateSpace];
    }
    return rect;
}

+ (instancetype)sharedHandle {
    static SFEdgeHandleWindow *handle;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        handle = [[SFEdgeHandleWindow alloc] init];
    });
    return handle;
}

- (instancetype)init {
    CGSize screen = SFScreenBounds().size;
    // 可见把手很细，但触摸区给到 44pt 宽，避免「点了没反应」
    CGFloat hitWidth = 44.0;
    BOOL onLeft = SFHandlePrefersLeft();
    CGRect frame = CGRectMake(onLeft ? 0.0 : (screen.width - hitWidth),
                              (screen.height - SFEdgeHandleHeight) / 2.0,
                              hitWidth,
                              SFEdgeHandleHeight);

    UIWindowScene *windowScene = SFActiveWindowScene();
    if (windowScene) {
        self = [super initWithWindowScene:windowScene];
    } else {
        self = [super initWithFrame:frame];
    }
    if (!self) return nil;

    self.frame = frame;
    self.windowLevel = SFWindowLevelHandle;   // 高于小窗与选择器，避免被遮住
    self.backgroundColor = [UIColor clearColor];
    self.onLeft = onLeft;
    _canvas = [[UIView alloc] initWithFrame:self.bounds];
    _canvas.backgroundColor = [UIColor clearColor];
    _canvas.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self addSubview:_canvas];
    self.hidden = YES;

    [self buildPill];
    return self;
}

- (void)buildPill {
    CGFloat hitWidth = self.bounds.size.width;
    _pill = [[UIView alloc] initWithFrame:CGRectMake(self.onLeft ? SFEdgeHandleRightInset : (hitWidth - SFEdgeHandleWidth - SFEdgeHandleRightInset),
                                                     0,
                                                     SFEdgeHandleWidth,
                                                     SFEdgeHandleHeight)];
    _pill.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.16];
    _pill.layer.cornerRadius = SFEdgeHandleWidth / 2.0;
    _pill.layer.borderWidth = 0.5;
    _pill.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
    _pill.userInteractionEnabled = NO;
    [self.canvas addSubview:_pill];

    UIImageView *glyph = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:self.onLeft ? @"chevron.right" : @"chevron.left"]];
    glyph.tintColor = [UIColor colorWithWhite:1.0 alpha:0.75];
    glyph.contentMode = UIViewContentModeCenter;
    glyph.alpha = 0.9;
    glyph.frame = _pill.bounds;
    glyph.tag = 2001;
    [_pill addSubview:glyph];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self
                                                                        action:@selector(handleTap:)];
    tap.cancelsTouchesInView = NO;
    [self.canvas addGestureRecognizer:tap];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                                         action:@selector(handlePan:)];
    pan.cancelsTouchesInView = NO;
    [self.canvas addGestureRecognizer:pan];

    // 长按直接进设置：设置 App 里如果看不到条目，从这里也能改
    UILongPressGestureRecognizer *longPress =
        [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                      action:@selector(handleLongPress:)];
    longPress.minimumPressDuration = 0.5;
    longPress.cancelsTouchesInView = NO;
    [self.canvas addGestureRecognizer:longPress];
}

- (void)ensureAttachedToScene {
    if (self.windowScene) return;
    UIWindowScene *scene = SFActiveWindowScene();
    if (!scene) return;
    self.windowScene = scene;
    SFFileLog(@"把手已 attach 到场景 %@", NSStringFromClass([scene class]));
}

- (BOOL)isVisibleOnScreen {
    // 以前多判了一条 superview != nil：iOS 16 上没绑 windowScene 的老式窗口 superview 恒为 nil，
    // 于是「把手不在屏上」每 2 秒误报一次、白重挂 30 次，把日志刷爆还把相机诊断挤出去。
    return !self.hidden && self.alpha > 0.01 && (self.windowScene != nil || self.windowLevel > 0);
}

- (void)install {
    [self ensureAttachedToScene];
    [self applyPreferences];
    self.hidden = NO;
    if (!self.windowScene) {
        // 拿不到 windowScene 的老式窗口也能显示，只要在窗口层级里
        self.windowLevel = SFWindowLevelHandle;
        self.backgroundColor = [UIColor clearColor];
    }
    SFFileLog(@"侧边把手已就位：scene=%@ hidden=%d alpha=%.2f",
              self.windowScene ? @"有" : @"无", self.hidden, self.alpha);
}

- (void)applyPreferences {
    BOOL enabled = [SFPreferences boolForKey:@"SFEnableEdgeHandle" fallback:SFEnableEdgeHandle];
    CGFloat alpha = [SFPreferences floatForKey:@"SFEdgeHandleAlpha" fallback:SFEdgeHandleAlpha];
    alpha = MAX(0.05, MIN(alpha, 1.0));

    // 关掉把手不等于彻底消失：缩成一个小点，触摸区仍然是 44pt，
    // 这样即使手势失效也不会把自己锁在外面。
    // 颜色自定义：整条把手（含描边、箭头）都跟着变
    NSString *hex = [SFPreferences stringForKey:@"SFEdgeHandleColor" fallback:SFEdgeHandleColorDefault];
    UIColor *tint = SFColorFromHex(hex, [UIColor whiteColor]);
    UIImageView *tintGlyph = [self.pill viewWithTag:2001];
    if (enabled) {
        self.pill.backgroundColor = [tint colorWithAlphaComponent:0.34];
        self.pill.layer.borderColor = [tint colorWithAlphaComponent:0.5].CGColor;
        tintGlyph.tintColor = [tint colorWithAlphaComponent:0.95];
    } else {
        self.pill.backgroundColor = [tint colorWithAlphaComponent:0.25];
        self.pill.layer.borderColor = [tint colorWithAlphaComponent:0.3].CGColor;
    }

    CGFloat width = enabled ? SFEdgeHandleWidth : 4.0;
    CGFloat height = enabled ? SFEdgeHandleHeight : 26.0;
    CGFloat hitWidth = self.bounds.size.width;

    self.onLeft = SFHandlePrefersLeft();
    self.hidden = NO;
    self.alpha = enabled ? alpha : 0.22;

    CGSize screen = SFHandleSpaceSize(self);
    CGRect frame = self.frame;
    frame.origin.x = self.onLeft ? 0.0 : (screen.width - frame.size.width);
    frame.origin.y = (screen.height - frame.size.height) / 2.0;
    self.frame = frame;

    self.pill.frame = CGRectMake(self.onLeft ? SFEdgeHandleRightInset : (hitWidth - width - SFEdgeHandleRightInset),
                                 (self.bounds.size.height - height) / 2.0,
                                 width,
                                 height);
    self.pill.layer.cornerRadius = width / 2.0;
    UIImageView *glyph = [self.pill viewWithTag:2001];
    glyph.image = [UIImage systemImageNamed:self.onLeft ? @"chevron.right" : @"chevron.left"];
    glyph.hidden = !enabled;
}

- (void)uninstall {
    self.hidden = YES;
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    SFLog(@"长按把手，打开设置");
    [[SFWindowManager sharedInstance] presentSettings];
}

- (void)handleTap:(UITapGestureRecognizer *)gesture {
    [UIView animateWithDuration:0.1 animations:^{
        self.alpha = 0.9;
    } completion:^(BOOL finished) {
        [UIView animateWithDuration:0.2 animations:^{
            self.alpha = SFEdgeHandleAlpha;
        }];
    }];
    if (self.hidden) return;
    [[SFWindowManager sharedInstance] summonAppPicker];
}

- (void)handlePan:(UIPanGestureRecognizer *)gesture {
    // 只认自己窗口的坐标系：横屏游戏里参照窗口可能被旋转过，换算出来的点会完全错位
    CGPoint point = [gesture locationInView:self];

    switch (gesture.state) {
        case UIGestureRecognizerStateBegan:
            self.panStartCenter = self.center;
            self.panStartPoint = point;
            self.swipedInward = NO;
            break;

        case UIGestureRecognizerStateChanged: {
            CGFloat dx = point.x - self.panStartPoint.x;
            CGFloat dy = point.y - self.panStartPoint.y;

            // 从屏幕边缘往屏幕里面滑 → 直接展开面板（把手本身只有几个点宽，纯点击不好按）
            CGFloat inward = self.onLeft ? dx : -dx;   // 往屏幕中心划
            if (!self.swipedInward && inward > 28.0 && fabs(dy) < 30.0) {
                self.swipedInward = YES;
                [UIView animateWithDuration:0.12 animations:^{
                    self.alpha = 0.9;
                }];
                [[SFWindowManager sharedInstance] summonAppPicker];
                break;
            }
            if (self.swipedInward) break;

            CGFloat screenHeight = SFHandleSpaceSize(self).height;
            CGPoint center = self.panStartCenter;
            center.y += point.y - self.panStartPoint.y;
            center.y = MAX(SFEdgeHandleHeight / 2.0 + SFTopInset(),
                           MIN(center.y, screenHeight - SFEdgeHandleHeight / 2.0 - 40.0));
            self.center = center;
            if (self.alpha < 0.6) self.alpha = 0.6;
            break;
        }

        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled: {
            // 花括号不能省：case 里出现强捕获 block 时，跳过声明会导致编译错误
            self.swipedInward = NO;
            [UIView animateWithDuration:0.25 animations:^{
                self.alpha = [SFPreferences floatForKey:@"SFEdgeHandleAlpha"
                                               fallback:SFEdgeHandleAlpha];
            }];
            break;
        }

        default:
            break;
    }
}

@end
