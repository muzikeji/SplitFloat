#import "SFMinimizedIconWindow.h"
#import "SFUtil.h"
#import "SFConfig.h"

static const CGFloat SFIconSize = 52.0;
static const CGFloat SFIconGap  = 10.0;

@interface SFMinimizedIconWindow ()
@property (nonatomic, strong, readwrite) SFAppInfo *appInfo;
@property (nonatomic, strong) UIButton *button;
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

    _button = [UIButton buttonWithType:UIButtonTypeCustom];
    _button.frame = CGRectMake(0, 0, SFIconSize, SFIconSize);
    _button.layer.cornerRadius = 15.0;
    _button.layer.cornerCurve = kCACornerCurveContinuous;
    _button.clipsToBounds = YES;
    _button.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    UIImage *icon = appInfo.icon ?: [SFAppInfo iconForBundleIdentifier:appInfo.bundleIdentifier];
    [_button setImage:icon forState:UIControlStateNormal];
    _button.imageView.contentMode = UIViewContentModeScaleAspectFit;
    [_button addTarget:self action:@selector(handleTap) forControlEvents:UIControlEventTouchUpInside];
    self.rootViewController.view.layer.shadowColor = [UIColor blackColor].CGColor;
    self.rootViewController.view.layer.shadowOpacity = 0.35;
    self.rootViewController.view.layer.shadowRadius = 12.0;
    self.rootViewController.view.layer.shadowOffset = CGSizeMake(0, 4);
    [self.rootViewController.view addSubview:_button];

    self.hidden = YES;
    return self;
}

- (void)layoutInSlot {
    CGSize screen = SFScreenBounds().size;
    CGFloat margin = 12.0;
    CGFloat x = self.alignRight ? screen.width - SFIconSize - margin : margin;
    CGFloat y = SFTopInset() + margin + self.slot * (SFIconSize + SFIconGap);
    self.frame = CGRectMake(x, y, SFIconSize, SFIconSize);
}

- (void)present {
    [self layoutInSlot];
    self.hidden = NO;
    self.alpha = 0.0;
    self.transform = CGAffineTransformMakeScale(0.6, 0.6);
    [UIView animateWithDuration:0.22 delay:0 usingSpringWithDamping:0.72 initialSpringVelocity:0.4
                        options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.alpha = 1.0;
        self.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)handleTap {
    if (self.onTap) self.onTap(self);
}

- (void)remove {
    [UIView animateWithDuration:0.15 animations:^{
        self.alpha = 0.0;
        self.transform = CGAffineTransformMakeScale(0.7, 0.7);
    } completion:^(BOOL finished) {
        self.hidden = YES;
        @try { self.windowScene = nil; } @catch (NSException *e) {}
        self.rootViewController = nil;
    }];
}

@end
