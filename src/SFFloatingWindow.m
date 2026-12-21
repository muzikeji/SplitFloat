#import "SFFloatingWindow.h"
#import "SFSceneHost.h"
#import "SFSceneRegistry.h"
#import "SFPreferences.h"
#import "SFUtil.h"
#import "SFConfig.h"

static const CGFloat SFStripHeight = 30.0;
static const CGFloat SFMinimizeHitSize = 44.0;
static const CGFloat SFCornerHitSize = 48.0;

@interface SFFloatingWindow ()
@property (nonatomic, strong, readwrite) SFAppInfo *appInfo;
@property (nonatomic, strong) SFSceneHost *sceneHost;

@property (nonatomic, strong) UIView *cardView;
@property (nonatomic, strong) UIView *sceneContainer;
@property (nonatomic, strong) UIView *topStrip;
@property (nonatomic, strong) UIView *grabber;
@property (nonatomic, strong) UIImageView *miniIcon;
@property (nonatomic, strong) UILabel *miniLabel;
@property (nonatomic, strong) UIView *minimizeHit;
@property (nonatomic, strong) UIView *cornerHandle;
@property (nonatomic, strong) UIImageView *cornerGlyph;
@property (nonatomic, strong) UIView *loadingView;
@property (nonatomic, strong) UILabel *hintLabel;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;

@property (nonatomic) CGRect panStartFrame;
@property (nonatomic) CGPoint panStartPoint;
@property (nonatomic) BOOL started;
@property (nonatomic) BOOL minimized;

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

    _cardView = [[UIView alloc] initWithFrame:self.bounds];
    _cardView.backgroundColor = [UIColor colorWithWhite:0.06 alpha:1.0];
    _cardView.layer.cornerRadius = 22.0;
    _cardView.layer.cornerCurve = kCACornerCurveContinuous;
    _cardView.layer.masksToBounds = YES;
    _cardView.layer.borderWidth = 0.5;
    _cardView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.12].CGColor;
    [host addSubview:_cardView];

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

    _loadingView = [[UIView alloc] initWithFrame:_sceneContainer.bounds];
    _loadingView.backgroundColor = [UIColor clearColor];
    _loadingView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_sceneContainer addSubview:_loadingView];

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

    _cornerGlyph = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"arrow.down.right"]];
    _cornerGlyph.tintColor = [UIColor colorWithWhite:1.0 alpha:0.45];
    _cornerGlyph.contentMode = UIViewContentModeBottomRight;
    _cornerGlyph.frame = CGRectMake(10, 10, 22, 22);
    _cornerGlyph.alpha = 0.0;
    [_cornerHandle addSubview:_cornerGlyph];
}

- (void)layoutChrome {
    _cardView.frame = self.bounds;
    _sceneContainer.frame = _cardView.bounds;

    CGFloat width = self.bounds.size.width;
    CGFloat height = self.bounds.size.height;
    _topStrip.frame = CGRectMake(0, 0, width, SFStripHeight);
    _grabber.center = CGPointMake(width / 2.0, 9.0);
    _minimizeHit.frame = CGRectMake(width - SFMinimizeHitSize, 0, SFMinimizeHitSize, SFStripHeight);
    _miniLabel.frame = CGRectMake(28, 0, MAX(width - 28 - SFMinimizeHitSize - 6, 20), SFStripHeight);
    _loadingView.frame = _sceneContainer.bounds;
    _cornerHandle.frame = CGRectMake(width - SFCornerHitSize, height - SFCornerHitSize,
                                     SFCornerHitSize, SFCornerHitSize);
    _hintLabel.frame = CGRectMake(18, CGRectGetMidY(_loadingView.bounds) - 42,
                                  _loadingView.bounds.size.width - 36, 110);
    _spinner.center = CGPointMake(_loadingView.bounds.size.width / 2.0,
                                  CGRectGetMidY(_loadingView.bounds) - 68);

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

- (void)resetFrame {
    CGSize screen = SFScreenBounds().size;
    CGFloat widthRatio  = [SFPreferences floatForKey:@"SFWindowWidthRatio" fallback:SFWindowWidthRatio];
    CGFloat heightRatio = [SFPreferences floatForKey:@"SFWindowHeightRatio" fallback:SFWindowHeightRatio];
    CGFloat width  = floor(screen.width  * widthRatio);
    CGFloat height = floor(screen.height * heightRatio);
    CGFloat originX = screen.width - width - 12.0;
    CGFloat originY = SFTopInset() + 14.0 + self.levelOffset * SFCascadeOffset;

    if (originY + height > screen.height - 40.0) {
        originY = MAX(SFTopInset() + 10.0, screen.height - height - 60.0);
    }
    self.frame = CGRectMake(originX, originY, width, height);
}

- (void)setFrame:(CGRect)frame {
    [super setFrame:frame];
    [self layoutChrome];
}

// App 画面按整屏尺寸渲染，这里等比缩放塞进卡片，避免它按小窗尺寸重新排版（也就没有黑边）
- (void)updateContentLayout {
    UIView *content = self.sceneHost.contentView;
    if (!content) return;

    CGSize screen = SFScreenBounds().size;
    CGSize box = _sceneContainer.bounds.size;
    if (screen.width <= 1 || screen.height <= 1 || box.width <= 1 || box.height <= 1) return;

    CGFloat scale = MIN(box.width / screen.width, box.height / screen.height);
    content.transform = CGAffineTransformIdentity;
    content.bounds = CGRectMake(0, 0, screen.width, screen.height);
    content.center = CGPointMake(box.width / 2.0, box.height / 2.0);
    content.transform = CGAffineTransformMakeScale(scale, scale);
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

    UILongPressGestureRecognizer *twoFingerClose =
        [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleTwoFingerClose:)];
    twoFingerClose.numberOfTouchesRequired = 2;
    twoFingerClose.minimumPressDuration = 0.35;
    [_cardView addGestureRecognizer:twoFingerClose];

    UITapGestureRecognizer *retryTap = [[UITapGestureRecognizer alloc] initWithTarget:self
                                                                              action:@selector(handleRetryTap:)];
    [_hintLabel addGestureRecognizer:retryTap];
}

- (CGPoint)locationInReferenceSpace:(UIGestureRecognizer *)gesture {
    UIView *reference = SFFixedReferenceView();
    if (reference) return [gesture locationInView:reference];
    return [gesture locationInView:nil];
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
            CGSize screen = SFScreenBounds().size;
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
    CGSize screen = SFScreenBounds().size;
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
            [UIView animateWithDuration:0.15 animations:^{ self.cornerGlyph.alpha = 0.9; }];
            break;
        }

        case UIGestureRecognizerStateChanged: {
            CGSize screen = SFScreenBounds().size;
            CGRect frame = self.panStartFrame;
            CGFloat width  = frame.size.width  + (point.x - self.panStartPoint.x);
            CGFloat height = frame.size.height + (point.y - self.panStartPoint.y);
            width  = MAX(SFWindowMinWidth,  MIN(width,  screen.width  - frame.origin.x - 8.0));
            height = MAX(SFWindowMinHeight, MIN(height, screen.height - frame.origin.y - 8.0));
            frame.size = CGSizeMake(width, height);
            self.frame = frame;
            break;
        }

        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled: {
            [UIView animateWithDuration:0.25 animations:^{ self.cornerGlyph.alpha = 0.0; }];
            break;
        }

        default:
            break;
    }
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
    [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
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
