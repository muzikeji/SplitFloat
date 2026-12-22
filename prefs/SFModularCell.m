#import "SFModularCell.h"
#import "SFTheme.h"

#pragma mark - Hero

@implementation SFHeroCell {
    UIView *_hero;
    CAGradientLayer *_gradient;
    UIView *_iconBox;
    UIImageView *_iconView;
    UILabel *_titleLabel;
    UILabel *_subtitleLabel;
    UILabel *_chipVersion;
    UILabel *_chipEnabled;
    UILabel *_chipLicense;
}

- (UILabel *)chipWithText:(NSString *)text {
    UILabel *chip = [[UILabel alloc] initWithFrame:CGRectZero];
    chip.text = text;
    chip.font = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
    chip.textColor = [UIColor whiteColor];
    chip.textAlignment = NSTextAlignmentCenter;
    chip.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.22];
    chip.layer.cornerRadius = 11.0;
    chip.layer.cornerCurve = kCACornerCurveContinuous;
    chip.clipsToBounds = YES;
    [_hero addSubview:chip];
    return chip;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style
             reuseIdentifier:(NSString *)identifier
                   specifier:(PSSpecifier *)specifier {
    self = [super initWithStyle:style reuseIdentifier:identifier specifier:specifier];
    if (!self) return nil;
    self.backgroundColor = [UIColor clearColor];
    self.contentView.backgroundColor = [UIColor clearColor];
    self.selectionStyle = UITableViewCellSelectionStyleNone;

    _hero = [[UIView alloc] initWithFrame:CGRectZero];
    _hero.layer.cornerRadius = 22.0;
    _hero.layer.cornerCurve = kCACornerCurveContinuous;
    _hero.clipsToBounds = YES;
    [self.contentView addSubview:_hero];

    _gradient = [CAGradientLayer layer];
    _gradient.colors = @[ (id)SFThemeColor(@"#FF6FA8", SFAccentPink()).CGColor,
                          (id)SFThemeColor(@"#B06BFF", SFAccentPurple()).CGColor ];
    _gradient.startPoint = CGPointMake(0.0, 0.0);
    _gradient.endPoint = CGPointMake(1.0, 1.2);
    [_hero.layer addSublayer:_gradient];

    _iconBox = [[UIView alloc] initWithFrame:CGRectZero];
    _iconBox.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.22];
    _iconBox.layer.cornerRadius = 14.0;
    _iconBox.layer.cornerCurve = kCACornerCurveContinuous;
    [_hero addSubview:_iconBox];

    _iconView = [[UIImageView alloc] initWithImage:SFThemeIcon(@"rectangle.on.rectangle.angled", [UIColor whiteColor], 26.0, UIFontWeightSemibold)];
    _iconView.contentMode = UIViewContentModeScaleAspectFit;
    [_iconBox addSubview:_iconView];

    _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _titleLabel.text = @"MuziSplit";
    _titleLabel.font = [UIFont systemFontOfSize:23 weight:UIFontWeightBold];
    _titleLabel.textColor = [UIColor whiteColor];
    [_hero addSubview:_titleLabel];

    _subtitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _subtitleLabel.text = @"悬浮多窗口 · 实时小窗 · 键盘相机可用";
    _subtitleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    _subtitleLabel.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.88];
    [_hero addSubview:_subtitleLabel];

    _chipVersion = [self chipWithText:@"v3.9.0"];
    _chipEnabled = [self chipWithText:@"已启用"];
    _chipLicense = [self chipWithText:@"未激活"];
    return self;
}

- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier {
    [super refreshCellContentsWithSpecifier:specifier];
    NSString *version = [specifier propertyForKey:@"SFHeroVersion"];
    if (version.length) _chipVersion.text = [@"v" stringByAppendingString:version];
    BOOL activated = [[specifier propertyForKey:@"SFHeroActivated"] boolValue];
    _chipLicense.text = activated ? @"已授权" : @"未激活";
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _hero.frame = CGRectMake(SF_CARD_INSET, 6.0,
                             self.bounds.size.width - SF_CARD_INSET * 2,
                             self.bounds.size.height - 12.0);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _gradient.frame = _hero.bounds;
    [CATransaction commit];

    CGFloat pad = 18.0;
    _iconBox.frame = CGRectMake(pad, pad, 46.0, 46.0);
    _iconView.frame = CGRectInset(_iconBox.bounds, 10.0, 10.0);

    CGFloat textX = CGRectGetMaxX(_iconBox.frame) + 12.0;
    CGFloat textWidth = _hero.bounds.size.width - textX - pad;
    _titleLabel.frame = CGRectMake(textX, pad + 1.0, textWidth, 28.0);
    _subtitleLabel.frame = CGRectMake(textX, CGRectGetMaxY(_titleLabel.frame) + 2.0, textWidth, 16.0);

    CGFloat chipY = _hero.bounds.size.height - pad - 22.0;
    CGFloat x = pad;
    for (UILabel *chip in @[ _chipVersion, _chipEnabled, _chipLicense ]) {
        CGFloat width = [chip sizeThatFits:CGSizeMake(CGFLOAT_MAX, 22.0)].width + 20.0;
        chip.frame = CGRectMake(x, chipY, width, 22.0);
        x += width + 8.0;
    }
}

@end

#pragma mark - 分区标题（独立一行，卡片之外）

@implementation SFHeaderCell {
    UIView *_badge;
    UILabel *_sectionLabel;
}

- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier {
    [super refreshCellContentsWithSpecifier:specifier];
    self.backgroundColor = [UIColor clearColor];
    self.contentView.backgroundColor = [UIColor clearColor];
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.textLabel.hidden = YES;

    if (!_sectionLabel) {
        _sectionLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _sectionLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightBold];
        [self.contentView addSubview:_sectionLabel];
    }
    NSString *icon = [specifier propertyForKey:@"SFIcon"];
    UIColor *accent = [specifier propertyForKey:@"SFAccent"] ?: SFAccentBlue();
    if (icon.length) {
        if (_badge) [_badge removeFromSuperview];
        _badge = SFThemeIconBadge(icon, accent, NULL);
        _badge.frame = CGRectMake(0, 0, 20.0, 20.0);
        _badge.layer.cornerRadius = 6.0;
        [self.contentView addSubview:_badge];
    }
    _sectionLabel.text = [specifier name];
    _sectionLabel.textColor = accent;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat y = self.bounds.size.height - 24.0;
    _badge.frame = CGRectMake(SF_CARD_INSET + 4.0, y, 20.0, 20.0);
    _sectionLabel.frame = CGRectMake(SF_CARD_INSET + 28.0, y,
                                     self.bounds.size.width - SF_CARD_INSET * 2 - 28.0, 20.0);
}

@end

#pragma mark - 通用图标行

@implementation SFModularCell {
    UIView *_badge;
    UILabel *_titleLabel;
    UILabel *_subtitleLabel;
    UILabel *_valueLabel;
    UIImageView *_chevron;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style
             reuseIdentifier:(NSString *)identifier
                   specifier:(PSSpecifier *)specifier {
    self = [super initWithStyle:style reuseIdentifier:identifier specifier:specifier];
    if (!self) return nil;
    self.backgroundColor = [UIColor clearColor];
    self.contentView.backgroundColor = [UIColor clearColor];
    self.textLabel.hidden = YES;
    self.detailTextLabel.hidden = YES;

    _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _titleLabel.font = [UIFont systemFontOfSize:16.5];
    _titleLabel.textColor = [UIColor labelColor];
    [self.contentView addSubview:_titleLabel];

    _subtitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _subtitleLabel.font = [UIFont systemFontOfSize:12];
    _subtitleLabel.textColor = [UIColor secondaryLabelColor];
    _subtitleLabel.numberOfLines = 1;
    [self.contentView addSubview:_subtitleLabel];

    _valueLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _valueLabel.font = [UIFont systemFontOfSize:14.5];
    _valueLabel.textColor = [UIColor secondaryLabelColor];
    _valueLabel.textAlignment = NSTextAlignmentRight;
    [self.contentView addSubview:_valueLabel];

    _chevron = [[UIImageView alloc] initWithImage:SFThemeIcon(@"chevron.right", [UIColor tertiaryLabelColor], 13.0, UIFontWeightSemibold)];
    [self.contentView addSubview:_chevron];
    SFThemeCardInCell(self);
    return self;
}

- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier {
    [super refreshCellContentsWithSpecifier:specifier];
    NSString *icon = [specifier propertyForKey:@"SFIcon"];
    UIColor *accent = [specifier propertyForKey:@"SFAccent"] ?: SFAccentBlue();
    if (_badge) { [_badge removeFromSuperview]; _badge = nil; }
    if (icon.length) {
        _badge = SFThemeIconBadge(icon, accent, NULL);
        [self.contentView addSubview:_badge];
    }
    _titleLabel.text = [specifier name];
    _subtitleLabel.text = [specifier propertyForKey:@"SFSubtitle"];
    _subtitleLabel.hidden = (_subtitleLabel.text.length == 0);
    _valueLabel.text = [specifier propertyForKey:@"SFValue"];

    BOOL isButton = ([specifier propertyForKey:@"SFButton"] != nil);
    _titleLabel.textColor = isButton ? accent : [UIColor labelColor];
    _chevron.hidden = !([specifier propertyForKey:@"SFChevron"] != nil);
    self.selectionStyle = ([specifier propertyForKey:@"SFAction"] || isButton)
        ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    UIView *card = SFThemeCardInCell(self);
    SFThemeLayoutCard(self, card, nil);

    CGFloat left = SF_CARD_INSET + SF_CARD_INNER;
    CGFloat centerY = self.bounds.size.height / 2.0;
    _badge.frame = CGRectMake(left, centerY - SF_ICON_SIZE / 2.0, SF_ICON_SIZE, SF_ICON_SIZE);

    CGFloat textX = left + (_badge ? SF_ICON_SIZE + SF_ICON_TEXT_GAP : 0.0);
    CGFloat rightPad = SF_CARD_INSET + SF_CARD_INNER + (_chevron.hidden ? 0.0 : 16.0);
    CGFloat valueWidth = _valueLabel.text.length ? [_valueLabel sizeThatFits:CGSizeMake(220.0, 20.0)].width : 0.0;
    CGFloat textWidth = MAX(0.0, self.bounds.size.width - textX - rightPad - (valueWidth > 0 ? valueWidth + 8.0 : 0.0));

    if (_subtitleLabel.hidden) {
        _titleLabel.frame = CGRectMake(textX, centerY - 11.0, textWidth, 22.0);
        _subtitleLabel.frame = CGRectZero;
    } else {
        _titleLabel.frame = CGRectMake(textX, centerY - 21.0, textWidth, 22.0);
        _subtitleLabel.frame = CGRectMake(textX, centerY + 1.0, textWidth, 16.0);
    }
    _valueLabel.frame = CGRectMake(self.bounds.size.width - rightPad - valueWidth, centerY - 10.0, valueWidth, 20.0);
    _chevron.frame = CGRectMake(self.bounds.size.width - SF_CARD_INSET - SF_CARD_INNER - 8.0,
                                centerY - 7.0, 9.0, 14.0);
}

@end

#pragma mark - 图标开关

@implementation SFModularSwitchCell {
    UIView *_badge;
    UILabel *_titleLabel;
    UISwitch *_toggle;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style
             reuseIdentifier:(NSString *)identifier
                   specifier:(PSSpecifier *)specifier {
    self = [super initWithStyle:style reuseIdentifier:identifier specifier:specifier];
    if (!self) return nil;
    self.backgroundColor = [UIColor clearColor];
    self.contentView.backgroundColor = [UIColor clearColor];
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.textLabel.hidden = YES;

    _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _titleLabel.font = [UIFont systemFontOfSize:16.5];
    _titleLabel.textColor = [UIColor labelColor];
    [self.contentView addSubview:_titleLabel];

    _toggle = [[UISwitch alloc] initWithFrame:CGRectZero];
    [_toggle addTarget:self action:@selector(toggleChanged:) forControlEvents:UIControlEventValueChanged];
    [self.contentView addSubview:_toggle];
    SFThemeCardInCell(self);
    return self;
}

- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier {
    [super refreshCellContentsWithSpecifier:specifier];
    NSString *icon = [specifier propertyForKey:@"SFIcon"];
    UIColor *accent = [specifier propertyForKey:@"SFAccent"] ?: SFAccentBlue();
    if (_badge) { [_badge removeFromSuperview]; _badge = nil; }
    if (icon.length) {
        _badge = SFThemeIconBadge(icon, accent, NULL);
        [self.contentView addSubview:_badge];
    }
    _titleLabel.text = [specifier name];
    _toggle.onTintColor = accent;

    id value = nil;
    @try { value = [specifier performGetter]; } @catch (__unused NSException *e) {}
    if (!value) value = [specifier propertyForKey:@"default"];
    _toggle.on = [value boolValue];
    [self setNeedsLayout];
}

- (void)toggleChanged:(UISwitch *)toggle {
    @try { [self.specifier performSetterWithValue:@(toggle.isOn)]; } @catch (__unused NSException *e) {}
}

- (void)layoutSubviews {
    [super layoutSubviews];
    UIView *card = SFThemeCardInCell(self);
    SFThemeLayoutCard(self, card, nil);

    CGFloat left = SF_CARD_INSET + SF_CARD_INNER;
    CGFloat centerY = self.bounds.size.height / 2.0;
    _badge.frame = CGRectMake(left, centerY - SF_ICON_SIZE / 2.0, SF_ICON_SIZE, SF_ICON_SIZE);

    CGSize toggleSize = _toggle.bounds.size;
    if (toggleSize.width < 1) toggleSize = CGSizeMake(51.0, 31.0);
    CGFloat toggleX = self.bounds.size.width - SF_CARD_INSET - SF_CARD_INNER - toggleSize.width;
    _toggle.frame = CGRectMake(toggleX, centerY - toggleSize.height / 2.0, toggleSize.width, toggleSize.height);

    CGFloat textX = left + (_badge ? SF_ICON_SIZE + SF_ICON_TEXT_GAP : 0.0);
    _titleLabel.frame = CGRectMake(textX, centerY - 11.0, MAX(0.0, toggleX - textX - 10.0), 22.0);
}

@end

#pragma mark - 图标滑杆

@implementation SFModularSliderCell {
    UIView *_badge;
    UILabel *_titleLabel;
    UILabel *_valueLabel;
    UISlider *_slider;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style
             reuseIdentifier:(NSString *)identifier
                   specifier:(PSSpecifier *)specifier {
    self = [super initWithStyle:style reuseIdentifier:identifier specifier:specifier];
    if (!self) return nil;
    self.backgroundColor = [UIColor clearColor];
    self.contentView.backgroundColor = [UIColor clearColor];
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.textLabel.hidden = YES;

    _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _titleLabel.font = [UIFont systemFontOfSize:16.5];
    _titleLabel.textColor = [UIColor labelColor];
    [self.contentView addSubview:_titleLabel];

    _valueLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _valueLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightMedium];
    _valueLabel.textColor = [UIColor secondaryLabelColor];
    _valueLabel.textAlignment = NSTextAlignmentRight;
    [self.contentView addSubview:_valueLabel];

    _slider = [[UISlider alloc] initWithFrame:CGRectZero];
    [_slider addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];
    [self.contentView addSubview:_slider];
    SFThemeCardInCell(self);
    return self;
}

- (double)intervalOfSpecifier:(PSSpecifier *)specifier {
    double interval = [[specifier propertyForKey:@"interval"] doubleValue];
    return interval > 0 ? interval : 0.0;
}

- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier {
    [super refreshCellContentsWithSpecifier:specifier];
    NSString *icon = [specifier propertyForKey:@"SFIcon"];
    UIColor *accent = [specifier propertyForKey:@"SFAccent"] ?: SFAccentBlue();
    if (_badge) { [_badge removeFromSuperview]; _badge = nil; }
    if (icon.length) {
        _badge = SFThemeIconBadge(icon, accent, NULL);
        [self.contentView addSubview:_badge];
    }
    _titleLabel.text = [specifier name];
    _slider.minimumTrackTintColor = accent;
    _slider.maximumTrackTintColor = [accent colorWithAlphaComponent:0.18];
    _slider.minimumValue = [[specifier propertyForKey:@"min"] floatValue];
    _slider.maximumValue = [[specifier propertyForKey:@"max"] floatValue];

    id value = nil;
    @try { value = [specifier performGetter]; } @catch (__unused NSException *e) {}
    if (!value) value = [specifier propertyForKey:@"default"];
    _slider.value = [value floatValue];
    [self updateValueLabel];
    [self setNeedsLayout];
}

- (NSString *)formattedValue:(double)value {
    double interval = [self intervalOfSpecifier:self.specifier];
    if (interval >= 1.0) return [NSString stringWithFormat:@"%.0f", value];
    if (interval >= 0.1) return [NSString stringWithFormat:@"%.1f", value];
    return [NSString stringWithFormat:@"%.2f", value];
}

- (void)updateValueLabel {
    _valueLabel.text = [self formattedValue:_slider.value];
}

- (void)sliderChanged:(UISlider *)slider {
    double interval = [self intervalOfSpecifier:self.specifier];
    double value = slider.value;
    if (interval > 0) value = round(value / interval) * interval;
    slider.value = (float)value;
    [self updateValueLabel];
    @try { [self.specifier performSetterWithValue:@(value)]; } @catch (__unused NSException *e) {}
}

- (void)layoutSubviews {
    [super layoutSubviews];
    UIView *card = SFThemeCardInCell(self);
    SFThemeLayoutCard(self, card, nil);

    CGFloat left = SF_CARD_INSET + SF_CARD_INNER;
    CGFloat rightPad = SF_CARD_INSET + SF_CARD_INNER;
    _badge.frame = CGRectMake(left, 12.0, SF_ICON_SIZE, SF_ICON_SIZE);

    CGFloat textX = left + (_badge ? SF_ICON_SIZE + SF_ICON_TEXT_GAP : 0.0);
    _titleLabel.frame = CGRectMake(textX, 12.0, self.bounds.size.width - textX - rightPad - 52.0, 22.0);
    _valueLabel.frame = CGRectMake(self.bounds.size.width - rightPad - 48.0, 13.0, 48.0, 20.0);
    _slider.frame = CGRectMake(textX - 2.0, CGRectGetMaxY(_titleLabel.frame) + 4.0,
                               self.bounds.size.width - textX - rightPad - 6.0, 30.0);
}

@end

#pragma mark - 图标分段

@implementation SFModularSegmentCell {
    UIView *_badge;
    UILabel *_titleLabel;
    UISegmentedControl *_segment;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style
             reuseIdentifier:(NSString *)identifier
                   specifier:(PSSpecifier *)specifier {
    self = [super initWithStyle:style reuseIdentifier:identifier specifier:specifier];
    if (!self) return nil;
    self.backgroundColor = [UIColor clearColor];
    self.contentView.backgroundColor = [UIColor clearColor];
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.textLabel.hidden = YES;

    _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _titleLabel.font = [UIFont systemFontOfSize:16.5];
    _titleLabel.textColor = [UIColor labelColor];
    [self.contentView addSubview:_titleLabel];

    _segment = [[UISegmentedControl alloc] initWithFrame:CGRectZero];
    [_segment addTarget:self action:@selector(segmentChanged:) forControlEvents:UIControlEventValueChanged];
    [self.contentView addSubview:_segment];
    SFThemeCardInCell(self);
    return self;
}

- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier {
    [super refreshCellContentsWithSpecifier:specifier];
    NSString *icon = [specifier propertyForKey:@"SFIcon"];
    UIColor *accent = [specifier propertyForKey:@"SFAccent"] ?: SFAccentBlue();
    if (_badge) { [_badge removeFromSuperview]; _badge = nil; }
    if (icon.length) {
        _badge = SFThemeIconBadge(icon, accent, NULL);
        [self.contentView addSubview:_badge];
    }
    _titleLabel.text = [specifier name];

    NSArray *values = [specifier propertyForKey:@"SFValues"];
    NSArray *titles = [specifier propertyForKey:@"SFTitles"];
    if (![titles isKindOfClass:[NSArray class]]) titles = values;
    [_segment removeAllSegments];
    for (NSInteger i = 0; i < (NSInteger)titles.count; i++) {
        [_segment insertSegmentWithTitle:[titles[i] description] atIndex:(NSUInteger)i animated:NO];
    }
    _segment.selectedSegmentTintColor = [UIColor secondarySystemGroupedBackgroundColor];
    _segment.backgroundColor = [accent colorWithAlphaComponent:0.15];

    id current = nil;
    @try { current = [specifier performGetter]; } @catch (__unused NSException *e) {}
    NSInteger index = [values isKindOfClass:[NSArray class]] ? (NSInteger)[values indexOfObject:current] : NSNotFound;
    if (index == NSNotFound || index >= (NSInteger)titles.count) {
        id fallback = [specifier propertyForKey:@"default"];
        index = [values isKindOfClass:[NSArray class]] ? (NSInteger)[values indexOfObject:fallback] : NSNotFound;
    }
    if (index != NSNotFound && index < (NSInteger)titles.count) _segment.selectedSegmentIndex = index;
    [self setNeedsLayout];
}

- (void)segmentChanged:(UISegmentedControl *)segment {
    NSArray *values = [self.specifier propertyForKey:@"SFValues"];
    NSInteger index = segment.selectedSegmentIndex;
    if (index < 0 || index >= (NSInteger)values.count) return;
    @try { [self.specifier performSetterWithValue:values[index]]; } @catch (__unused NSException *e) {}
}

- (void)layoutSubviews {
    [super layoutSubviews];
    UIView *card = SFThemeCardInCell(self);
    SFThemeLayoutCard(self, card, nil);

    CGFloat left = SF_CARD_INSET + SF_CARD_INNER;
    CGFloat rightPad = SF_CARD_INSET + SF_CARD_INNER;
    _badge.frame = CGRectMake(left, 10.0, SF_ICON_SIZE, SF_ICON_SIZE);
    CGFloat textX = left + (_badge ? SF_ICON_SIZE + SF_ICON_TEXT_GAP : 0.0);
    _titleLabel.frame = CGRectMake(textX, 12.0, self.bounds.size.width - textX - rightPad, 22.0);
    _segment.frame = CGRectMake(textX, CGRectGetMaxY(_titleLabel.frame) + 6.0,
                                self.bounds.size.width - textX - rightPad, 32.0);
}

@end
