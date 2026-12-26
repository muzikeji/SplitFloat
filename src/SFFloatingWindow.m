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
@property (nonatomic, strong) UILabel *diagLabel;   // 几何诊断（临时）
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
@property (nonatomic) CGSize cardLogicalSize;
@property (nonatomic) CGFloat rotationAngle;      // 内容要转的角度（= contentAngle）
@property (nonatomic) CGFloat lastAngle;            // 上次排布时的内容角度
@property (nonatomic) CGSize lastSpaceSize;       // 上次排布时的坐标空间（变了才重排）
@property (nonatomic) BOOL relayouting;

@end

@implementation SFFloatingWindow

#pragma mark - 构造

- (instancetype)initWithAppInfo:(SFAppInfo *)appInfo {
    // 固定挂在桌面那一层的场景上：不要用「前台场景」，前台是横屏 App 时会把小窗带偏
    UIWindowScene *windowScene = SFSpringBoardWindowScene();
    if (windowScene) {
        self = [super initWithWindowScene:windowScene];
    } else {
        self = [super initWithFrame:SFScreenBounds()];
    }
    if (!self) return nil;

    _appInfo = appInfo;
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
    // 用卡片底色而不是纯黑：App 重排画面的一瞬间也不会闪出一大块死黑
    _sceneContainer.backgroundColor = [UIColor clearColor];
    _sceneContainer.clipsToBounds = YES;
    _sceneContainer.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_cardView addSubview:_sceneContainer];

    // 几何诊断条（临时，用于定位旋转/黑边问题，默认显示）
    _diagLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, SFStripHeight, 10, 46)];
    _diagLabel.backgroundColor = [UIColor colorWithRed:0.0 green:0.55 blue:0.25 alpha:0.92];
    _diagLabel.textColor = [UIColor whiteColor];
    _diagLabel.font = [UIFont monospacedSystemFontOfSize:9.5 weight:UIFontWeightSemibold];
    _diagLabel.numberOfLines = 3;
    _diagLabel.textAlignment = NSTextAlignmentLeft;
    _diagLabel.userInteractionEnabled = NO;
    _diagLabel.hidden = ![SFPreferences boolForKey:@"SFGeometryHUD" fallback:YES];
    [_cardView addSubview:_diagLabel];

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

    _diagLabel.frame = CGRectMake(0, SFStripHeight, width, 46);
    if (!_diagLabel.hidden) {
        CGSize screen = [self screenSize];
        CGSize space = [self spaceBounds].size;
        CGFloat deg = [self spaceRotationAngle] * 180.0 / M_PI;
        CGFloat cdeg = [self contentAngle] * 180.0 / M_PI;
        CGSize logical = self.cardLogicalSize;
        _diagLabel.text = [NSString stringWithFormat:
            @"屏 %.0fx%.0f 空间 %.0fx%.0f 角 %.0f/%.0f°\n帧 %.0f,%.0f %.0fx%.0f 逻辑 %.0fx%.0f\n设备 %ld 场景 %ld",
            screen.width, screen.height, space.width, space.height, deg, cdeg,
            self.frame.origin.x, self.frame.origin.y, self.frame.size.width, self.frame.size.height,
            logical.width, logical.height,
            (long)[UIDevice currentDevice].orientation, ({ NSInteger _io = -1;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
                _io = (NSInteger)[UIApplication sharedApplication].statusBarOrientation;
#pragma clang diagnostic pop
                _io; })];
    }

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

// 不跟随重力旋转：卡片永远是竖屏空间的正常形状，怎么拿手机都不转、
// App 顶部永远朝灵动岛。旋转方案在真机上表现是「卡片一片黑 + 内容缩在中间」，已废弃。
- (BOOL)needsRotation {
    return NO;
}

// 看得见的屏幕尺寸（自然方向，跟着设备转）。所有摆放都在这个空间里算，
// 最后再换算到窗口所在的场景空间 —— 场景空间可能被系统转过 90°，直接用它会错位、拖不出界。
- (CGSize)screenSize {
    CGSize size = self.screen ? self.screen.bounds.size : SFScreenBounds().size;
    if (size.width > 1.0 && size.height > 1.0) return size;
    return [self spaceBounds].size;
}

// 内容朝向下的屏幕尺寸：竖屏 393x852，横屏 852x393。
// 卡片比例、App 场景尺寸、缩放比例都以它为准 —— 这样横屏时卡片是一块正常的横卡，
// 画面按横屏铺满，而不是「竖屏画面塞进横条」。
- (CGSize)visualSize {
    CGSize visual = SFVirtualScreenSize();
    if (visual.width > 1.0 && visual.height > 1.0) return visual;
    return [self spaceBounds].size;
}

// 内容要转多少度才会让用户「正着看」：设备角度减去窗口坐标空间自身的角度。
// 窗口本身绝不旋转（旋转窗口会带来方向反、半出屏、缩放按钮出屏一整串问题），
// 只把窗口里那一层 rotateHost 转过来，窗口始终是坐标空间里的正矩形。
- (CGFloat)contentAngle {
    CGFloat angle = SFContentRotationAngle() - [self spaceRotationAngle];
    CGFloat quarter = M_PI_2;
    CGFloat n = round(angle / quarter);
    return n * quarter;
}

// 卡片比例锁死内容视口比例，这样塞进去的 App 画面能正好填满，不会留黑边
- (CGFloat)heightPerWidth {
    CGSize visual = [self visualSize];
    if (visual.width <= 1.0 || visual.height <= 1.0) return 2.164;
    return visual.height / visual.width;
}

- (void)resetFrame {
    CGSize space = [self spaceBounds].size;      // 窗口所在坐标空间（通常竖着 393x852）
    CGSize visual = [self visualSize];           // 内容朝向的屏幕（横屏 852x393）
    if (space.width <= 1.0 || space.height <= 1.0) return;
    if (visual.width <= 1.0 || visual.height <= 1.0) visual = space;

    CGFloat angle = [self contentAngle];
    self.rotatedMode = (fabs(angle) > 0.001);
    self.rotationAngle = angle;

    CGFloat widthRatio = [SFPreferences floatForKey:@"SFWindowWidthRatio" fallback:SFWindowWidthRatio];
    CGFloat width  = floor(visual.width * widthRatio);
    CGFloat height = floor(width * visual.height / MAX(visual.width, 1.0));
    if (height > visual.height - 40.0) {
        height = MAX(SFWindowMinHeight, visual.height - 40.0);
        width = floor(height * visual.width / MAX(visual.height, 1.0));
    }
    width  = MAX(SFWindowMinWidth, width);
    height = MAX(SFWindowMinHeight, height);

    // 卡片逻辑尺寸 → 屏幕占地：内容是横着放的，宽高互换
    CGSize foot = (fabs(angle) > 0.001) ? CGSizeMake(height, width) : CGSizeMake(width, height);

    // 占地必须完整落在当前屏幕空间里（横屏时这一步就是「自动缩小」，不再有半出屏）
    CGFloat maxWidth  = space.width - 16.0;
    CGFloat maxHeight = space.height - 16.0;
    if (foot.width > maxWidth || foot.height > maxHeight) {
        CGFloat k = MIN(maxWidth / MAX(foot.width, 1.0), maxHeight / MAX(foot.height, 1.0));
        foot.width  = floor(foot.width * k);
        foot.height = floor(foot.height * k);
    }

    CGFloat originX = space.width - foot.width - 12.0;
    CGFloat originY = SFTopInset() + 14.0 + self.levelOffset * SFCascadeOffset;
    if (originY + foot.height > space.height - 24.0) {
        originY = MAX(12.0, space.height - foot.height - 30.0);
    }
    originX = MIN(MAX(12.0, originX), MAX(12.0, space.width - foot.width - 12.0));
    originY = MIN(MAX(12.0, originY), MAX(12.0, space.height - foot.height - 12.0));

    self.transform = CGAffineTransformIdentity;
    self.frame = CGRectMake(originX, originY, foot.width, foot.height);
}

// App 画面按整屏尺寸渲染。卡片比例和屏幕一致时，等比缩放刚好铺满，没有任何黑边。
- (void)updateContentLayout {
    UIView *content = self.sceneHost.contentView;
    if (!content) return;

    CGSize box = _sceneContainer.bounds.size;
    if (box.width <= 1 || box.height <= 1) return;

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

    CGFloat angle = [self contentAngle];
    BOOL angleChanged = (fabs(angle - self.lastAngle) > 0.001);
    if (CGSizeEqualToSize(space, self.lastSpaceSize) && !angleChanged) return;

    BOOL first = CGSizeEqualToSize(self.lastSpaceSize, CGSizeZero);
    self.lastSpaceSize = space;
    self.lastAngle = angle;
    if (first) return;

    self.relayouting = YES;
    [self resetFrame];
    self.lastSpaceSize = [self spaceBounds].size;
    self.lastAngle = [self contentAngle];
    [self updateContentLayout];
    self.relayouting = NO;
}

#pragma mark - 坐标空间换算

// 窗口所在坐标空间 ↔ 真实屏幕坐标空间。两者可能差 90°/180°
// （SpringBoard 的场景空间会跟着方向转，卡片却应该始终贴在看得见的屏幕上）。
- (id<UICoordinateSpace>)sceneSpace {
    UIWindowScene *scene = self.windowScene ?: SFSpringBoardWindowScene();
    return scene.coordinateSpace ?: self.screen.coordinateSpace;
}

- (CGRect)screenRectForFrame:(CGRect)frame {
    id<UICoordinateSpace> sceneSpace = [self sceneSpace];
    if (!sceneSpace || !self.screen) return frame;
    return [sceneSpace convertRect:frame toCoordinateSpace:self.screen.coordinateSpace];
}

- (CGRect)frameForScreenRect:(CGRect)rect {
    id<UICoordinateSpace> sceneSpace = [self sceneSpace];
    if (!sceneSpace || !self.screen) return rect;
    return [sceneSpace convertRect:rect fromCoordinateSpace:self.screen.coordinateSpace];
}

// 场景空间相对屏幕空间的旋转角（0 / ±90° / 180°），给诊断用
- (CGFloat)spaceRotationAngle {
    id<UICoordinateSpace> sceneSpace = [self sceneSpace];
    if (!sceneSpace || !self.screen) return 0.0;
    id<UICoordinateSpace> screenSpace = self.screen.coordinateSpace;
    CGPoint o  = [sceneSpace convertPoint:CGPointZero fromCoordinateSpace:screenSpace];
    CGPoint ux = [sceneSpace convertPoint:CGPointMake(1.0, 0.0) fromCoordinateSpace:screenSpace];
    return atan2(ux.y - o.y, ux.x - o.x);
}

// 把窗口夹进「看得见的屏幕」：先换到屏幕坐标里夹，再换回去。
// 这样不管场景空间怎么转，整块卡片都完整可见，也拖不出屏幕。
- (CGRect)clampedFrame:(CGRect)frame {
    CGRect space = [self spaceBounds];
    if (space.size.width < 2.0 || space.size.height < 2.0) return frame;

    CGFloat margin = 8.0;
    CGFloat maxWidth  = MAX(space.size.width - margin * 2.0, 60.0);
    CGFloat maxHeight = MAX(space.size.height - margin * 2.0, 60.0);
    CGFloat width = frame.size.width, height = frame.size.height;
    if (width > maxWidth || height > maxHeight) {
        CGFloat k = MIN(maxWidth / MAX(width, 1.0), maxHeight / MAX(height, 1.0));
        width  = floor(width * k);
        height = floor(height * k);
    }
    CGFloat x = MIN(MAX(frame.origin.x, margin), MAX(margin, space.size.width - width - margin));
    CGFloat y = MIN(MAX(frame.origin.y, margin), MAX(margin, space.size.height - height - margin));
    return CGRectMake(x, y, width, height);
}

- (void)setFrame:(CGRect)frame {
    [super setFrame:[self clampedFrame:frame]];
    [self applyHostGeometry];
    [self layoutChrome];
}

// 窗口只是「占地盒子」，始终是坐标空间里的正矩形；卡片躺在 rotateHost 里按需转 90°。
// 这样窗口的 frame 就是可直接夹取/拖动/算缩放按钮位置的矩形，不用做任何旋转换算。
- (void)applyHostGeometry {
    CGSize foot = self.bounds.size;
    if (foot.width <= 0 || foot.height <= 0) return;

    CGFloat angle = [self contentAngle];
    CGSize logical = (fabs(angle) > 0.001) ? CGSizeMake(foot.height, foot.width) : foot;
    self.cardLogicalSize = logical;

    _rotateHost.transform = CGAffineTransformIdentity;
    _rotateHost.bounds = CGRectMake(0, 0, logical.width, logical.height);
    _rotateHost.center = CGPointMake(foot.width / 2.0, foot.height / 2.0);
    _rotateHost.transform = CGAffineTransformMakeRotation(angle);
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

// 屏幕坐标里的位移换算成「窗口自身坐标」里的位移。
// 旋转后窗口坐标空间可能和屏幕方向差了 90°或 180°，直接拿屏幕位移加 frame.origin
// 就会出现「往上拖反而往下走、往左拖反而往右走」。这里用两个单位向量换算，方向和旋转都自动对齐。
- (CGPoint)windowDeltaForScreenDelta:(CGPoint)screenDelta {
    id<UICoordinateSpace> sceneSpace = [self sceneSpace];
    if (!sceneSpace || !self.screen) return screenDelta;
    id<UICoordinateSpace> screenSpace = self.screen.coordinateSpace;
    // 两个空间尺寸一致时就是同一个方向，直接原样用（避免任何角度算错导致方向反）
    CGSize a = sceneSpace.bounds.size, b = screenSpace.bounds.size;
    if (fabs(a.width - b.width) < 1.0 && fabs(a.height - b.height) < 1.0) return screenDelta;
    CGPoint origin = [sceneSpace convertPoint:CGPointZero fromCoordinateSpace:screenSpace];
    CGPoint unitX  = [sceneSpace convertPoint:CGPointMake(1.0, 0.0) fromCoordinateSpace:screenSpace];
    CGPoint unitY  = [sceneSpace convertPoint:CGPointMake(0.0, 1.0) fromCoordinateSpace:screenSpace];
    CGFloat ax = unitX.x - origin.x, ay = unitX.y - origin.y;
    CGFloat bx = unitY.x - origin.x, by = unitY.y - origin.y;
    return CGPointMake(screenDelta.x * ax + screenDelta.y * bx,
                       screenDelta.x * ay + screenDelta.y * by);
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
            CGPoint delta = [self windowDeltaForScreenDelta:CGPointMake(point.x - self.panStartPoint.x,
                                                                        point.y - self.panStartPoint.y)];
            CGRect frame = self.panStartFrame;
            frame.origin.x += delta.x;
            frame.origin.y += delta.y;
            self.frame = frame;   // 边界由 clampedFrame 统一夹，手指往哪拖卡片就往哪走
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

// 松手贴边：全部在窗口自己的坐标空间里算（不再做屏幕↔场景换算，换算错一次就是「弹回原位」）
- (void)snapToEdge {
    CGRect space = [self spaceBounds];
    if (space.size.width < 2.0) return;

    CGRect f = self.frame;
    CGFloat margin = 8.0;
    CGFloat leftGap  = f.origin.x - margin;
    CGFloat rightGap = space.size.width - margin - CGRectGetMaxX(f);
    if (MIN(leftGap, rightGap) < 0.0 || MIN(leftGap, rightGap) > 32.0) return;

    CGFloat targetX = (leftGap < rightGap) ? margin : space.size.width - f.size.width - margin;
    if (fabs(targetX - f.origin.x) < 0.5) return;
    [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionCurveEaseOut
                     animations:^{
        CGRect target = self.frame;
        target.origin.x = targetX;
        self.frame = target;
    } completion:nil];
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
            CGRect space = [self spaceBounds];
            CGRect frame = self.frame;
            CGPoint screenDelta = CGPointMake(point.x - self.panStartPoint.x,
                                              point.y - self.panStartPoint.y);
            CGPoint windowDelta = [self windowDeltaForScreenDelta:screenDelta];

            // 屏幕位移换算到「卡片逻辑方向」：横着放时逻辑 x 轴躺在屏幕 y 轴上
            CGFloat angle = [self contentAngle];
            CGFloat dx = windowDelta.x, dy = windowDelta.y;
            if (fabs(angle) > 0.001) {
                dx = windowDelta.y;
                dy = -windowDelta.x;
            }

            CGFloat perWidth = [self heightPerWidth];             // 高 / 宽（内容朝向）
            CGFloat delta = (fabs(dx) >= fabs(dy)) ? dx : dy / MAX(perWidth, 0.001);

            CGSize logical = self.cardLogicalSize;
            CGFloat width  = MAX(SFWindowMinWidth, logical.width + delta);
            CGFloat height = MAX(SFWindowMinHeight, width * perWidth);
            CGSize foot = (fabs(angle) > 0.001) ? CGSizeMake(height, width) : CGSizeMake(width, height);

            // 别让卡片长到屏幕外
            CGFloat maxWidth  = space.size.width - frame.origin.x - 8.0;
            CGFloat maxHeight = space.size.height - frame.origin.y - 8.0;
            if (foot.width > maxWidth || foot.height > maxHeight) {
                CGFloat k = MIN(maxWidth / MAX(foot.width, 1.0), maxHeight / MAX(foot.height, 1.0));
                if (k < 1.0) {
                    foot.width  = floor(foot.width * k);
                    foot.height = floor(foot.height * k);
                }
            }
            foot.width  = MAX(60.0, foot.width);
            foot.height = MAX(60.0, foot.height);
            frame.size = foot;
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
    self.hidden = NO;
    self.alpha = 0.0;
    self.transform = CGAffineTransformMakeScale(0.94, 0.94);
    [UIView animateWithDuration:0.16 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.alpha = 1.0;
        self.transform = CGAffineTransformIdentity;
    } completion:nil];

    [self startScene];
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
