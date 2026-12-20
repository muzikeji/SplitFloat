#import "SFSettingsViewController.h"
#import "SFPreferences.h"
#import "SFConfig.h"
#import "SFUtil.h"
#import <objc/runtime.h>

// 和设置面板（prefs bundle）共用同一批 key，两边改的是同一份数据
static NSString *const kKeyWidthRatio      = @"SFWindowWidthRatio";
static NSString *const kKeyHeightRatio     = @"SFWindowHeightRatio";
static NSString *const kKeyEdgeHandle      = @"SFEnableEdgeHandle";
static NSString *const kKeyEdgeAlpha       = @"SFEdgeHandleAlpha";
static NSString *const kKeySummonGesture   = @"SFEnableSummonGesture";
static NSString *const kKeySummonTouch     = @"SFSummonTouchCount";
static NSString *const kKeyExternalLayer   = @"SFEnableExternalLayerWindow";
static NSString *const kKeyHighLevel       = @"SFHighWindowLevel";
static NSString *const kKeyKillOnClose     = @"SFKillAppOnClose";

@interface SFSettingsViewController ()
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UIStackView *stack;
@property (nonatomic, strong) NSMutableArray<UILabel *> *valueLabels;
@end

@implementation SFSettingsViewController

- (void)viewDidLoad {
    [super viewDidLoad];

    self.view.backgroundColor = [UIColor colorWithWhite:0.07 alpha:0.97];

    UILabel *title = [[UILabel alloc] init];
    title.text = @"SplitFloat 设置";
    title.font = [UIFont systemFontOfSize:22 weight:UIFontWeightBold];
    title.textColor = [UIColor whiteColor];

    UIButton *done = [UIButton buttonWithType:UIButtonTypeSystem];
    [done setTitle:@"完成" forState:UIControlStateNormal];
    done.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    [done addTarget:self action:@selector(handleDone) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[title, done]];
    header.axis = UILayoutConstraintAxisHorizontal;
    header.alignment = UIStackViewAlignmentCenter;
    header.distribution = UIStackViewDistributionEqualSpacing;

    self.valueLabels = [NSMutableArray array];

    self.stack = [[UIStackView alloc] init];
    self.stack.axis = UILayoutConstraintAxisVertical;
    self.stack.spacing = 14.0;
    self.stack.alignment = UIStackViewAlignmentFill;

    [self.stack addArrangedSubview:[self sectionLabel:@"小窗尺寸"]];

    [self.stack addArrangedSubview:[self sliderRow:@"宽度占屏比" key:kKeyWidthRatio
                                             from:0.30 to:0.95
                                         fallback:SFWindowWidthRatio isPercent:YES]];
    [self.stack addArrangedSubview:[self sliderRow:@"高度占屏比" key:kKeyHeightRatio
                                             from:0.30 to:0.95
                                         fallback:SFWindowHeightRatio isPercent:YES]];

    [self.stack addArrangedSubview:[self sectionLabel:@"右缘把手"]];

    [self.stack addArrangedSubview:[self switchRow:@"显示右缘把手" key:kKeyEdgeHandle fallback:YES]];
    [self.stack addArrangedSubview:[self sliderRow:@"把手透明度" key:kKeyEdgeAlpha
                                             from:0.05 to:1.0
                                         fallback:SFEdgeHandleAlpha isPercent:YES]];

    [self.stack addArrangedSubview:[self sectionLabel:@"唤出手势"]];

    [self.stack addArrangedSubview:[self switchRow:@"多指双击唤出" key:kKeySummonGesture fallback:YES]];
    [self.stack addArrangedSubview:[self segmentedRow:@"双击手指数" key:kKeySummonTouch fallback:3]];

    [self.stack addArrangedSubview:[self sectionLabel:@"行为"]];

    [self.stack addArrangedSubview:[self switchRow:@"键盘 / 相机等外部图层" key:kKeyExternalLayer fallback:YES]];
    [self.stack addArrangedSubview:[self switchRow:@"小窗压过系统弹窗" key:kKeyHighLevel fallback:YES]];
    [self.stack addArrangedSubview:[self switchRow:@"关闭小窗时结束 App" key:kKeyKillOnClose fallback:NO]];

    UIButton *reset = [UIButton buttonWithType:UIButtonTypeSystem];
    [reset setTitle:@"恢复默认值" forState:UIControlStateNormal];
    [reset setTitleColor:[UIColor colorWithRed:1.0 green:0.45 blue:0.45 alpha:1.0]
                forState:UIControlStateNormal];
    reset.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    reset.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    [reset addTarget:self action:@selector(handleReset) forControlEvents:UIControlEventTouchUpInside];
    [self.stack addArrangedSubview:reset];

    self.scrollView = [[UIScrollView alloc] init];
    self.scrollView.alwaysBounceVertical = YES;
    [self.scrollView addSubview:self.stack];

    [self.view addSubview:header];
    [self.view addSubview:self.scrollView];

    header.translatesAutoresizingMaskIntoConstraints = NO;
    self.scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    self.stack.translatesAutoresizingMaskIntoConstraints = NO;

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [header.topAnchor constraintEqualToAnchor:safe.topAnchor constant:14.0],
        [header.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:20.0],
        [header.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-20.0],

        [self.scrollView.topAnchor constraintEqualToAnchor:header.bottomAnchor constant:16.0],
        [self.scrollView.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [self.scrollView.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [self.scrollView.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],

        [self.stack.topAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.topAnchor constant:8.0],
        [self.stack.bottomAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.bottomAnchor
                                                constant:-40.0],
        [self.stack.leadingAnchor constraintEqualToAnchor:self.scrollView.frameLayoutGuide.leadingAnchor
                                                 constant:20.0],
        [self.stack.trailingAnchor constraintEqualToAnchor:self.scrollView.frameLayoutGuide.trailingAnchor
                                                  constant:-20.0],
    ]];
}

#pragma mark - 行构造

- (UILabel *)sectionLabel:(NSString *)text {
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    label.textColor = [UIColor colorWithWhite:1.0 alpha:0.45];
    return label;
}

- (UIView *)sliderRow:(NSString *)title
                  key:(NSString *)key
                 from:(double)minValue
                   to:(double)maxValue
             fallback:(double)fallback
          isPercent:(BOOL)percent {
    UILabel *name = [[UILabel alloc] init];
    name.text = title;
    name.font = [UIFont systemFontOfSize:15];
    name.textColor = [UIColor whiteColor];

    UILabel *value = [[UILabel alloc] init];
    value.font = [UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightMedium];
    value.textColor = [UIColor colorWithWhite:1.0 alpha:0.6];
    value.textAlignment = NSTextAlignmentRight;

    UISlider *slider = [[UISlider alloc] init];
    slider.minimumValue = (float)minValue;
    slider.maximumValue = (float)maxValue;
    CGFloat current = [SFPreferences floatForKey:key fallback:fallback];
    slider.value = (float)MAX(minValue, MIN(current, maxValue));
    slider.tag = (NSInteger)self.valueLabels.count;
    [slider addTarget:self action:@selector(handleSlider:) forControlEvents:UIControlEventValueChanged];

    // 把 key 和百分比格式挂在 slider 上，避免用字符串字典
    objc_setAssociatedObject(slider, "SFKey", key, OBJC_ASSOCIATION_COPY_NONATOMIC);
    objc_setAssociatedObject(slider, "SFPercent", @(percent), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    value.text = percent ? [NSString stringWithFormat:@"%.0f%%", slider.value * 100.0]
                         : [NSString stringWithFormat:@"%.2f", slider.value];
    [self.valueLabels addObject:value];

    UIStackView *top = [[UIStackView alloc] initWithArrangedSubviews:@[name, value]];
    top.axis = UILayoutConstraintAxisHorizontal;
    top.distribution = UIStackViewDistributionEqualSpacing;

    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[top, slider]];
    row.axis = UILayoutConstraintAxisVertical;
    row.spacing = 2.0;
    return row;
}

- (UIView *)switchRow:(NSString *)title key:(NSString *)key fallback:(BOOL)fallback {
    UILabel *name = [[UILabel alloc] init];
    name.text = title;
    name.font = [UIFont systemFontOfSize:15];
    name.textColor = [UIColor whiteColor];

    UISwitch *toggle = [[UISwitch alloc] init];
    toggle.onTintColor = [UIColor colorWithRed:0.28 green:0.62 blue:1.0 alpha:1.0];
    toggle.on = [SFPreferences boolForKey:key fallback:fallback];
    objc_setAssociatedObject(toggle, "SFKey", key, OBJC_ASSOCIATION_COPY_NONATOMIC);
    [toggle addTarget:self action:@selector(handleSwitch:) forControlEvents:UIControlEventValueChanged];

    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[name, toggle]];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.alignment = UIStackViewAlignmentCenter;
    row.distribution = UIStackViewDistributionEqualSpacing;
    return row;
}

- (UIView *)segmentedRow:(NSString *)title key:(NSString *)key fallback:(NSInteger)fallback {
    UILabel *name = [[UILabel alloc] init];
    name.text = title;
    name.font = [UIFont systemFontOfSize:15];
    name.textColor = [UIColor whiteColor];

    UISegmentedControl *segmented = [[UISegmentedControl alloc] initWithItems:@[@"2 指", @"3 指", @"4 指"]];
    NSInteger count = [SFPreferences integerForKey:key fallback:fallback];
    segmented.selectedSegmentIndex = MAX(0, MIN(count - 2, 2));
    objc_setAssociatedObject(segmented, "SFKey", key, OBJC_ASSOCIATION_COPY_NONATOMIC);
    [segmented addTarget:self action:@selector(handleSegment:) forControlEvents:UIControlEventValueChanged];

    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[name, segmented]];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.alignment = UIStackViewAlignmentCenter;
    row.distribution = UIStackViewDistributionEqualSpacing;
    return row;
}

#pragma mark - 事件

- (void)handleSlider:(UISlider *)slider {
    NSString *key = objc_getAssociatedObject(slider, "SFKey");
    BOOL percent = [objc_getAssociatedObject(slider, "SFPercent") boolValue];
    if (key.length == 0) return;

    [SFPreferences setFloat:(CGFloat)slider.value forKey:key];

    NSInteger index = slider.tag;
    if (index >= 0 && index < (NSInteger)self.valueLabels.count) {
        self.valueLabels[index].text = percent
            ? [NSString stringWithFormat:@"%.0f%%", slider.value * 100.0]
            : [NSString stringWithFormat:@"%.2f", slider.value];
    }
}

- (void)handleSwitch:(UISwitch *)toggle {
    NSString *key = objc_getAssociatedObject(toggle, "SFKey");
    if (key.length == 0) return;
    [SFPreferences setBool:toggle.isOn forKey:key];
    SFLog(@"设置 %@ = %d", key, toggle.isOn);
}

- (void)handleSegment:(UISegmentedControl *)segmented {
    NSString *key = objc_getAssociatedObject(segmented, "SFKey");
    if (key.length == 0) return;
    NSInteger touches = segmented.selectedSegmentIndex + 2;
    [SFPreferences setFloat:(CGFloat)touches forKey:key];
    SFLog(@"设置 %@ = %ld", key, (long)touches);
}

- (void)handleReset {
    for (NSString *key in @[kKeyWidthRatio, kKeyHeightRatio, kKeyEdgeHandle, kKeyEdgeAlpha,
                            kKeySummonGesture, kKeySummonTouch, kKeyExternalLayer,
                            kKeyHighLevel, kKeyKillOnClose]) {
        [SFPreferences removeValueForKey:key];
    }
    SFLog(@"设置已恢复默认");
    [self handleDone];
}

- (void)handleDone {
    if (self.onDismiss) self.onDismiss();
}

@end
