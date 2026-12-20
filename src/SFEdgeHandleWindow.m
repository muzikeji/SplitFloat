#import "SFEdgeHandleWindow.h"
#import "SFWindowManager.h"
#import "SFUtil.h"
#import "SFPreferences.h"
#import "SFConfig.h"

@interface SFEdgeHandleWindow ()
@property (nonatomic, strong) UIView *pill;
@property (nonatomic) CGPoint panStartCenter;
@property (nonatomic) CGPoint panStartPoint;
@end

@implementation SFEdgeHandleWindow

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
    CGRect frame = CGRectMake(screen.width - SFEdgeHandleWidth - SFEdgeHandleRightInset,
                              (screen.height - SFEdgeHandleHeight) / 2.0,
                              SFEdgeHandleWidth + 8.0,
                              SFEdgeHandleHeight);

    UIWindowScene *windowScene = SFActiveWindowScene();
    if (windowScene) {
        self = [super initWithWindowScene:windowScene];
    } else {
        self = [super initWithFrame:frame];
    }
    if (!self) return nil;

    self.frame = frame;
    self.windowLevel = SFWindowLevelHandle;
    self.backgroundColor = [UIColor clearColor];
    self.rootViewController = [[UIViewController alloc] init];
    self.rootViewController.view.backgroundColor = [UIColor clearColor];
    self.hidden = YES;

    [self buildPill];
    return self;
}

- (void)buildPill {
    _pill = [[UIView alloc] initWithFrame:CGRectMake(8, 0, SFEdgeHandleWidth, SFEdgeHandleHeight)];
    _pill.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.16];
    _pill.layer.cornerRadius = SFEdgeHandleWidth / 2.0;
    _pill.layer.borderWidth = 0.5;
    _pill.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
    _pill.userInteractionEnabled = NO;
    [self.rootViewController.view addSubview:_pill];

    UIImageView *glyph = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.left"]];
    glyph.tintColor = [UIColor colorWithWhite:1.0 alpha:0.75];
    glyph.contentMode = UIViewContentModeCenter;
    glyph.alpha = 0.9;
    glyph.frame = _pill.bounds;
    glyph.tag = 2001;
    [_pill addSubview:glyph];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self
                                                                        action:@selector(handleTap:)];
    [self addGestureRecognizer:tap];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                                         action:@selector(handlePan:)];
    [self addGestureRecognizer:pan];
}

- (void)install {
    [self applyPreferences];
    SFLog(@"侧边把手已就位");
}

- (void)applyPreferences {
    BOOL enabled = [SFPreferences boolForKey:@"SFEnableEdgeHandle" fallback:SFEnableEdgeHandle];
    CGFloat alpha = [SFPreferences floatForKey:@"SFEdgeHandleAlpha" fallback:SFEdgeHandleAlpha];

    self.hidden = !enabled;
    self.alpha = MAX(0.05, MIN(alpha, 1.0));
}

- (void)uninstall {
    self.hidden = YES;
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
    UIView *reference = SFFixedReferenceView();
    CGPoint point = reference ? [gesture locationInView:reference] : [gesture locationInView:nil];

    switch (gesture.state) {
        case UIGestureRecognizerStateBegan:
            self.panStartCenter = self.center;
            self.panStartPoint = point;
            break;

        case UIGestureRecognizerStateChanged: {
            CGFloat screenHeight = SFScreenBounds().size.height;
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
            [UIView animateWithDuration:0.25 animations:^{
                self.alpha = SFEdgeHandleAlpha;
            }];
            break;
        }

        default:
            break;
    }
}

@end
