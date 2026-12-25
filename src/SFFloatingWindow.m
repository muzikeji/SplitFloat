#import "SFFloatingWindow.h"
#import "SFSceneHost.h"
#import "SFSceneRegistry.h"
#import "SFPreferences.h"
#import "SFUtil.h"
#import "SFConfig.h"
#import "SFDiagnostics.h"

static const CGFloat SFStripHeight = 30.0;
static const CGFloat SFMinimizeHitSize = 44.0;
static const CGFloat SFCornerHitSize = 64.0;      // 右下角改大小的热区（以前 48，太难点到）
static const CGFloat SFSwipeUpStripHeight = 44.0; // 底部上划的可视提示高度
static const CGFloat SFSwipeUpZone = 56.0;        // 底部上划真正认手势的高度（从卡片底边往上）

@interface SFFloatingWindow () <UIGestureRecognizerDelegate>
@property (nonatomic, strong, readwrite) SFAppInfo *appInfo;
@property (nonatomic, strong) SFSceneHost *sceneHost;

@property (nonatomic, strong) UIView *cardView;
@property (nonatomic, strong) UIView *sceneContainer;
@property (nonatomic, strong) UIView *topStrip;
@property (nonatomic, strong) UIView *grabber;
@property (nonatomic, strong) UIImageView *miniIcon;
@property (nonatomic, strong) UILabel *miniLabel;
@property (nonatomic, strong) UIView *minimizeHit;
@property (nonatomic, strong) UIView *swipeUpStrip;
@property (nonatomic, strong) UIView *swipeUpGlyph;
@property (nonatomic, strong) UIView *cornerHandle;
@property (nonatomic, strong) UIImageView *cornerGlyph;
@property (nonatomic, strong) UIView *loadingView;
@property (nonatomic, strong) UILabel *hintLabel;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;

@property (nonatomic, strong) UIPanGestureRecognizer *swipeUpPan;
@property (nonatomic, strong) UIImageView *loadingIcon;
@property (nonatomic) CGRect panStartFrame;
@property (nonatomic) CGPoint panStartPoint;
@property (nonatomic) BOOL started;
@property (nonatomic) BOOL minimized;
@property (nonatomic) BOOL raisePending;      // 同一次触摸里只排一次置顶
@property (nonatomic) BOOL swipeVetoed;       // 这次拖动方向不对（横划/下滑），别关窗
@property (nonatomic, strong) UIView *rotateHost; // 卡片内容容器：需要时整体转 90°
@property (nonatomic) BOOL rotatedMode;           // 手机横着、而窗口坐标空间仍是竖的
@property (nonatomic) CGSize cardLogicalSize;     // 卡片自身（内容）尺寸，未旋转
@property (nonatomic) CGFloat rotationAngle;      // 内容要转的角度（已废弃：始终 0）
@property (nonatomic) CGSize lastSpaceSize;       // 上次排布时的坐标空间（变了才重排）
@property (nonatomic) BOOL relayouting;

@end

@implementation SFFloatingWindow

#pragma mark - 构造

- (instancetype)initWithAppInfo:(SFAppInfo *)appInfo {
    UIWindowScene *windowScene = SFActiveWindowScene();
    if (windowScene) {
        self = [super initWithWindowScene:windowScene];
    } else {
        self = [super initWithFrame:SFScreenBounds()];
    }
    if (!self) return nil;

    _appInfo = appInfo;
    // 关掉系统自动旋转：窗口坐标空间固定为竖屏，小窗不会再跟着重力转
    SFDisableWindowAutorotate(self);
    self.backgroundColor = [UIColor clearColor];
    self.windowLevel = SFWindowLevelBase;
    self.rootViewController = [[UIViewController alloc] init];
    self.rootViewController.view.backgroundColor = [UIColor clearColor];

    [self buildChrome];
    [self resetFrame];
    [self installGestures];

    self.hidden = YES;
    return self;
}

- (void)buildChrome {
    UIView *host = self.rootViewController.view;

    // 手机横着但窗口坐标空间是竖的时，把这一层整体转 90°，卡片里的内容才是「横着」的
    _rotateHost = [[UIView alloc] initWithFrame:host.bounds];
    _rotateHost.backgroundColor = [UIColor clearColor];
    [host addSubview:_rotateHost];

    _cardView = [[UIView alloc] initWithFrame:self.bounds];
    _cardView.backgroundColor = [UIColor colorWithWhite:0.06 alpha:1.0];
    _cardView.layer.cornerRadius = 22.0;
    _cardView.layer.cornerCurve = kCACornerCurveContinuous;
    _cardView.layer.masksToBounds = YES;
    _cardView.layer.borderWidth = 0.5;
    _cardView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.12].CGColor;
    [_rotateHost addSubview:_cardView];

    _sceneContainer = [[UIView alloc] initWithFrame:_cardView.bounds];
    _sceneContainer.backgroundColor = [UIColor blackColor];
    _sceneContainer.clipsToBounds = YES;
    _sceneContainer.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_cardView addSubview:_sceneContainer];

    // 顶部只有一条很细的抓取条：拖动移动，轻点放大，右上角轻点缩成图标
    _topStrip = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.bounds.size.width, SFStripHeight)];
    _topStrip.backgroundColor = [UIColor clearColor];
    _topStrip.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [_cardView addSubview:_topStrip];

    CAGradientLayer *shade = [CAGradientLayer layer];
    shade.colors = @[(id)[UIColor colorWithWhite:0.0 alpha:0.55].CGColor,
                     (id)[UIColor colorWithWhite:0.0 alpha:0.0].CGColor];
    shade.startPoint = CGPointMake(0.5, 0.0);
    shade.endPoint = CGPointMake(0.5, 1.0);
    [_topStrip.layer addSublayer:shade];

    _grabber = [[UIView alloc] initWithFrame:CGRectMake(0, 7, 34, 4)];
    _grabber.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.55];
    _grabber.layer.cornerRadius = 2.0;
    _grabber.userInteractionEnabled = NO;
    [_topStrip addSubview:_grabber];

    _miniIcon = [[UIImageView alloc] initWithFrame:CGRectMake(10, 8, 14, 14)];
    _miniIcon.contentMode = UIViewContentModeScaleAspectFit;
    _miniIcon.image = self.appInfo.icon ?: [SFAppInfo iconForBundleIdentifier:self.appInfo.bundleIdentifier];
    _miniIcon.layer.cornerRadius = 3.5;
    _miniIcon.layer.masksToBounds = YES;
    _miniIcon.alpha = 0.9;
    _miniIcon.userInteractionEnabled = NO;
    [_topStrip addSubview:_miniIcon];

    _miniLabel = [[UILabel alloc] initWithFrame:CGRectMake(28, 0, 120, SFStripHeight)];
    _miniLabel.text = self.appInfo.displayName ?: self.appInfo.bundleIdentifier;
    _miniLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.75];
    _miniLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightMedium];
    _miniLabel.userInteractionEnabled = NO;
    [_topStrip addSubview:_miniLabel];

    _minimizeHit = [[UIView alloc] initWithFrame:CGRectMake(self.bounds.size.width - SFMinimizeHitSize, 0,
                                                           SFMinimizeHitSize, SFStripHeight)];
    _minimizeHit.backgroundColor = [UIColor clearColor];
    _minimizeHit.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [_topStrip addSubview:_minimizeHit];

    _loadingIcon = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 46, 46)];
    _loadingIcon.contentMode = UIViewContentModeScaleAspectFit;
    _loadingIcon.image = self.appInfo.icon ?: [SFAppInfo iconForBundleIdentifier:self.appInfo.bundleIdentifier];
    _loadingIcon.layer.cornerRadius = 46.0 * 0.225;
    _loadingIcon.layer.cornerCurve = kCACornerCurveContinuous;
    _loadingIcon.layer.masksToBounds = YES;

    _loadingView = [[UIView alloc] initWithFrame:_sceneContainer.bounds];
    _loadingView.backgroundColor = [UIColor clearColor];
    _loadingView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_sceneContainer addSubview:_loadingView];

    [_loadingView addSubview:_loadingIcon];

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    _spinner.color = [UIColor colorWithWhite:0.9 alpha:1.0];
    [_spinner startAnimating];
    [_loadingView addSubview:_spinner];

    _hintLabel = [[UILabel alloc] initWithFrame:CGRectMake(18, 0, _loadingView.bounds.size.width - 36, 120)];
    _hintLabel.textColor = [UIColor colorWithWhite:0.85 alpha:1.0];
    _hintLabel.font = [UIFont systemFontOfSize:12.5];
    _hintLabel.numberOfLines = 0;
    _hintLabel.textAlignment = NSTextAlignmentCenter;
    _hintLabel.text = @"正在启动…";
    _hintLabel.userInteractionEnabled = YES;
    [_loadingView addSubview:_hintLabel];

    _cornerHandle = [[UIView alloc] initWithFrame:CGRectMake(self.bounds.size.width - SFCornerHitSize,
                                                            self.bounds.size.height - SFCornerHitSize,
                                                            SFCornerHitSize, SFCornerHitSize)];
    _cornerHandle.backgroundColor = [UIColor clearColor];
    _cornerHandle.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin;
    [_cardView addSubview:_cornerHandle];

    // 底部上划关闭：只在最底 26pt 里响应上划，普通点击仍然照常传给 App
    _swipeUpStrip = [[UIView alloc] initWithFrame:CGRectMake(0, self.bounds.size.height - SFSwipeUpStripHeight,
                                                            self.bounds.size.width, SFSwipeUpStripHeight)];
    _swipeUpStrip.backgroundColor = [UIColor clearColor];
    _swipeUpStrip.userInteractionEnabled = NO;   // 只是视觉提示，触摸照常给 App
    _swipeUpStrip.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    [_cardView addSubview:_swipeUpStrip];

    _swipeUpGlyph = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 38, 4)];
    _swipeUpGlyph.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.42];
    _swipeUpGlyph.layer.cornerRadius = 2.0;
    _swipeUpGlyph.userInteractionEnabled = NO;
    [_swipeUpStrip addSubview:_swipeUpGlyph];

    // 右下角改大小的热区要压在上划条之上，两个手势才不会打架
    [_cardView bringSubviewToFront:_cornerHandle];

    _cornerGlyph = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"arrow.down.right"]];
    _cornerGlyph.tintColor = [UIColor colorWithWhite:1.0 alpha:0.5];
    _cornerGlyph.contentMode = UIViewContentModeScaleAspectFit;
    _cornerGlyph.frame = CGRectMake(SFCornerHitSize - 26.0, SFCornerHitSize - 26.0, 18.0, 18.0);
    _cornerGlyph.alpha = 0.28;   // 常显：不然用户根本找不到缩放的位置
    [_cornerHandle addSubview:_cornerGlyph];



    // 建完层级后立刻把朝向套上（resetFrame 可能早于 buildChrome）
    [self applyHostGeometry];
}

- (void)layoutChrome {
    _cardView.frame = _rotateHost.bounds;
    _sceneContainer.frame = _cardView.bounds;

    CGFloat width = _rotateHost.bounds.size.width;
    CGFloat height = _rotateHost.bounds.size.height;
    _topStrip.frame = CGRectMake(0, 0, width, SFStripHeight);
    _grabber.center = CGPointMake(width / 2.0, 9.0);
    _minimizeHit.frame = CGRectMake(width - SFMinimizeHitSize, 0, SFMinimizeHitSize, SFStripHeight);
    _miniLabel.frame = CGRectMake(28, 0, MAX(width - 28 - SFMinimizeHitSize - 6, 20), SFStripHeight);
    _loadingView.frame = _sceneContainer.bounds;
    _cornerHandle.frame = CGRectMake(width - SFCornerHitSize, height - SFCornerHitSize,
                                     SFCornerHitSize, SFCornerHitSize);
    _swipeUpStrip.frame = CGRectMake(0, height - SFSwipeUpStripHeight, width, SFSwipeUpStripHeight);
    _swipeUpGlyph.center = CGPointMake(width / 2.0, SFSwipeUpStripHeight - 6.0);
    _hintLabel.frame = CGRectMake(18, CGRectGetMidY(_loadingView.bounds) - 20,
                                  _loadingView.bounds.size.width - 36, 110);
    _loadingIcon.center = CGPointMake(_loadingView.bounds.size.width / 2.0,
                                      CGRectGetMidY(_loadingView.bounds) - 84);
    _spinner.center = CGPointMake(_loadingView.bounds.size.width / 2.0,
                                  CGRectGetMidY(_loadingView.bounds) - 44);

    CALayer *shade = _topStrip.layer.sublayers.firstObject;
    if ([shade isKindOfClass:[CAGradientLayer class]]) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        shade.frame = _topStrip.bounds;
        [CATransaction commit];
    }

    [self updateContentLayout];
}

#pragma mark - 几何

// 本窗口自己所在的坐标空间。横屏游戏里它可能就是横的；也可能仍然是竖的
// （SpringBoard 的窗口空间锁竖屏），两种情况要区别对待。
- (CGRect)spaceBounds {
    if (self.windowScene) {
        CGRect bounds = self.windowScene.coordinateSpace.bounds;
        if (!CGRectIsEmpty(bounds)) return bounds;
    }
    return SFScreenBounds();
}

// 窗口本身不转（已关自动旋转），只有内容层按「手机怎么拿」摆正：
// 手机竖着 → 不转（顶部朝灵动岛）；手机横着 → 转 ±90°（顶部朝远端宽边），
// 卡片占地在竖屏空间里宽高互换，内容仍按竖屏排版，不会再出现黑卡/缩在中间。
- (BOOL)needsRotation {
    CGRect space = [self spaceBounds];
    if (space.size.width > space.size.height) return NO;   // 空间本身就是横的
    CGFloat angle = SFContentRotationAngle();
    return fabs(angle) > 0.01;
}

// App 实际渲染尺寸（内容视口）：转过 90° 时宽高互换
- (CGSize)visualSize {
    CGRect space = [self spaceBounds];
    if ([self needsRotation]) return CGSizeMake(space.size.height, space.size.width);
    return space.size;
}

// 卡片比例锁死内容视口比例，这样塞进去的 App 画面能正好填满，不会留黑边
- (CGFloat)heightPerWidth {
    CGSize visual = [self visualSize];
    if (visual.width <= 1.0 || visual.height <= 1.0) return 2.164;
    return visual.height / visual.width;
}

- (void)resetFrame {
    CGRect space = [self spaceBounds];
    if (space.size.width <= 1.0 || space.size.height <= 1.0) return;

    CGFloat widthRatio = [SFPreferences floatForKey:@"SFWindowWidthRatio" fallback:SFWindowWidthRatio];
    self.rotatedMode = [self needsRotation];
    self.rotationAngle = self.rotatedMode ? SFContentRotationAngle() : 0.0;

    // 空间是横的（窗口跟着系统转了）：窗口坐标本来就是横的，卡片继续按竖比例摆，
    // 宽度以「竖屏时的短边」为准，避免摊成一条又宽又矮的板子。
    BOOL landscapeSpace = space.size.width > space.size.height;
    CGFloat shortSide = MIN(space.size.width, space.size.height);
    CGFloat longSide = MAX(space.size.width, space.size.height);

    CGSize foot = CGSizeZero;
    if (self.rotatedMode) {
        // 横屏：用户看到的那一维才是「宽度」。可见高度锁成手机宽度（短边），宽度按比例。
        CGFloat visibleHeight = space.size.width - 20.0;
        CGFloat visibleWidth  = visibleHeight * (space.size.height / MAX(space.size.width, 1.0)) * widthRatio;
        visibleWidth = MAX(visibleHeight * 1.1,
                           MIN(visibleWidth, space.size.height - 20.0));
        // 空间里是转过的：宽高互换
        foot = CGSizeMake(floor(visibleHeight), floor(visibleWidth));
    } else if (landscapeSpace) {
        CGFloat width = floor(shortSide * widthRatio);
        CGFloat height = floor(width * (longSide / MAX(shortSide, 1.0)));
        if (height > space.size.height - 40.0) {
            CGFloat k = (space.size.height - 40.0) / MAX(height, 1.0);
            width = floor(width * k);
            height = floor(height * k);
        }
        foot = CGSizeMake(MAX(SFWindowMinWidth, width), height);
    } else {
        CGSize visual = [self visualSize];
        CGFloat width  = floor(visual.width * widthRatio);
        CGFloat height = floor(width * (visual.height / MAX(visual.width, 1.0)));

        CGFloat maxHeight = visual.height - SFTopInset() - 40.0;
        if (height > maxHeight && maxHeight > SFWindowMinHeight) {
            height = maxHeight;
            width = floor(height * visual.width / MAX(visual.height, 1.0));
        }
        width = MAX(SFWindowMinWidth, width);
        foot = CGSizeMake(width, height);
    }
    // 横屏时视觉高度上限 = 手机短边（也就是竖屏空间里的宽度）
    if (self.rotatedMode && foot.width > space.size.width - 16.0) {
        CGFloat k = (space.size.width - 16.0) / MAX(foot.width, 1.0);
        foot = CGSizeMake(floor(foot.width * k), floor(foot.height * k));
    }
    if (foot.height > space.size.height - 16.0) {
        CGFloat k = (space.size.height - 16.0) / MAX(foot.height, 1.0);
        foot = CGSizeMake(floor(foot.width * k), floor(foot.height * k));
    }

    CGFloat originX = space.size.width - foot.width - 12.0;
    CGFloat originY = SFTopInset() + 14.0 + self.levelOffset * SFCascadeOffset;
    if (originY + foot.height > space.size.height - 24.0) {
        originY = MAX(12.0, space.size.height - foot.height - 30.0);
    }
    originX = MIN(MAX(12.0, originX), space.size.width - foot.width - 12.0);
    originY = MIN(MAX(12.0, originY), space.size.height - foot.height - 12.0);

    CGRect target = CGRectMake(originX, originY, foot.width, foot.height);

    // 兜底：算出个不合理的盒子（空/比屏幕还大/完全在屏外）就退回竖屏默认卡片，
    // 宁可是普通的竖卡片，也不能出现「点了没反应」。
    CGRect visible = CGRectMake(0, 0, space.size.width, space.size.height);
    BOOL sane = target.size.width > 40.0 && target.size.height > 40.0 &&
                target.size.width <= space.size.width && target.size.height <= space.size.height &&
                CGRectIntersectsRect(target, visible);
    if (!sane) {
        CGFloat width = floor(space.size.width * 0.62);
        CGFloat height = floor(width * 2.0);
        if (height > space.size.height - 120.0) {
            height = MAX(SFWindowMinHeight, space.size.height - 120.0);
        }
        width = MAX(SFWindowMinWidth, width);
        target = CGRectMake(space.size.width - width - 12.0, SFTopInset() + 14.0, width, height);
        SFFileLog(@"几何兜底：%@ space=%@ 原=%@ 改成竖卡片", self.appInfo.bundleIdentifier,
                  NSStringFromCGSize(space.size), NSStringFromCGSize(foot));
    }

    self.transform = CGAffineTransformIdentity;
    self.frame = target;
    SFFileLog(@"排版 %@ 旋转=%@ 角=%.0f° space=%@ frame=%@",
              self.appInfo.bundleIdentifier, self.rotatedMode ? @"是" : @"否",
              self.rotationAngle * 180.0 / M_PI, NSStringFromCGSize(space.size),
              NSStringFromCGRect(target));
}

// App 画面按整屏尺寸渲染。卡片比例和屏幕一致时，等比缩放刚好铺满，没有任何黑边。
- (void)updateContentLayout {
    UIView *content = self.sceneHost.contentView;
    if (!content) return;

    CGSize box = _sceneContainer.bounds.size;
    if (box.width <= 1 || box.height <= 1) return;

    if (self.rotatedMode) {
        // 横屏：让 App 直接按卡片尺寸排版，卡片再整体转 90°，用户看到的就是正着的横屏小窗
        content.transform = CGAffineTransformIdentity;
        content.bounds = CGRectMake(0, 0, box.width, box.height);
        content.center = CGPointMake(box.width / 2.0, box.height / 2.0);
        return;
    }

    CGSize visual = [self visualSize];
    if (visual.width <= 1 || visual.height <= 1) return;

    CGFloat scale = MIN(box.width / visual.width, box.height / visual.height);
    content.transform = CGAffineTransformIdentity;
    content.bounds = CGRectMake(0, 0, visual.width, visual.height);
    content.center = CGPointMake(box.width / 2.0, box.height / 2.0);
    content.transform = CGAffineTransformMakeScale(scale, scale);
}

// 坐标空间本身变了（例如 SpringBoard 的窗口空间被系统转了）才重排：
// 只重新夹一遍位置与尺寸，绝不旋转内容，避免又变成「跟随重力旋转」。
- (void)layoutSubviews {
    [super layoutSubviews];
    if (self.relayouting) return;
    CGSize space = [self spaceBounds].size;
    if (space.width <= 1.0 || space.height <= 1.0) return;
    if (CGSizeEqualToSize(space, self.lastSpaceSize)) return;

    BOOL first = CGSizeEqualToSize(self.lastSpaceSize, CGSizeZero);
    self.lastSpaceSize = space;
    if (first) return;

    self.relayouting = YES;
    [self resetFrame];
    self.lastSpaceSize = [self spaceBounds].size;
    [self updateContentLayout];
    self.relayouting = NO;
}

- (void)setFrame:(CGRect)frame {
    [super setFrame:frame];
    [self applyHostGeometry];
    [self layoutChrome];
}

// 窗口只是「占地盒子」；卡片真正躺在 rotateHost 里，按需要转 90°
- (void)applyHostGeometry {
    CGSize foot = self.bounds.size;
    if (foot.width <= 0 || foot.height <= 0) return;

    CGSize logical = self.rotatedMode ? CGSizeMake(foot.height, foot.width) : foot;
    self.cardLogicalSize = logical;

    _rotateHost.transform = CGAffineTransformIdentity;
    _rotateHost.bounds = CGRectMake(0, 0, logical.width, logical.height);
    _rotateHost.center = CGPointMake(foot.width / 2.0, foot.height / 2.0);
    if (self.rotatedMode) _rotateHost.transform = CGAffineTransformMakeRotation(self.rotationAngle);
}

// 屏幕方向变了（进/出横屏游戏）：按新方向重新摆卡片，并让 App 画面按新尺寸重排。
// 横屏时卡片是横的，纵向游戏也不会再把小窗挤成一条竖条。
- (void)relayoutForScreenRotation {
    if (self.hidden || self.minimized) return;
    [self resetFrame];
    [self layoutChrome];
    [self updateContentLayout];
    SFFileLog(@"%@ 方向变化重排：%@ 旋转=%@ frame=%@",
              self.appInfo.bundleIdentifier,
              SFWindowOrientationDebugInfo(),
              self.rotatedMode ? @"是" : @"否",
              NSStringFromCGRect(self.frame));
}

#pragma mark - 手势

- (void)installGestures {
    UIPanGestureRecognizer *movePan = [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                                             action:@selector(handleMovePan:)];
    [_topStrip addGestureRecognizer:movePan];

    UITapGestureRecognizer *stripTap = [[UITapGestureRecognizer alloc] initWithTarget:self
                                                                              action:@selector(handleExpandTap:)];
    [_topStrip addGestureRecognizer:stripTap];


    UITapGestureRecognizer *minimizeTap = [[UITapGestureRecognizer alloc] initWithTarget:self
                                                                                 action:@selector(handleMinimizeTap:)];
    [_minimizeHit addGestureRecognizer:minimizeTap];
    [stripTap requireGestureRecognizerToFail:minimizeTap];

    UIPanGestureRecognizer *resizePan = [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                                               action:@selector(handleResizePan:)];
    [_cornerHandle addGestureRecognizer:resizePan];

    // 底部上划关闭不再挂在卡片上：卡片里的 App 画面是 App 自己的 window 在接手指，
    // 祖先视图的手势永远收不到（这就是「上划没反应」的根因）。
    // 改为由 SFWindowManager 在 UIApplication sendEvent: 里统一识别，见 swipeUpdateWithOffset:。

    UILongPressGestureRecognizer *twoFingerClose =
        [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleTwoFingerClose:)];
    twoFingerClose.numberOfTouchesRequired = 2;
    twoFingerClose.minimumPressDuration = 0.35;
    [_cardView addGestureRecognizer:twoFingerClose];

    UITapGestureRecognizer *retryTap = [[UITapGestureRecognizer alloc] initWithTarget:self
                                                                              action:@selector(handleRetryTap:)];
    [_hintLabel addGestureRecognizer:retryTap];

}

// 手势一律换算到屏幕坐标（固定参考系）：
// · 横屏游戏里 SFFixedReferenceView() 可能挑到被旋转/缩放过的 App 窗口，点会完全错位；
// · 卡片自己会跟着手指移动，拿卡片坐标算位移会自激。
- (CGPoint)locationInReferenceSpace:(UIGestureRecognizer *)gesture {
    UIWindow *window = gesture.view.window ?: self;
    CGPoint point = [gesture locationInView:window];
    if (window.screen) return [window convertPoint:point toCoordinateSpace:window.screen.coordinateSpace];
    return point;
}

// 屏幕坐标 → 卡片逻辑坐标（给 manager 的上划判定用）
- (CGPoint)logicalPointForScreenPoint:(CGPoint)point {
    UIView *host = _rotateHost ?: self;
    if (!self.screen) return point;
    return [host convertPoint:point fromCoordinateSpace:self.screen.coordinateSpace];
}

// 把「卡片本地坐标里的位移」换算成屏幕上的平移（旋转模式下方向要跟着转）
- (CGAffineTransform)translationForLogicalOffset:(CGFloat)dy {
    CGAffineTransform base = self.rotatedMode ? CGAffineTransformMakeRotation(self.rotationAngle)
                                              : CGAffineTransformIdentity;
    CGPoint vector = CGPointApplyAffineTransform(CGPointMake(0.0, dy), base);
    return CGAffineTransformMakeTranslation(vector.x, vector.y);
}

- (void)handleMovePan:(UIPanGestureRecognizer *)gesture {
    CGPoint point = [self locationInReferenceSpace:gesture];

    switch (gesture.state) {
        case UIGestureRecognizerStateBegan: {
            self.panStartFrame = self.frame;
            self.panStartPoint = point;
            [self bringToFront];
            break;
        }

        case UIGestureRecognizerStateChanged: {
            CGRect space = [self spaceBounds];
            CGSize screen = space.size;
            CGRect frame = self.panStartFrame;
            frame.origin.x += point.x - self.panStartPoint.x;
            frame.origin.y += point.y - self.panStartPoint.y;
            frame.origin.x = MAX(-frame.size.width + 70.0, MIN(frame.origin.x, screen.width - 70.0));
            frame.origin.y = MAX(SFTopInset() - 6.0, MIN(frame.origin.y, screen.height - 70.0));
            self.frame = frame;
            break;
        }

        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled: {
            [self snapToEdge];
            break;
        }

        default:
            break;
    }
}

- (void)snapToEdge {
    CGSize screen = [self spaceBounds].size;
    CGRect frame = self.frame;
    CGFloat leftGap = frame.origin.x;
    CGFloat rightGap = screen.width - CGRectGetMaxX(frame);

    if (MIN(leftGap, rightGap) < 40.0 && MIN(leftGap, rightGap) > 0.0) {
        frame.origin.x = (leftGap < rightGap) ? 10.0 : screen.width - frame.size.width - 10.0;
        [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionCurveEaseOut
                         animations:^{ self.frame = frame; } completion:nil];
    }
}

- (void)handleResizePan:(UIPanGestureRecognizer *)gesture {
    CGPoint point = [self locationInReferenceSpace:gesture];

    switch (gesture.state) {
        case UIGestureRecognizerStateBegan: {
            self.panStartFrame = self.frame;
            self.panStartPoint = point;
            [self bringToFront];
            [UIView animateWithDuration:0.12 animations:^{ self.cornerGlyph.alpha = 1.0; }];
            break;
        }

        case UIGestureRecognizerStateChanged: {
            CGSize screen = [self spaceBounds].size;
            CGRect frame = self.panStartFrame;
            CGFloat dx = point.x - self.panStartPoint.x;
            CGFloat dy = point.y - self.panStartPoint.y;
            CGFloat perWidth = [self heightPerWidth];          // 高 / 宽
            CGFloat perWidthInverse = 1.0 / MAX(perWidth, 0.001); // 宽 / 高

            // 比例锁死：横向拖动按 x 算，纵向拖动按 y 折算成宽度，斜着拖取更大的那个
            CGFloat delta = (fabs(dx) >= fabs(dy)) ? dx : dy * perWidthInverse;
            CGFloat width  = MAX(SFWindowMinWidth, frame.size.width + delta);
            CGFloat height = width * perWidth;

            if (frame.origin.x + width > screen.width - 8.0) {
                width  = screen.width - frame.origin.x - 8.0;
                height = width * perWidth;
            }
            if (frame.origin.y + height > screen.height - 8.0) {
                height = screen.height - frame.origin.y - 8.0;
                width  = height * perWidthInverse;
            }
            width  = MAX(SFWindowMinWidth, width);
            height = width * perWidth;
            frame.size = CGSizeMake(width, height);
            self.frame = frame;
            break;
        }

        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled: {
            [UIView animateWithDuration:0.25 animations:^{ self.cornerGlyph.alpha = 0.28; }];
            break;
        }

        default:
            break;
    }
}

#pragma mark - 底部上划关闭（由 manager 的全局触摸路由驱动）

- (void)swipeUpdateWithOffset:(CGFloat)offset {
    CGFloat dy = MIN(0.0, offset);
    CGFloat travel = MAX(120.0, self.bounds.size.height * 0.5);
    CGFloat progress = MIN(1.0, -dy / travel);
    self.transform = [self translationForLogicalOffset:dy];
    self.alpha = 1.0 - progress * 0.55;
    self.swipeUpGlyph.alpha = 0.42 + progress * 0.58;
}

- (void)swipeRestoreAnimated {
    [UIView animateWithDuration:0.26 delay:0
         usingSpringWithDamping:0.82 initialSpringVelocity:0.25
                         options:UIViewAnimationOptionCurveEaseOut
                      animations:^{
        self.transform = CGAffineTransformIdentity;
        self.alpha = 1.0;
        self.swipeUpGlyph.alpha = 0.42;
    } completion:nil];
}

- (void)swipeFinishWithOffset:(CGFloat)offset velocity:(CGFloat)velocity {
    CGFloat half = self.bounds.size.height * 0.5;
    // 超过一半，或者甩得够快，就直接关；否则弹回
    if (-offset >= half * 0.75 || velocity < -900.0) {
        [self swipeCloseFromCurrentOffset];
    } else {
        [self swipeRestoreAnimated];
    }
}

- (void)swipeCloseFromCurrentOffset {
    SFFileLog(@"%@ 底部上划关闭（位移 %.0f）", self.appInfo.bundleIdentifier, -self.transform.ty);
    CGFloat travel = MIN(SFScreenBounds().size.height, 320.0);
    [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{
        self.transform = [self translationForLogicalOffset:-travel];
        self.alpha = 0.0;
    } completion:^(BOOL finished) {
        self.transform = CGAffineTransformIdentity;
        if (self.onClose) self.onClose(self);
        [self dismiss];
    }];
}

- (void)handleSwipeUpPan:(UIPanGestureRecognizer *)gesture {
    // 用窗口坐标（window == nil 的等价写法），卡片自己正在被 transform，不能拿它当参照
    CGPoint translation = [gesture translationInView:nil];

    switch (gesture.state) {
        case UIGestureRecognizerStateBegan: {
            self.swipeVetoed = NO;
            [self bringToFront];
            [self scheduleRaise];
            [UIView animateWithDuration:0.12 animations:^{ self.swipeUpGlyph.alpha = 1.0; }];
            break;
        }

        case UIGestureRecognizerStateChanged: {
            if (!self.swipeVetoed) {
                // 方向不对（下滑、或者明显是横划）就立刻放弃，交给 App 自己处理，别把窗口拖走
                if (translation.y > -6.0 || fabs(translation.y) < fabs(translation.x) * 1.2) {
                    self.swipeVetoed = YES;
                    [UIView animateWithDuration:0.18 animations:^{
                        self.transform = CGAffineTransformIdentity;
                        self.alpha = 1.0;
                        self.swipeUpGlyph.alpha = 0.42;
                    }];
                    break;
                }
                CGFloat dy = MIN(0.0, translation.y);
                CGFloat progress = MIN(1.0, -dy / 130.0);
                self.transform = [self translationForLogicalOffset:dy * 0.92];
                self.alpha = 1.0 - progress * 0.35;
                self.swipeUpGlyph.alpha = 0.42 + progress * 0.58;
            }
            break;
        }

        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled: {
            CGFloat dy = translation.y;
            CGFloat velocity = [gesture velocityInView:nil].y;
            if (!self.swipeVetoed && (dy < -70.0 || velocity < -650.0)) {
                [self animateSwipeUpClose];
            } else {
                [UIView animateWithDuration:0.26 delay:0
                     usingSpringWithDamping:0.82 initialSpringVelocity:0.25
                                     options:UIViewAnimationOptionCurveEaseOut
                                  animations:^{
                    self.transform = CGAffineTransformIdentity;
                    self.alpha = 1.0;
                    self.swipeUpGlyph.alpha = 0.42;
                } completion:nil];
            }
            break;
        }

        default:
            break;
    }
}

- (void)animateSwipeUpClose {
    CGSize screen = SFScreenBounds().size;
    CGFloat travel = MIN(screen.height, 280.0);
    SFFileLog(@"%@ 底部上划关闭", self.appInfo.bundleIdentifier);
    [UIView animateWithDuration:0.22 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{
        self.transform = CGAffineTransformMakeTranslation(0.0, -travel);
        self.alpha = 0.0;
    } completion:^(BOOL finished) {
        self.transform = CGAffineTransformIdentity;
        if (self.onClose) self.onClose(self);
        [self dismiss];
    }];
}

- (void)handleExpandTap:(UITapGestureRecognizer *)gesture {
    SFLog(@"%@ 请求切回原生显示", self.appInfo.bundleIdentifier);
    if (self.onOpenNative) {
        self.onOpenNative(self);
    } else {
        [SFSceneRegistry openNatively:self.appInfo.bundleIdentifier];
    }
}

- (void)handleMinimizeTap:(UITapGestureRecognizer *)gesture {
    if (self.onMinimize) {
        self.onMinimize(self);
    } else {
        [self hideForMinimize];
    }
}

- (void)handleTwoFingerClose:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan) {
        SFLog(@"%@ 双指长按关闭", self.appInfo.bundleIdentifier);
        [self dismiss];
        if (self.onClose) self.onClose(self);
    }
}

// 排在下一个 runloop 再动层级：hitTest / sendEvent 期间改窗口顺序容易被系统打断手势。
- (void)scheduleRaise {
    if (self.raisePending || self.minimized || self.hidden) return;
    self.raisePending = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.raisePending = NO;
        if (self.minimized || self.hidden) return;
        if (self.onRequestRaise) self.onRequestRaise(self);
    });
}

// hitTest 是唯一一定会在「手指按下、且点落在这张卡上」时被调到的位置。
// 卡片里的 App 画面由 App 自己的 window 承接触摸，sendEvent: 有时根本不会走到，所以两边都挂。
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (hit && event.type == UIEventTypeTouches) {
        [self scheduleRaise];
    }
    return hit;
}

- (void)sendEvent:(UIEvent *)event {
    if (event.type == UIEventTypeTouches) {
        for (UITouch *touch in event.allTouches) {
            if (touch.phase == UITouchPhaseBegan) {
                [self scheduleRaise];
                break;
            }
        }
    }
    [super sendEvent:event];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}

// 上划关闭只在「卡片底部一条」且「明确往上划」时才开始，别抢 App 的滚动和右下角缩放
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer != self.swipeUpPan) return YES;
    if (!self.swipeUpPan) return NO;

    // 只判断「手指起点在卡片底部一条、且不在右下角缩放手柄上」。
    // 方向判断必须放在 handleSwipeUpPan: 里做：手势还没识别时 translation 恒为 0，
    // 在这里读它会让这个手势永远不 begin（就是之前「上划没反应」的原因）。
    CGPoint point = [self.swipeUpPan locationInView:_cardView];
    CGFloat height = _cardView.bounds.size.height;
    if (point.y < height - SFSwipeUpZone) return NO;

    CGRect corner = CGRectInset(_cornerHandle.frame, -4.0, -4.0);
    if (_cornerHandle && !_cornerHandle.hidden && CGRectContainsPoint(corner, point)) return NO;
    return YES;
}

- (void)handleRetryTap:(UITapGestureRecognizer *)gesture {
    if (!self.sceneHost.contentView || self.sceneHost.contentView.subviews.count == 0) [self reload];
}

#pragma mark - 生命周期

- (void)present {
    if (self.started) {
        self.hidden = NO;
        [self bringToFront];
        return;
    }
    self.started = YES;
    if (self.frame.size.width < 40.0 || self.frame.size.height < 40.0) [self resetFrame];
    self.hidden = NO;
    self.alpha = 0.0;
    self.transform = CGAffineTransformMakeScale(0.94, 0.94);
    [UIView animateWithDuration:0.16 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.alpha = 1.0;
        self.transform = CGAffineTransformIdentity;
    } completion:nil];

    SFFileLog(@"present %@ frame=%@", self.appInfo.bundleIdentifier, NSStringFromCGRect(self.frame));
    [self verifyVisibleAfterPresent];
    [self startScene];
}

// 自检：显示后 0.7 秒还没在屏上（被藏起来 / 尺寸为零 / 跑到屏外），强制救回来一次。
- (void)verifyVisibleAfterPresent {
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.minimized) return;

        CGRect space = [self spaceBounds];
        CGRect visible = CGRectMake(0, 0, space.size.width, space.size.height);
        BOOL onScreen = !self.hidden && self.alpha > 0.05 &&
                        self.frame.size.width > 40.0 && self.frame.size.height > 40.0 &&
                        CGRectIntersectsRect(self.frame, visible);
        if (onScreen) return;

        SFFileLog(@"自检：%@ 没上屏（hidden=%d alpha=%.2f frame=%@ space=%@），强制显示",
                  self.appInfo.bundleIdentifier, self.hidden, self.alpha,
                  NSStringFromCGRect(self.frame), NSStringFromCGRect(space));
        self.hidden = NO;
        self.alpha = 1.0;
        self.transform = CGAffineTransformIdentity;
        [self resetFrame];
        [self layoutChrome];
        if ([self respondsToSelector:NSSelectorFromString(@"makeKeyAndVisible")]) {
            [self makeKeyAndVisible];
        }
    });
}

- (void)startScene {
    _spinner.hidden = NO;
    [_spinner startAnimating];
    _hintLabel.hidden = NO;
    _hintLabel.text = @"正在启动…";
    _loadingView.hidden = NO;

    self.sceneHost = [[SFSceneHost alloc] initWithBundleIdentifier:self.appInfo.bundleIdentifier];
    __weak typeof(self) weakWindow = self;
    self.sceneHost.onLayersUpdated = ^(NSUInteger count) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakWindow handleLayersUpdated:count];
        });
    };
    __weak typeof(self) weakSelf = self;
    [self.sceneHost startWithCompletion:^(BOOL ok, NSString *message) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            [self handleSceneStartResult:ok message:message];
        });
    }];
}

- (void)handleLayersUpdated:(NSUInteger)count {
    UIView *content = self.sceneHost.contentView;
    if (count > 0 && content) {
        if (content.superview != _sceneContainer) [_sceneContainer insertSubview:content atIndex:0];
        [self updateContentLayout];
        _loadingView.hidden = YES;
        [_spinner stopAnimating];
        return;
    }
    _loadingView.hidden = NO;
    _hintLabel.text = @"场景拿到了，但还没有画面\n点这里重试";
}

- (void)handleSceneStartResult:(BOOL)ok message:(NSString *)message {
    [_spinner stopAnimating];
    UIView *content = self.sceneHost.contentView;
    if (ok && content && content.subviews.count > 0) {
        if (content.superview != _sceneContainer) [_sceneContainer insertSubview:content atIndex:0];
        [self updateContentLayout];
        _loadingView.hidden = YES;
        SFLog(@"%@ 已在小窗中运行", self.appInfo.bundleIdentifier);
        return;
    }

    _loadingView.hidden = NO;
    _hintLabel.hidden = NO;
    NSString *detail = message.length ? message : @"未知错误";
    _hintLabel.text = [NSString stringWithFormat:@"启动失败\n%@\n\n点这里重试", detail];
    SFLog(@"%@ 小窗启动失败: %@", self.appInfo.bundleIdentifier, detail);
}

- (void)reload {
    [self.sceneHost stop];
    self.sceneHost = nil;
    for (UIView *sub in [_sceneContainer.subviews copy]) {
        if (sub != _loadingView) [sub removeFromSuperview];
    }
    [self startScene];
}

- (void)becomeKeyWindow {
    [super becomeKeyWindow];
    [self bringToFront];
}

- (void)bringToFront {
    self.hidden = NO;
    UIWindow *highest = nil;
    for (UIWindow *window in SFAllWindows()) {
        if (window == self) continue;
        if ([window isKindOfClass:[SFFloatingWindow class]] && window.windowLevel >= self.windowLevel) {
            highest = window;
        }
    }
    if (highest) self.windowLevel = highest.windowLevel + 1.0;
}

- (void)hideForMinimize {
    self.minimized = YES;
    [UIView animateWithDuration:0.16 animations:^{
        self.alpha = 0.0;
        self.transform = CGAffineTransformMakeScale(0.86, 0.86);
    } completion:^(BOOL finished) {
        self.hidden = YES;
        self.transform = CGAffineTransformIdentity;
    }];
}

- (void)showFromMinimize {
    self.minimized = NO;
    self.hidden = NO;
    [self bringToFront];
    [self layoutChrome];
    self.alpha = 0.0;
    self.transform = CGAffineTransformMakeScale(0.86, 0.86);
    [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.alpha = 1.0;
        self.transform = CGAffineTransformIdentity;
    } completion:nil];
    [self updateContentLayout];
}

- (void)dismiss {
    if (self.sceneHost) [self.sceneHost stop];
    self.sceneHost = nil;

    self.hidden = YES;
    self.alpha = 0.0;
    @try {
        self.windowScene = nil;
    } @catch (NSException *e) {
    }
    self.rootViewController = nil;
    SFLog(@"小窗关闭 %@", self.appInfo.bundleIdentifier);
}

- (void)dealloc {
    SFLog(@"SFFloatingWindow dealloc %@", self.appInfo.bundleIdentifier);
}

@end
