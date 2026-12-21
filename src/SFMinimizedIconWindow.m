#import "SFMinimizedIconWindow.h"
#import "SFUtil.h"
#import "SFConfig.h"
#import "SFAppInfo.h"
#import "SFEdgeHandleWindow.h"
#import "SFPreferences.h"

static const CGFloat SFIconGap        = 10.0;
static const CGFloat SFIconMargin     = 12.0;
static const CGFloat SFCollapsedSize  = 24.0;   // 自动收纳后贴在把手上的小徽标
static NSString *const SFIconPositionsKey = @"SFMinimizedIconPositions";

// 图标本体：一张圆角 app 图 + 轻投影。主窗口和「跨 App 镜像窗口」各放一份，
// 保证要么至少有一份能看到，要么两份重叠在一起看不出差别。
@interface SFMinimizedTileView : UIView
@property (nonatomic, strong) UIImageView *iconView;
- (void)applyIcon:(UIImage *)icon;
@end

@implementation SFMinimizedTileView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;

    self.backgroundColor = [UIColor clearColor];
    self.layer.shadowColor = [UIColor blackColor].CGColor;
    self.layer.shadowOpacity = 0.32;
    self.layer.shadowRadius = 10.0;
    self.layer.shadowOffset = CGSizeMake(0, 3);

    _iconView = [[UIImageView alloc] initWithFrame:self.bounds];
    _iconView.contentMode = UIViewContentModeScaleAspectFit;
    _iconView.layer.cornerCurve = kCACornerCurveContinuous;
    _iconView.layer.masksToBounds = YES;
    [_iconView setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self addSubview:_iconView];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.iconView.frame = self.bounds;
}

- (void)applyIcon:(UIImage *)icon {
    self.iconView.image = icon;
}

@end

@interface SFMinimizedIconWindow ()
@property (nonatomic, strong, readwrite) SFAppInfo *appInfo;
@property (nonatomic, strong) SFMinimizedTileView *tile;
// 屏幕级镜像窗口：不绑 scene，理论上能压在任意前台 App 之上
@property (nonatomic, strong) UIWindow *mirrorWindow;
@property (nonatomic, strong) SFMinimizedTileView *mirrorTile;
@property (nonatomic) BOOL removed;
@property (nonatomic) CGFloat currentSize;
@property (nonatomic) BOOL collapsed;
@property (nonatomic, strong) NSTimer *autoHideTimer;
@property (nonatomic) CGPoint dragStartCenter;
@property (nonatomic) CGPoint dragStartPoint;
@property (nonatomic) BOOL dragging;
@end

@implementation SFMinimizedIconWindow

#pragma mark - 尺寸 / 位置

- (CGFloat)preferredSize {
    CGFloat size = [SFPreferences floatForKey:@"SFMinimizedIconSize" fallback:SFMinimizedIconSize];
    return MAX(SFMinimizedIconSizeMin, MIN(size, SFMinimizedIconSizeMax));
}

- (CGFloat)savedY {
    NSDictionary *map = [SFPreferences dictionaryForKey:SFIconPositionsKey];
    id value = map[self.appInfo.bundleIdentifier];
    if (![value isKindOfClass:[NSNumber class]]) return NAN;
    return [value doubleValue];
}

- (void)saveY:(CGFloat)y {
    NSDictionary *map = [SFPreferences dictionaryForKey:SFIconPositionsKey];
    NSMutableDictionary *updated = map ? [map mutableCopy] : [NSMutableDictionary dictionary];
    updated[self.appInfo.bundleIdentifier] = @(y);
    [SFPreferences setDictionary:updated forKey:SFIconPositionsKey];
}

- (CGFloat)defaultYForSize:(CGFloat)size {
    return SFTopInset() + SFIconMargin + self.slot * (size + SFIconGap);
}

#pragma mark - 构造

- (instancetype)initWithAppInfo:(SFAppInfo *)appInfo {
    UIWindowScene *scene = SFActiveWindowScene();
    CGFloat initialSize = MAX(SFMinimizedIconSizeMin,
                              MIN([SFPreferences floatForKey:@"SFMinimizedIconSize"
                                                   fallback:SFMinimizedIconSize],
                                  SFMinimizedIconSizeMax));
    CGRect frame = CGRectMake(0, 0, initialSize, initialSize);
    if (scene) {
        self = [super initWithWindowScene:scene];
        self.frame = frame;
    } else {
        self = [super initWithFrame:frame];
    }
    if (!self) return nil;

    _appInfo = appInfo;
    _currentSize = initialSize;
    self.windowLevel = SFWindowLevelBase + 200.0;
    self.backgroundColor = [UIColor clearColor];
    self.rootViewController = [[UIViewController alloc] init];
    self.rootViewController.view.backgroundColor = [UIColor clearColor];

    UIImage *icon = appInfo.icon ?: [SFAppInfo iconForBundleIdentifier:appInfo.bundleIdentifier];

    _tile = [[SFMinimizedTileView alloc] initWithFrame:CGRectMake(0, 0, initialSize, initialSize)];
    [_tile applyIcon:icon];
    [self.rootViewController.view addSubview:_tile];

    [self attachGesturesToTile:_tile];

    [self buildMirrorWindowWithIcon:icon];

    self.hidden = YES;
    return self;
}

- (void)attachGesturesToTile:(SFMinimizedTileView *)tile {
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap)];
    [tile addGestureRecognizer:tap];

    UILongPressGestureRecognizer *longPress =
        [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
    longPress.minimumPressDuration = 0.55;
    [tile addGestureRecognizer:longPress];

    // 上下拖动：被别的 App 的关键按钮挡住时，可以随手挪开
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    pan.maximumNumberOfTouches = 1;
    [tile addGestureRecognizer:pan];
    [tap requireGestureRecognizerToFail:pan];
}

#pragma mark - 跨 App 镜像

- (void)buildMirrorWindowWithIcon:(UIImage *)icon {
    UIWindow *window = [[UIWindow alloc] initWithFrame:CGRectMake(0, 0, _currentSize, _currentSize)];
    window.windowLevel = UIWindowLevelAlert + 300.0;
    window.backgroundColor = [UIColor clearColor];
    window.rootViewController = [[UIViewController alloc] init];
    window.rootViewController.view.backgroundColor = [UIColor clearColor];

    _mirrorTile = [[SFMinimizedTileView alloc] initWithFrame:CGRectMake(0, 0, _currentSize, _currentSize)];
    _mirrorTile.layer.shadowOpacity = 0.0; // 和主窗口重叠时不要叠加出更黑的阴影
    [_mirrorTile applyIcon:icon];
    [window.rootViewController.view addSubview:_mirrorTile];
    [self attachGesturesToTile:_mirrorTile];

    window.hidden = YES;
    self.mirrorWindow = window;
}

- (void)applyFrames {
    CGRect frame = self.frame;
    CGFloat side = frame.size.width;
    self.mirrorWindow.frame = frame;
    self.mirrorTile.frame = CGRectMake(0, 0, frame.size.width, frame.size.height);
    self.tile.frame = CGRectMake(0, 0, frame.size.width, frame.size.height);
    self.tile.iconView.layer.cornerRadius = side * 0.225;
    self.mirrorTile.iconView.layer.cornerRadius = side * 0.225;
}

#pragma mark - 布局

- (void)layoutInSlot {
    if (self.collapsed) return;   // 收纳态贴在把手上，不参与槽位排布

    CGFloat size = [self preferredSize];
    self.currentSize = size;

    CGSize screen = SFScreenBounds().size;
    CGFloat x = self.alignRight ? screen.width - size - SFIconMargin : SFIconMargin;
    CGFloat y = [self savedY];
    if (isnan(y)) y = [self defaultYForSize:size];
    y = MAX(SFTopInset() + 4.0, MIN(y, screen.height - size - 60.0));

    self.frame = CGRectMake(x, y, size, size);
    [self applyFrames];
}

- (void)setAlignRight:(BOOL)alignRight {
    _alignRight = alignRight;
    [self layoutInSlot];
}

#pragma mark - 显示 / 移除

- (void)present {
    if (self.removed) return;
    self.collapsed = NO;
    [self layoutInSlot];

    self.hidden = NO;
    self.alpha = 0.0;
    self.transform = CGAffineTransformMakeScale(0.6, 0.6);
    self.mirrorWindow.hidden = NO;
    self.mirrorWindow.alpha = self.alpha;
    self.mirrorWindow.transform = self.transform;

    [UIView animateWithDuration:0.22 delay:0 usingSpringWithDamping:0.72 initialSpringVelocity:0.4
                        options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.alpha = 1.0;
        self.transform = CGAffineTransformIdentity;
        self.mirrorWindow.alpha = 1.0;
        self.mirrorWindow.transform = CGAffineTransformIdentity;
    } completion:nil];

    [self scheduleAutoHide];
}

- (void)remove {
    if (self.removed) return;
    self.removed = YES;
    [self cancelAutoHide];

    [UIView animateWithDuration:0.15 animations:^{
        self.alpha = 0.0;
        self.transform = CGAffineTransformMakeScale(0.7, 0.7);
        self.mirrorWindow.alpha = 0.0;
        self.mirrorWindow.transform = CGAffineTransformMakeScale(0.7, 0.7);
    } completion:^(BOOL finished) {
        self.hidden = YES;
        self.mirrorWindow.hidden = YES;
        self.mirrorWindow.rootViewController = nil;
        self.mirrorWindow = nil;
        @try { self.windowScene = nil; } @catch (NSException *e) {}
        self.rootViewController = nil;
    }];
}

#pragma mark - 自动收纳到把手

- (void)cancelAutoHide {
    [self.autoHideTimer invalidate];
    self.autoHideTimer = nil;
}

- (void)scheduleAutoHide {
    [self cancelAutoHide];
    if (self.removed || self.collapsed) return;
    CGFloat delay = [SFPreferences floatForKey:@"SFMinimizedIconAutoHideDelay"
                                      fallback:SFMinimizedAutoHideDelay];
    if (delay <= 0.5) return;   // 0 = 不自动收纳
    self.autoHideTimer = [NSTimer scheduledTimerWithTimeInterval:delay
                                                         target:self
                                                       selector:@selector(autoHideFired)
                                                       userInfo:nil
                                                        repeats:NO];
}

- (void)autoHideFired {
    self.autoHideTimer = nil;
    [self collapseIntoHandleAnimated];
}

- (void)collapseIntoHandleAnimated {
    if (self.removed || self.collapsed) return;
    self.collapsed = YES;

    CGSize screen = SFScreenBounds().size;
    CGRect pill = [SFEdgeHandleWindow pillScreenFrame];
    CGPoint center = CGPointMake(screen.width - 20.0, screen.height / 2.0);
    if (pill.size.width > 0) {
        center = CGPointMake(CGRectGetMidX(pill), CGRectGetMidY(pill));
    }
    CGFloat size = SFCollapsedSize;
    CGRect target = CGRectMake(center.x - size / 2.0, center.y - size / 2.0, size, size);

    [UIView animateWithDuration:0.3 delay:0 usingSpringWithDamping:0.82 initialSpringVelocity:0.2
                        options:UIViewAnimationOptionCurveEaseInOut animations:^{
        self.frame = target;
        self.mirrorWindow.frame = target;
        self.alpha = 0.92;
        self.mirrorWindow.alpha = 0.92;
        [self applyFrames];
    } completion:nil];
}

- (void)expandFromHandleAnimated {
    if (self.removed || !self.collapsed) return;
    self.collapsed = NO;

    CGFloat size = [self preferredSize];
    CGSize screen = SFScreenBounds().size;
    CGFloat x = self.alignRight ? screen.width - size - SFIconMargin : SFIconMargin;
    CGFloat y = [self savedY];
    if (isnan(y)) y = [self defaultYForSize:size];
    y = MAX(SFTopInset() + 4.0, MIN(y, screen.height - size - 60.0));
    CGRect target = CGRectMake(x, y, size, size);

    [UIView animateWithDuration:0.3 delay:0 usingSpringWithDamping:0.82 initialSpringVelocity:0.2
                        options:UIViewAnimationOptionCurveEaseInOut animations:^{
        self.frame = target;
        self.mirrorWindow.frame = target;
        self.alpha = 1.0;
        self.mirrorWindow.alpha = 1.0;
        [self applyFrames];
    } completion:nil];

    [self scheduleAutoHide];
}

#pragma mark - 手势

- (void)handleTap {
    [self cancelAutoHide];
    if (self.collapsed) {
        // 收纳在把手上时点一下：先弹回正常大小，再把小窗还原
        [self expandFromHandleAnimated];
    }
    if (self.onTap) self.onTap(self);
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    [self cancelAutoHide];
    if (self.onLongPress) self.onLongPress(self);
}

- (void)handlePan:(UIPanGestureRecognizer *)gesture {
    UIView *reference = SFFixedReferenceView();
    CGPoint point = reference ? [gesture locationInView:reference] : [gesture locationInView:nil];

    switch (gesture.state) {
        case UIGestureRecognizerStateBegan: {
            [self cancelAutoHide];
            if (self.collapsed) [self expandFromHandleAnimated];
            self.dragging = YES;
            self.dragStartCenter = self.center;
            self.dragStartPoint = point;
            [UIView animateWithDuration:0.12 animations:^{
                self.transform = CGAffineTransformMakeScale(1.06, 1.06);
                self.mirrorWindow.transform = self.transform;
            }];
            break;
        }

        case UIGestureRecognizerStateChanged: {
            if (!self.dragging) break;
            CGFloat size = self.frame.size.width;
            CGSize screen = SFScreenBounds().size;
            CGPoint center = self.dragStartCenter;
            // 只在垂直方向动：贴边图标横向乱跑很容易变成误触
            center.y += point.y - self.dragStartPoint.y;
            center.y = MAX(SFTopInset() + size / 2.0 + 4.0,
                           MIN(center.y, screen.height - size / 2.0 - 40.0));
            self.center = center;
            self.mirrorWindow.center = center;
            break;
        }

        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled: {
            if (!self.dragging) break;
            self.dragging = NO;
            [UIView animateWithDuration:0.18 animations:^{
                self.transform = CGAffineTransformIdentity;
                self.mirrorWindow.transform = CGAffineTransformIdentity;
            }];
            [self saveY:self.frame.origin.y];
            [self scheduleAutoHide];
            break;
        }

        default:
            break;
    }
}

@end
