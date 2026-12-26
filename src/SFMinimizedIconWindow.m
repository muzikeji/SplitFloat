#import "SFMinimizedIconWindow.h"
#import "SFUtil.h"
#import "SFConfig.h"
#import "SFAppInfo.h"
#import "SFPreferences.h"

static const CGFloat SFIconGap        = 10.0;
static const CGFloat SFIconMargin     = 12.0;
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
@property (nonatomic, readwrite) BOOL collapsed;
@property (nonatomic, strong) NSTimer *autoHideTimer;
@property (nonatomic) CGFloat dragBaseLevel;
@property (nonatomic) CGPoint dragStartCenter;
@property (nonatomic) CGPoint dragStartPoint;
@property (nonatomic) BOOL dragging;
@end

@implementation SFMinimizedIconWindow

#pragma mark - 尺寸 / 位置

// 本窗口自己所在的坐标空间：横屏时应用这个空间的宽高，图标才不会跑到屏幕中间
- (CGRect)spaceBounds {
    if (self.windowScene) {
        CGRect bounds = self.windowScene.coordinateSpace.bounds;
        if (!CGRectIsEmpty(bounds)) return bounds;
    }
    return SFScreenBounds();
}

- (CGFloat)preferredSize {
    CGFloat size = [SFPreferences floatForKey:@"SFMinimizedIconSize" fallback:SFMinimizedIconSize];
    return MAX(SFMinimizedIconSizeMin, MIN(size, SFMinimizedIconSizeMax));
}

// 记「左上角坐标」，用户拖到哪儿就停在哪儿（同一个 App 下次缩小还在原位）
- (CGPoint)savedOrigin {
    NSDictionary *map = [SFPreferences dictionaryForKey:SFIconPositionsKey];
    id value = map[self.appInfo.bundleIdentifier];
    if ([value isKindOfClass:[NSDictionary class]]) {
        id x = [(NSDictionary *)value objectForKey:@"x"];
        id y = [(NSDictionary *)value objectForKey:@"y"];
        if ([x isKindOfClass:[NSNumber class]] && [y isKindOfClass:[NSNumber class]]) {
            return CGPointMake([x doubleValue], [y doubleValue]);
        }
    }
    // 兼容旧版本只存了 y
    if ([value isKindOfClass:[NSNumber class]]) return CGPointMake(NAN, [value doubleValue]);
    return CGPointMake(NAN, NAN);
}

- (void)saveOrigin:(CGPoint)origin {
    NSDictionary *map = [SFPreferences dictionaryForKey:SFIconPositionsKey];
    NSMutableDictionary *updated = map ? [map mutableCopy] : [NSMutableDictionary dictionary];
    updated[self.appInfo.bundleIdentifier] = @{@"x": @(origin.x), @"y": @(origin.y)};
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
    // 必须压在「把手指针窗口」之上：图标默认就贴在屏幕边缘，层级低于把手时
    // 触摸会先被把手那条热区吃掉，表现为「图标点不动、也拖不动」。
    self.windowLevel = SFWindowLevelHandle + 100.0;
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
    window.windowLevel = SFWindowLevelHandle + 120.0;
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

    CGSize screen = [self spaceBounds].size;
    // 默认贴边（左/右按偏好），用户拖过就记住那个位置
    CGPoint saved = [self savedOrigin];
    CGFloat x = isnan(saved.x) ? (self.alignRight ? screen.width - size - SFIconMargin : SFIconMargin) : saved.x;
    CGFloat y = isnan(saved.y) ? [self defaultYForSize:size] : saved.y;
    x = MAX(SFIconMargin * 0.5, MIN(x, screen.width - size - SFIconMargin * 0.5));
    y = MAX(SFTopInset() + 4.0, MIN(y, screen.height - size - 40.0));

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

- (CGFloat)autoHideDelay {
    CGFloat preset = [SFPreferences floatForKey:@"SFMinimizedIconAutoHideDelay"
                                      fallback:SFMinimizedAutoHideDelay];
    if (preset < 0.0) {   // -1 = 自定义，用后面那个滑块
        return MAX(1.0, [SFPreferences floatForKey:@"SFMinimizedIconAutoHideCustom" fallback:15.0]);
    }
    return preset;
}

- (void)scheduleAutoHide {
    [self cancelAutoHide];
    if (self.removed || self.collapsed) return;
    CGFloat delay = [self autoHideDelay];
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

    // 不再浮在屏幕上（也不贴在把手上）：收进「把手面板顶部」，
    // 用户点把手打开面板就能在第一条看到它，点一下即还原。
    [UIView animateWithDuration:0.22 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
        self.alpha = 0.0;
        self.transform = CGAffineTransformMakeScale(0.72, 0.72);
        self.mirrorWindow.alpha = 0.0;
        self.mirrorWindow.transform = CGAffineTransformMakeScale(0.72, 0.72);
    } completion:^(BOOL finished) {
        self.hidden = YES;
        self.mirrorWindow.hidden = YES;
        self.transform = CGAffineTransformIdentity;
        self.mirrorWindow.transform = CGAffineTransformIdentity;
    }];
}

- (void)restoreFromAutoHide {
    if (self.removed || !self.collapsed) return;
    self.collapsed = NO;

    [self layoutInSlot];
    self.hidden = NO;
    self.mirrorWindow.hidden = NO;
    self.alpha = 0.0;
    self.mirrorWindow.alpha = 0.0;
    self.transform = CGAffineTransformMakeScale(0.8, 0.8);
    self.mirrorWindow.transform = self.transform;

    [UIView animateWithDuration:0.22 animations:^{
        self.alpha = 1.0;
        self.mirrorWindow.alpha = 1.0;
        self.transform = CGAffineTransformIdentity;
        self.mirrorWindow.transform = CGAffineTransformIdentity;
    }];

    [self scheduleAutoHide];
}

#pragma mark - 手势

- (void)handleTap {
    [self cancelAutoHide];
    if (self.onTap) self.onTap(self);
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    [self cancelAutoHide];
    if (self.onLongPress) self.onLongPress(self);
}

- (void)handlePan:(UIPanGestureRecognizer *)gesture {
    // 屏幕坐标（固定参考系）：横屏时参照窗口可能是被旋转过的 App 窗口，点会错位
    UIWindow *window = gesture.view.window ?: self;
    CGPoint point = [gesture locationInView:window];
    if (window.screen) point = [window convertPoint:point toCoordinateSpace:window.screen.coordinateSpace];

    switch (gesture.state) {
        case UIGestureRecognizerStateBegan: {
            [self cancelAutoHide];
            self.dragging = YES;
            self.dragStartCenter = self.center;
            self.dragStartPoint = point;
            self.dragBaseLevel = self.windowLevel;
            self.windowLevel = SFWindowLevelHandle + 400.0;
            self.mirrorWindow.windowLevel = SFWindowLevelHandle + 420.0;
            [UIView animateWithDuration:0.12 animations:^{
                self.transform = CGAffineTransformMakeScale(1.06, 1.06);
                self.mirrorWindow.transform = self.transform;
            }];
            break;
        }

        case UIGestureRecognizerStateChanged: {
            if (!self.dragging) break;
            CGFloat size = self.frame.size.width;
            CGSize screen = [self spaceBounds].size;
            CGPoint center = self.dragStartCenter;
            // 自由拖动：横竖都能去，只夹在屏内
            center.x += point.x - self.dragStartPoint.x;
            center.y += point.y - self.dragStartPoint.y;
            center.x = MAX(size / 2.0 + 4.0, MIN(center.x, screen.width - size / 2.0 - 4.0));
            center.y = MAX(SFTopInset() + size / 2.0 + 4.0,
                           MIN(center.y, screen.height - size / 2.0 - 40.0));
            self.center = center;
            self.mirrorWindow.center = center;
            [self applyFrames];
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
            self.windowLevel = self.dragBaseLevel > 0.0 ? self.dragBaseLevel : (SFWindowLevelHandle + 100.0);
            self.mirrorWindow.windowLevel = self.windowLevel + 20.0;
            // 记住落点：同一个 App 下次缩小还在这个位置
            [self saveOrigin:self.frame.origin];
            [self applyFrames];
            // 拖完按所在半边决定默认贴哪边，下次新图标沿用
            BOOL right = (self.frame.origin.x + self.frame.size.width / 2.0) > [self spaceBounds].size.width / 2.0;
            if (right != self.alignRight) {
                self.alignRight = right;   // setter 会 layoutInSlot，落点已存进偏好，不会跳回默认位
            }
            [self scheduleAutoHide];
            break;
        }

        default:
            break;
    }
}

@end
