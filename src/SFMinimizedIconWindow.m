#import "SFMinimizedIconWindow.h"
#import "SFUtil.h"
#import "SFConfig.h"
#import "SFAppInfo.h"

static const CGFloat SFIconSize = 52.0;
static const CGFloat SFIconGap  = 10.0;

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
    _iconView.layer.cornerRadius = SFIconSize * 0.225;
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
@end

@implementation SFMinimizedIconWindow

- (instancetype)initWithAppInfo:(SFAppInfo *)appInfo {
    UIWindowScene *scene = SFActiveWindowScene();
    CGRect frame = CGRectMake(0, 0, SFIconSize, SFIconSize);
    if (scene) {
        self = [super initWithWindowScene:scene];
        self.frame = frame;
    } else {
        self = [super initWithFrame:frame];
    }
    if (!self) return nil;

    _appInfo = appInfo;
    self.windowLevel = SFWindowLevelBase + 200.0;
    self.backgroundColor = [UIColor clearColor];
    self.rootViewController = [[UIViewController alloc] init];
    self.rootViewController.view.backgroundColor = [UIColor clearColor];

    UIImage *icon = appInfo.icon ?: [SFAppInfo iconForBundleIdentifier:appInfo.bundleIdentifier];

    _tile = [[SFMinimizedTileView alloc] initWithFrame:CGRectMake(0, 0, SFIconSize, SFIconSize)];
    [_tile applyIcon:icon];
    [self.rootViewController.view addSubview:_tile];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap)];
    [_tile addGestureRecognizer:tap];

    UILongPressGestureRecognizer *longPress =
        [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
    longPress.minimumPressDuration = 0.55;
    [_tile addGestureRecognizer:longPress];

    [self buildMirrorWindowWithIcon:icon];

    self.hidden = YES;
    return self;
}

#pragma mark - 跨 App 镜像

- (void)buildMirrorWindowWithIcon:(UIImage *)icon {
    UIWindow *window = [[UIWindow alloc] initWithFrame:CGRectMake(0, 0, SFIconSize, SFIconSize)];
    window.windowLevel = UIWindowLevelAlert + 300.0;
    window.backgroundColor = [UIColor clearColor];
    window.rootViewController = [[UIViewController alloc] init];
    window.rootViewController.view.backgroundColor = [UIColor clearColor];

    _mirrorTile = [[SFMinimizedTileView alloc] initWithFrame:CGRectMake(0, 0, SFIconSize, SFIconSize)];
    _mirrorTile.layer.shadowOpacity = 0.0; // 和主窗口重叠时不要叠加出更黑的阴影
    [_mirrorTile applyIcon:icon];
    [window.rootViewController.view addSubview:_mirrorTile];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap)];
    [_mirrorTile addGestureRecognizer:tap];

    window.hidden = YES;
    self.mirrorWindow = window;
}

- (void)applyFrames {
    CGRect frame = self.frame;
    self.mirrorWindow.frame = frame;
    self.mirrorTile.frame = CGRectMake(0, 0, frame.size.width, frame.size.height);
    self.tile.frame = CGRectMake(0, 0, frame.size.width, frame.size.height);
    self.tile.iconView.layer.cornerRadius = frame.size.width * 0.225;
    self.mirrorTile.iconView.layer.cornerRadius = frame.size.width * 0.225;
}

#pragma mark - 布局

- (void)layoutInSlot {
    CGSize screen = SFScreenBounds().size;
    CGFloat margin = 12.0;
    CGFloat x = self.alignRight ? screen.width - SFIconSize - margin : margin;
    CGFloat y = SFTopInset() + margin + self.slot * (SFIconSize + SFIconGap);
    self.frame = CGRectMake(x, y, SFIconSize, SFIconSize);
    [self applyFrames];
}

- (void)setAlignRight:(BOOL)alignRight {
    _alignRight = alignRight;
    [self layoutInSlot];
}

#pragma mark - 显示 / 移除

- (void)present {
    if (self.removed) return;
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
}

- (void)handleTap {
    if (self.onTap) self.onTap(self);
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    if (self.onLongPress) self.onLongPress(self);
}

- (void)remove {
    if (self.removed) return;
    self.removed = YES;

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

@end
