#import "SFFloatingWindow.h"
#import "SFSceneHost.h"
#import "SFSceneRegistry.h"
#import "SFPreferences.h"
#import "SFUtil.h"
#import "SFConfig.h"

@interface SFFloatingWindow ()
@property (nonatomic, strong, readwrite) SFAppInfo *appInfo;
@property (nonatomic, strong) SFSceneHost *sceneHost;

@property (nonatomic, strong) UIView *shadowView;
@property (nonatomic, strong) UIView *contentView;
@property (nonatomic, strong) UIView *titleBar;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIButton *closeButton;
@property (nonatomic, strong) UIButton *collapseButton;
@property (nonatomic, strong) UIButton *expandButton;
@property (nonatomic, strong) UIView *sceneContainer;
@property (nonatomic, strong) UIView *resizeHandle;
@property (nonatomic, strong) UILabel *hintLabel;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;

@property (nonatomic) CGRect expandedFrame;
@property (nonatomic) CGRect panStartFrame;
@property (nonatomic) CGPoint panStartPoint;
@property (nonatomic) BOOL collapsed;
@property (nonatomic) BOOL fullscreen;

- (void)handleLayersUpdated:(NSUInteger)count;
- (void)updateContentLayout;
@property (nonatomic) BOOL started;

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
    _shadowView = [[UIView alloc] init];
    _shadowView.backgroundColor = [UIColor blackColor];
    _shadowView.layer.cornerRadius = SFWindowCornerRadius;
    _shadowView.layer.shadowColor = [UIColor blackColor].CGColor;
    _shadowView.layer.shadowOpacity = 0.35;
    _shadowView.layer.shadowRadius = 18.0;
    _shadowView.layer.shadowOffset = CGSizeMake(0, 8);
    _shadowView.layer.masksToBounds = NO;
    [self.rootViewController.view addSubview:_shadowView];

    _contentView = [[UIView alloc] init];
    _contentView.backgroundColor = [UIColor blackColor];
    _contentView.layer.cornerRadius = SFWindowCornerRadius;
    _contentView.layer.masksToBounds = YES;
    [_shadowView addSubview:_contentView];

    _titleBar = [[UIView alloc] init];
    _titleBar.backgroundColor = [UIColor colorWithRed:0.11 green:0.11 blue:0.12 alpha:0.98];
    [_contentView addSubview:_titleBar];

    _iconView = [[UIImageView alloc] init];
    _iconView.contentMode = UIViewContentModeScaleAspectFit;
    _iconView.image = self.appInfo.icon ?: [SFAppInfo iconForBundleIdentifier:self.appInfo.bundleIdentifier];
    _iconView.layer.cornerRadius = 4.0;
    _iconView.layer.masksToBounds = YES;
    [_titleBar addSubview:_iconView];

    _titleLabel = [[UILabel alloc] init];
    _titleLabel.textColor = [UIColor colorWithWhite:0.95 alpha:1.0];
    _titleLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
    _titleLabel.text = self.appInfo.displayName ?: self.appInfo.bundleIdentifier;
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_titleBar addSubview:_titleLabel];

    _closeButton   = [self chromeButtonWithSymbol:@"xmark" action:@selector(handleCloseTap:)];
    _collapseButton = [self chromeButtonWithSymbol:@"minus" action:@selector(handleCollapseTap:)];
    _expandButton  = [self chromeButtonWithSymbol:@"arrow.up.left.and.arrow.down.right" action:@selector(handleExpandTap:)];
    [_titleBar addSubview:_closeButton];
    [_titleBar addSubview:_collapseButton];
    [_titleBar addSubview:_expandButton];

    _sceneContainer = [[UIView alloc] init];
    _sceneContainer.backgroundColor = [UIColor blackColor];
    _sceneContainer.clipsToBounds = YES;
    [_contentView addSubview:_sceneContainer];

    _hintLabel = [[UILabel alloc] init];
    _hintLabel.textColor = [UIColor colorWithWhite:0.75 alpha:1.0];
    _hintLabel.font = [UIFont systemFontOfSize:12.0];
    _hintLabel.numberOfLines = 0;
    _hintLabel.textAlignment = NSTextAlignmentCenter;
    _hintLabel.text = @"正在启动…";
    [_sceneContainer addSubview:_hintLabel];

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    _spinner.color = [UIColor colorWithWhite:0.8 alpha:1.0];
    [_spinner startAnimating];
    [_sceneContainer addSubview:_spinner];

    _resizeHandle = [[UIView alloc] init];
    _resizeHandle.backgroundColor = [UIColor clearColor];
    UIImageView *glyph = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"arrow.down.right"]];
    glyph.tintColor = [UIColor colorWithWhite:0.75 alpha:0.9];
    glyph.tag = 1001;
    glyph.contentMode = UIViewContentModeCenter;
    [_resizeHandle addSubview:glyph];
    [_contentView addSubview:_resizeHandle];
}

- (UIButton *)chromeButtonWithSymbol:(NSString *)symbol action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImage *image = [UIImage systemImageNamed:symbol];
    if (!image) image = [UIImage systemImageNamed:@"circle.fill"];
    UIImageSymbolConfiguration *config =
        [UIImageSymbolConfiguration configurationWithPointSize:10.0 weight:UIImageSymbolWeightBold];
    [button setImage:[image imageByApplyingSymbolConfiguration:config] forState:UIControlStateNormal];
    button.tintColor = [UIColor colorWithWhite:0.85 alpha:1.0];
    button.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.10];
    button.layer.cornerRadius = 9.0;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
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

    CGRect frame = CGRectMake(originX, originY, width, height);
    self.expandedFrame = frame;
    self.frame = frame;
    [self layoutChrome];
}

- (void)setFrame:(CGRect)frame {
    [super setFrame:frame];
    [self layoutChrome];
}

- (void)layoutChrome {
    _shadowView.frame = self.bounds;
    _contentView.frame = self.bounds;

    CGFloat width = self.bounds.size.width;
    CGFloat height = self.bounds.size.height;
    CGFloat barHeight = self.collapsed ? height : SFTitleBarHeight;

    _titleBar.frame = CGRectMake(0, 0, width, barHeight);
    _iconView.frame = CGRectMake(10, (barHeight - 16) / 2, 16, 16);
    _titleLabel.frame = CGRectMake(32, 0, MAX(width - 32 - 78, 20), barHeight);
    _closeButton.frame    = CGRectMake(width - 26, (barHeight - 18) / 2, 18, 18);
    _collapseButton.frame = CGRectMake(width - 48, (barHeight - 18) / 2, 18, 18);
    _expandButton.frame   = CGRectMake(width - 70, (barHeight - 18) / 2, 18, 18);

    _sceneContainer.frame = CGRectMake(0, barHeight, width, MAX(height - barHeight, 0));
    _hintLabel.frame = CGRectMake(18, 0, _sceneContainer.bounds.size.width - 36,
                                  _sceneContainer.bounds.size.height);
    _spinner.center = CGPointMake(_sceneContainer.bounds.size.width / 2,
                                  _sceneContainer.bounds.size.height / 2 - 26);

    _resizeHandle.frame = CGRectMake(width - SFResizeHandleSize, height - SFResizeHandleSize,
                                     SFResizeHandleSize, SFResizeHandleSize);
    UIView *glyph = [_resizeHandle viewWithTag:1001];
    glyph.frame = _resizeHandle.bounds;

    _sceneContainer.hidden = self.collapsed;
    _resizeHandle.hidden = self.collapsed;

    [self updateContentLayout];
}

// App 的内容是按整屏尺寸渲染的，这里等比缩放塞进小窗，避免它按小窗尺寸重新排版
- (void)updateContentLayout {
    UIView *content = _sceneHost.contentView;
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
    [_titleBar addGestureRecognizer:movePan];

    UIPanGestureRecognizer *resizePan = [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                                               action:@selector(handleResizePan:)];
    [_resizeHandle addGestureRecognizer:resizePan];

    UITapGestureRecognizer *doubleTap = [[UITapGestureRecognizer alloc] initWithTarget:self
                                                                               action:@selector(handleTitleDoubleTap:)];
    doubleTap.numberOfTapsRequired = 2;
    [_titleBar addGestureRecognizer:doubleTap];

    UITapGestureRecognizer *retryTap = [[UITapGestureRecognizer alloc] initWithTarget:self
                                                                             action:@selector(handleRetryTap:)];
    [_hintLabel addGestureRecognizer:retryTap];
    _hintLabel.userInteractionEnabled = YES;
}

- (CGPoint)locationInReferenceSpace:(UIGestureRecognizer *)gesture {
    UIView *reference = SFFixedReferenceView();
    if (reference) return [gesture locationInView:reference];
    return [gesture locationInView:nil];
}

- (void)handleMovePan:(UIPanGestureRecognizer *)gesture {
    CGPoint point = [self locationInReferenceSpace:gesture];

    switch (gesture.state) {
        case UIGestureRecognizerStateBegan:
            self.panStartFrame = self.frame;
            self.panStartPoint = point;
            [self bringToFront];
            break;

        case UIGestureRecognizerStateChanged: {
            CGSize screen = SFScreenBounds().size;
            CGRect frame = self.panStartFrame;
            frame.origin.x += point.x - self.panStartPoint.x;
            frame.origin.y += point.y - self.panStartPoint.y;

            // 允许贴边藏一半，但不允许整块飞出屏幕
            frame.origin.x = MAX(-frame.size.width + 70.0, MIN(frame.origin.x, screen.width - 70.0));
            frame.origin.y = MAX(SFTopInset() - 6.0, MIN(frame.origin.y, screen.height - 70.0));
            self.frame = frame;
            break;
        }

        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled:
            [self snapToEdge];
            if (!self.fullscreen) self.expandedFrame = self.frame;
            break;

        default:
            break;
    }
}

- (void)snapToEdge {
    CGSize screen = SFScreenBounds().size;
    CGRect frame = self.frame;
    CGFloat leftGap = frame.origin.x;
    CGFloat rightGap = screen.width - CGRectGetMaxX(frame);

    if (MIN(leftGap, rightGap) < SFSnapThreshold) {
        CGFloat targetX = (leftGap < rightGap) ? 10.0 : screen.width - frame.size.width - 10.0;
        frame.origin.x = targetX;
        [UIView animateWithDuration:0.22
                              delay:0
                            options:UIViewAnimationOptionCurveEaseOut
                         animations:^{
            self.frame = frame;
        } completion:nil];
    }
}

- (void)handleResizePan:(UIPanGestureRecognizer *)gesture {
    CGPoint point = [self locationInReferenceSpace:gesture];

    switch (gesture.state) {
        case UIGestureRecognizerStateBegan:
            self.panStartFrame = self.frame;
            self.panStartPoint = point;
            [self bringToFront];
            break;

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
        case UIGestureRecognizerStateCancelled:
            if (!self.fullscreen) self.expandedFrame = self.frame;
            break;

        default:
            break;
    }
}

- (void)handleTitleDoubleTap:(UITapGestureRecognizer *)gesture {
    [self toggleCollapsed];
}

- (void)handleRetryTap:(UITapGestureRecognizer *)gesture {
    if (_sceneHost && _sceneHost.contentView.subviews.count == 0) [self reload];
}

#pragma mark - 按钮

- (void)handleCloseTap:(UIButton *)sender {
    [self dismiss];
    if (self.onClose) self.onClose(self);
}

- (void)handleCollapseTap:(UIButton *)sender {
    [self toggleCollapsed];
}

// 「放大」= 交给 App 自己原生全屏显示，而不是把小窗撑到满屏
- (void)handleExpandTap:(UIButton *)sender {
    NSString *bundleIdentifier = self.appInfo.bundleIdentifier;
    SFLog(@"%@ 请求切回原生显示", bundleIdentifier);
    if (self.onOpenNative) {
        self.onOpenNative(self);
    } else {
        [SFSceneRegistry openNatively:bundleIdentifier];
    }
}

- (void)toggleCollapsed {
    self.collapsed = !self.collapsed;

    if (self.collapsed) {
        if (!self.fullscreen) self.expandedFrame = self.frame;
        CGRect frame = self.frame;
        frame.size.height = SFTitleBarHeight;
        self.frame = frame;
    } else {
        CGRect frame = self.frame;
        frame.size = self.expandedFrame.size;
        if (CGRectGetMaxY(frame) > SFScreenBounds().size.height - 20.0) {
            frame.origin.y = MAX(SFTopInset(), SFScreenBounds().size.height - frame.size.height - 40.0);
        }
        self.frame = frame;
    }
    [self layoutChrome];
}

// 兼容旧调用：现在「放大」一律走原生显示
- (void)toggleFullscreen {
    [self handleExpandTap:nil];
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
    [UIView animateWithDuration:0.18 animations:^{
        self.alpha = 1.0;
    }];

    [self startScene];
}

- (void)startScene {
    _sceneHost = [[SFSceneHost alloc] initWithBundleIdentifier:self.appInfo.bundleIdentifier];
    __weak typeof(self) weakWindow = self;
    _sceneHost.onLayersUpdated = ^(NSUInteger count) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakWindow handleLayersUpdated:count];
        });
    };

    _hintLabel.hidden = NO;
    _hintLabel.text = @"正在启动…";
    [_spinner startAnimating];
    _spinner.hidden = NO;

    __weak typeof(self) weakSelf = self;
    [_sceneHost startWithCompletion:^(BOOL ok, NSString *message) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            [self handleSceneStartResult:ok message:message];
        });
    }];
}

- (void)handleLayersUpdated:(NSUInteger)count {
    UIView *content = _sceneHost.contentView;
    if (count > 0 && content) {
        if (content.superview != _sceneContainer) [_sceneContainer addSubview:content];
        [self updateContentLayout];
        [_sceneContainer bringSubviewToFront:_hintLabel];
        _hintLabel.hidden = YES;
        [_spinner stopAnimating];
        _spinner.hidden = YES;
        return;
    }
    if (_sceneContainer.subviews.count <= 2) {
        _hintLabel.hidden = NO;
        [_sceneContainer bringSubviewToFront:_hintLabel];
        _hintLabel.text = @"场景已拿到，但还没有图层\nApp 可能被系统挂起了，点这里重试";
    }
}

- (void)handleSceneStartResult:(BOOL)ok message:(NSString *)message {
    [_spinner stopAnimating];
    _spinner.hidden = YES;

    UIView *content = _sceneHost.contentView;
    if (ok && content && content.subviews.count > 0) {
        _sceneContainer.backgroundColor = [UIColor blackColor];
        if (content.superview != _sceneContainer) {
            [_sceneContainer addSubview:content];
        }
        [self updateContentLayout];
        [_sceneContainer bringSubviewToFront:_hintLabel];
        _hintLabel.hidden = YES;
        SFLog(@"%@ 已在小窗中运行（%lu 层）", self.appInfo.bundleIdentifier,
              (unsigned long)content.subviews.count);
        return;
    }

    _hintLabel.hidden = NO;
    [_sceneContainer bringSubviewToFront:_hintLabel];
    NSString *detail = message;
    if (!detail.length) {
        detail = (content && content.subviews.count == 0)
            ? @"场景拿到了但没有任何图层，App 可能还没渲染完成"
            : @"未知错误";
    }
    _hintLabel.text = [NSString stringWithFormat:@"启动失败\n%@\n\n点这里重试", detail];
    SFLog(@"%@ 小窗启动失败: %@", self.appInfo.bundleIdentifier, detail);
}

- (void)reload {
    [_sceneHost stop];
    _sceneHost = nil;
    for (UIView *sub in [_sceneContainer.subviews copy]) {
        if (sub != _hintLabel && sub != _spinner) [sub removeFromSuperview];
    }
    [self startScene];
}

- (void)bringToFront {
    self.hidden = NO;
    // manager 会在需要时统一重排层级，这里先把自己抬到当前最高
    UIWindow *highest = nil;
    for (UIWindow *window in SFAllWindows()) {
        if (window == self) continue;
        if ([window isKindOfClass:[SFFloatingWindow class]] && window.windowLevel >= self.windowLevel) {
            highest = window;
        }
    }
    if (highest) self.windowLevel = highest.windowLevel + 1.0;
}

- (void)dismiss {
    if (_sceneHost) [_sceneHost stop];
    _sceneHost = nil;

    self.hidden = YES;
    self.alpha = 0.0;
    @try {
        self.windowScene = nil;
    } @catch (NSException *e) {
        // 老系统不允许置空，忽略
    }
    self.rootViewController = nil;
    SFLog(@"小窗关闭 %@", self.appInfo.bundleIdentifier);
}

- (void)dealloc {
    SFLog(@"SFFloatingWindow dealloc %@", self.appInfo.bundleIdentifier);
}

@end
