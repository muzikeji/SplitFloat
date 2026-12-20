#import "SFDiagnosticsViewController.h"
#import "SFDiagnostics.h"
#import "SFSceneRegistry.h"
#import "SFUtil.h"
#import "SFConfig.h"

@interface SFDiagnosticsViewController ()
@property (nonatomic, strong) UITextView *textView;
@property (nonatomic, strong) UILabel *statusLabel;
@end

@implementation SFDiagnosticsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0.06 alpha:0.98];

    UILabel *title = [[UILabel alloc] init];
    title.text = @"SplitFloat 自检";
    title.font = [UIFont systemFontOfSize:20 weight:UIFontWeightBold];
    title.textColor = [UIColor whiteColor];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"关闭" forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    [close addTarget:self action:@selector(handleClose) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[title, close]];
    header.axis = UILayoutConstraintAxisHorizontal;
    header.alignment = UIStackViewAlignmentCenter;
    header.distribution = UIStackViewDistributionEqualSpacing;

    UIButton *refresh = [self actionButton:@"重新探测" action:@selector(runProbe)];
    UIButton *copy = [self actionButton:@"复制全部" action:@selector(copyAll)];

    UIStackView *actions = [[UIStackView alloc] initWithArrangedSubviews:@[refresh, copy]];
    actions.axis = UILayoutConstraintAxisHorizontal;
    actions.spacing = 10.0;
    actions.distribution = UIStackViewDistributionFillEqually;

    self.statusLabel = [[UILabel alloc] init];
    self.statusLabel.font = [UIFont systemFontOfSize:12];
    self.statusLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.5];
    self.statusLabel.numberOfLines = 2;
    self.statusLabel.text = @"把这张截图发我，就能定位为什么没有画面";

    self.textView = [[UITextView alloc] init];
    self.textView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.06];
    self.textView.layer.cornerRadius = 10.0;
    self.textView.textColor = [UIColor colorWithWhite:0.92 alpha:1.0];
    self.textView.font = [UIFont monospacedSystemFontOfSize:11.5 weight:UIFontWeightRegular];
    self.textView.editable = NO;
    self.textView.textContainerInset = UIEdgeInsetsMake(10, 10, 10, 10);
    self.textView.alwaysBounceVertical = YES;

    [self.view addSubview:header];
    [self.view addSubview:actions];
    [self.view addSubview:self.statusLabel];
    [self.view addSubview:self.textView];

    header.translatesAutoresizingMaskIntoConstraints = NO;
    actions.translatesAutoresizingMaskIntoConstraints = NO;
    self.statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.textView.translatesAutoresizingMaskIntoConstraints = NO;

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [header.topAnchor constraintEqualToAnchor:safe.topAnchor constant:14.0],
        [header.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:20.0],
        [header.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-20.0],

        [actions.topAnchor constraintEqualToAnchor:header.bottomAnchor constant:14.0],
        [actions.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:20.0],
        [actions.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-20.0],
        [actions.heightAnchor constraintEqualToConstant:36.0],

        [self.statusLabel.topAnchor constraintEqualToAnchor:actions.bottomAnchor constant:10.0],
        [self.statusLabel.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:20.0],
        [self.statusLabel.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-20.0],

        [self.textView.topAnchor constraintEqualToAnchor:self.statusLabel.bottomAnchor constant:8.0],
        [self.textView.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:14.0],
        [self.textView.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-14.0],
        [self.textView.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-14.0],
    ]];

    [self runProbe];
}

- (UIButton *)actionButton:(NSString *)title action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    button.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    button.layer.cornerRadius = 8.0;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)runProbe {
    NSString *probe = [[SFDiagnostics shared] probeBundleIdentifier:self.bundleIdentifier];
    NSArray<NSString *> *lines = [[SFDiagnostics shared] lines];

    NSMutableString *text = [NSMutableString string];
    [text appendString:@"===== 场景探测 =====\n"];
    [text appendString:probe];
    [text appendString:@"\n\n===== 最近日志 =====\n"];
    NSUInteger start = lines.count > 60 ? lines.count - 60 : 0;
    for (NSUInteger i = start; i < lines.count; i++) {
        [text appendString:lines[i]];
        [text appendString:@"\n"];
    }
    self.textView.text = text;
    self.statusLabel.text = [NSString stringWithFormat:@"目标：%@", self.bundleIdentifier ?: @"(默认 com.tencent.xin)"];
}

- (void)copyAll {
    UIPasteboard *pasteboard = [UIPasteboard generalPasteboard];
    pasteboard.string = self.textView.text;
    self.statusLabel.text = @"已复制到剪贴板";
}

- (void)handleClose {
    if (self.onDismiss) self.onDismiss();
}

@end
