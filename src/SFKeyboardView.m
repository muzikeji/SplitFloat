#import "SFKeyboardView.h"

static const NSInteger kSFKeyBackspace = 8001;
static const NSInteger kSFKeyToLetters = 8002;
static const NSInteger kSFKeyToNumbers = 8003;
static const NSInteger kSFKeyClear     = 8004;
static const NSInteger kSFKeyDone      = 8005;

static const CGFloat SFKeyHeight = 40.0;
static const CGFloat SFKeyGapX   = 6.0;
static const CGFloat SFKeyGapY   = 8.0;
static const CGFloat SFKeyInset  = 6.0;
static const CGFloat SFKeyTop    = 8.0;

@interface SFKeyboardView ()
@property (nonatomic, strong) UIView *letterPad;
@property (nonatomic, strong) UIView *numberPad;
@property (nonatomic, strong) NSArray<NSArray<UIButton *> *> *letterRows;
@property (nonatomic, strong) NSArray<NSArray<UIButton *> *> *numberRows;
@end

@implementation SFKeyboardView

+ (CGFloat)preferredHeight {
    return SFKeyTop + 4.0 * SFKeyHeight + 3.0 * SFKeyGapY + 10.0;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;

    self.backgroundColor = [UIColor clearColor];
    self.layer.cornerRadius = 20.0;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    self.clipsToBounds = YES;

    UIBlurEffect *effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterialDark];
    UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:effect];
    blur.frame = self.bounds;
    blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self addSubview:blur];

    _letterPad = [[UIView alloc] initWithFrame:self.bounds];
    _letterPad.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self addSubview:_letterPad];

    _numberPad = [[UIView alloc] initWithFrame:self.bounds];
    _numberPad.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _numberPad.hidden = YES;
    [self addSubview:_numberPad];

    [self buildLetterPad];
    [self buildNumberPad];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.letterPad.frame = self.bounds;
    self.numberPad.frame = self.bounds;
    [self layoutRows:self.letterRows];
    [self layoutRows:self.numberRows];
}

#pragma mark - 按键工厂

- (UIButton *)keyWithTitle:(NSString *)title fontSize:(CGFloat)size tag:(NSInteger)tag {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:[UIColor colorWithWhite:1.0 alpha:0.96] forState:UIControlStateNormal];
    button.titleLabel.font = (tag == kSFKeyDone)
        ? [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold]
        : [UIFont systemFontOfSize:size weight:UIFontWeightMedium];
    button.backgroundColor = (tag == kSFKeyDone)
        ? [UIColor colorWithRed:0.16 green:0.55 blue:1.0 alpha:0.85]
        : [UIColor colorWithWhite:1.0 alpha:0.14];
    button.layer.cornerRadius = 8.0;
    button.layer.cornerCurve = kCACornerCurveContinuous;
    button.tag = tag;
    [button addTarget:self action:@selector(handleKey:) forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (BOOL)isWideKey:(UIButton *)key {
    return key.tag == kSFKeyBackspace || key.tag == kSFKeyToLetters ||
           key.tag == kSFKeyToNumbers || key.tag == kSFKeyDone || key.tag == kSFKeyClear;
}

- (void)layoutRows:(NSArray<NSArray<UIButton *> *> *)rows {
    CGFloat width = self.bounds.size.width - SFKeyInset * 2.0;
    if (width <= 0) return;

    for (NSInteger rowIndex = 0; rowIndex < (NSInteger)rows.count; rowIndex++) {
        NSArray<UIButton *> *keys = rows[rowIndex];
        if (keys.count == 0) continue;

        CGFloat wideCount = 0;
        for (UIButton *key in keys) if ([self isWideKey:key]) wideCount += 1.0;
        CGFloat totalGap = SFKeyGapX * (keys.count - 1);
        CGFloat unit = (width - totalGap) / MAX(1.0, keys.count + wideCount * 0.5);

        CGFloat x = SFKeyInset;
        CGFloat y = SFKeyTop + rowIndex * (SFKeyHeight + SFKeyGapY);
        for (UIButton *key in keys) {
            CGFloat keyWidth = [self isWideKey:key] ? unit * 1.5 : unit;
            key.frame = CGRectMake(x, y, keyWidth, SFKeyHeight);
            x += keyWidth + SFKeyGapX;
        }
    }
}

#pragma mark - 两套键盘

- (void)buildLetterPad {
    NSArray<NSArray<NSString *> *> *rows = @[@[@"q",@"w",@"e",@"r",@"t",@"y",@"u",@"i",@"o",@"p"],
                                             @[@"a",@"s",@"d",@"f",@"g",@"h",@"j",@"k",@"l"],
                                             @[@"z",@"x",@"c",@"v",@"b",@"n",@"m"]];
    NSMutableArray<NSArray<UIButton *> *> *built = [NSMutableArray array];

    for (NSInteger i = 0; i < rows.count; i++) {
        NSMutableArray<UIButton *> *keys = [NSMutableArray array];
        for (NSString *title in rows[i]) {
            UIButton *key = [self keyWithTitle:title fontSize:17.0 tag:0];
            [_letterPad addSubview:key];
            [keys addObject:key];
        }
        if (i == 2) {
            UIButton *backspace = [self keyWithTitle:@"⌫" fontSize:17.0 tag:kSFKeyBackspace];
            [_letterPad addSubview:backspace];
            [keys addObject:backspace];
        }
        [built addObject:keys];
    }

    UIButton *toNumbers = [self keyWithTitle:@"123" fontSize:14.0 tag:kSFKeyToNumbers];
    UIButton *clear = [self keyWithTitle:@"清空" fontSize:14.0 tag:kSFKeyClear];
    UIButton *done = [self keyWithTitle:@"完成" fontSize:14.0 tag:kSFKeyDone];
    for (UIButton *key in @[toNumbers, clear, done]) [_letterPad addSubview:key];
    [built addObject:@[toNumbers, clear, done]];

    self.letterRows = built;
}

- (void)buildNumberPad {
    NSArray<NSArray<NSString *> *> *rows = @[@[@"1",@"2",@"3",@"4",@"5",@"6",@"7",@"8",@"9",@"0"],
                                             @[@"-",@"_",@".",@",",@"@",@"~",@"(",@")"]];
    NSMutableArray<NSArray<UIButton *> *> *built = [NSMutableArray array];

    for (NSArray<NSString *> *titles in rows) {
        NSMutableArray<UIButton *> *keys = [NSMutableArray array];
        for (NSString *title in titles) {
            UIButton *key = [self keyWithTitle:title fontSize:17.0 tag:0];
            [_numberPad addSubview:key];
            [keys addObject:key];
        }
        [built addObject:keys];
    }

    UIButton *backspace = [self keyWithTitle:@"⌫" fontSize:17.0 tag:kSFKeyBackspace];
    UIButton *toLetters = [self keyWithTitle:@"abc" fontSize:14.0 tag:kSFKeyToLetters];
    UIButton *clear = [self keyWithTitle:@"清空" fontSize:14.0 tag:kSFKeyClear];
    UIButton *done = [self keyWithTitle:@"完成" fontSize:14.0 tag:kSFKeyDone];
    for (UIButton *key in @[backspace, toLetters, clear, done]) [_numberPad addSubview:key];
    [built addObject:@[backspace, toLetters, clear, done]];

    self.numberRows = built;
}

#pragma mark - 输入

- (void)setText:(NSString *)text {
    _text = [text copy] ?: @"";
}

- (void)handleKey:(UIButton *)sender {
    switch (sender.tag) {
        case kSFKeyBackspace: {
            if (self.text.length > 0) {
                self.text = [self.text substringToIndex:self.text.length - 1];
            }
            break;
        }
        case kSFKeyToNumbers: {
            self.numberPad.hidden = NO;
            self.letterPad.hidden = YES;
            return;
        }
        case kSFKeyToLetters: {
            self.numberPad.hidden = YES;
            self.letterPad.hidden = NO;
            return;
        }
        case kSFKeyClear: {
            self.text = @"";
            break;
        }
        case kSFKeyDone: {
            if (self.onDone) self.onDone();
            return;
        }
        default: {
            NSString *title = [sender titleForState:UIControlStateNormal];
            if (title.length == 0) return;
            self.text = [(self.text ?: @"") stringByAppendingString:title];
            break;
        }
    }
    if (self.onTextChanged) self.onTextChanged(self.text ?: @"");
}

@end
