//  MuziSplit 设置面板 5.1.2（Apple 工具链构建版）
//
//  设计：卡片式模块化布局 + 自绘图标行
//  · 顶部渐变 Hero（图标来自 bundle 内的 icon@3x.png）
//  · 每个分组标题带彩色 SF Symbol
//  · 每一行左侧是彩色圆角图标磁贴 + SF Symbol，右侧是开关 / 滑块 / 分段
//  · 滑块行占两行：标题 + 数值 → 滑块
//  控件用 PSTableCell 子类（specifier 的 cellClass 承载）。

#import "SFRootListController.h"
#import "SFSettingsFile.h"
#import <notify.h>
#import <dlfcn.h>
#import <signal.h>
#import <sys/sysctl.h>
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>

#define SFAccent      [UIColor colorWithRed:1.00 green:0.36 blue:0.55 alpha:1.0]
#define SFAccent2     [UIColor colorWithRed:0.63 green:0.36 blue:0.90 alpha:1.0]

static NSString *const kSFVersion = @"5.1.4";

#pragma mark - 现场日志

// 面板自己的追踪日志：设置进程一旦崩/卡死，崩溃报告可能压根不落盘，
// 所以这里把每一步立刻写进 /var/mobile/Library/Caches/MuziSplit-prefs.log，
// 事后看最后一行就知道停在哪一步。
static NSString *SFBreadcrumbPath(void) {
    static NSString *path = nil;
    if (path) return path;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *dirs = [NSArray arrayWithObjects:@"/var/mobile/Library/Caches", NSTemporaryDirectory(), nil];
    for (NSString *dir in dirs) {
        if (![dir isKindOfClass:[NSString class]] || dir.length == 0) continue;
        if ([fm isWritableFileAtPath:dir]) {
            path = [dir stringByAppendingPathComponent:@"MuziSplit-prefs.log"];
            return path;
        }
    }
    return nil;
}

static void SFBreadcrumb(NSString *fmt, ...) {
    static int budget = 240;
    if (budget <= 0) return;
    budget--;
    va_list ap;
    va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSString *path = SFBreadcrumbPath();
    if (!path) return;
    NSString *old = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
    if (!old) old = @"";
    NSString *line = [NSString stringWithFormat:@"%.3f %@\n", [[NSDate date] timeIntervalSince1970], msg];
    [[old stringByAppendingString:line] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

#pragma mark - 颜色工具

static UIColor *SFColorHex(NSString *hex, UIColor *fallback) {
    if (![hex isKindOfClass:[NSString class]] || hex.length < 7) return fallback;
    unsigned int r = 0, g = 0, b = 0;
    NSString *s = [hex stringByReplacingOccurrencesOfString:@"#" withString:@""];
    if (s.length < 6) return fallback;
    sscanf(s.UTF8String, "%02x%02x%02x", &r, &g, &b);
    return [UIColor colorWithRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:1.0];
}

#pragma mark - 设置读写

// roothide 下要拿到 .jbroot 根目录。这里不链接 libroothide（那是
// @loader_path/.jbroot/usr/lib/libroothide.dylib，设置进程里解析不到会直接
// 导致整个 bundle 载入失败），改成运行时 dlsym，拿不到就按自身路径上溯。
static NSString *SFJBRoot(void) {
    static NSString *root = nil;
    if (root) return root;
    char *(*jb)(const char *) = (char *(*)(const char *))dlsym(RTLD_DEFAULT, "jbroot");
    if (jb) {
        char *r = jb("/");
        if (r) {
            NSString *s = [NSString stringWithUTF8String:r];
            if (s.length) { root = [s copy]; return root; }
        }
    }
    Dl_info info;
    if (dladdr((void *)&SFJBRoot, &info) && info.dli_fname) {
        NSString *p = [NSString stringWithUTF8String:info.dli_fname];
        for (int i = 0; i < 4 && p.length; i++) p = [p stringByDeletingLastPathComponent];
        if (p.length) root = [p copy];
    }
    return root ?: @"";
}

static NSString *SFPrimaryPath(void) {
#ifdef ROOTHIDE_BUILD
    NSString *r = SFJBRoot();
    if (r.length) return [r stringByAppendingString:SF_SETTINGS_RELATIVE];
#endif
    return SF_SETTINGS_RELATIVE;
}

static NSMutableDictionary *SFLoad(void) {
    NSMutableDictionary *merged = [NSMutableDictionary dictionary];
    NSArray *paths = [NSArray arrayWithObjects:SFPrimaryPath(), SF_SETTINGS_RELATIVE, nil];
    for (NSString *path in paths) {
        NSDictionary *disk = [NSDictionary dictionaryWithContentsOfFile:path];
        if (disk) [merged addEntriesFromDictionary:disk];
    }
    return merged;
}

static void SFSave(NSDictionary *settings) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *paths = [NSArray arrayWithObjects:SFPrimaryPath(), SF_SETTINGS_RELATIVE, nil];
    for (NSString *path in paths) {
        NSString *dir = [path stringByDeletingLastPathComponent];
        if (![fm fileExistsAtPath:dir]) {
            if (![dir containsString:@".jbroot"]) continue;
        }
        [settings writeToFile:path atomically:YES];
    }
    notify_post(SF_SETTINGS_NOTIFY);
}

static void SFRespring(void) {
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0};
    size_t size = 0;
    if (sysctl(mib, 4, NULL, &size, NULL, 0) != 0) return;
    struct kinfo_proc *procs = malloc(size);
    if (!procs) return;
    if (sysctl(mib, 4, procs, &size, NULL, 0) == 0) {
        int count = (int)(size / sizeof(struct kinfo_proc));
        for (int i = 0; i < count; i++) {
            if (strncmp(procs[i].kp_proc.p_comm, "SpringBoard", MAXCOMLEN) == 0) {
                kill(procs[i].kp_proc.p_pid, SIGKILL);
                break;
            }
        }
    }
    free(procs);
}

#pragma mark - 分组标题样式

static NSArray *SFGroupMeta(void) {
    static NSArray *meta = nil;
    if (!meta) {
        meta = [NSArray arrayWithObjects:
                [NSArray arrayWithObjects:@"dial.medium.fill", [UIColor colorWithRed:1.00 green:0.36 blue:0.55 alpha:1], @"唤出方式", nil],
                [NSArray arrayWithObjects:@"macwindow", [UIColor colorWithRed:0.30 green:0.52 blue:1.00 alpha:1], @"小窗", nil],
                [NSArray arrayWithObjects:@"rectangle.compress.vertical", [UIColor colorWithRed:1.00 green:0.60 blue:0.10 alpha:1], @"缩小图标", nil],
                [NSArray arrayWithObjects:@"hand.draw.fill", [UIColor colorWithRed:0.18 green:0.75 blue:0.58 alpha:1], @"玩法与手势", nil],
                [NSArray arrayWithObjects:@"info.circle.fill", [UIColor colorWithRed:0.50 green:0.50 blue:0.56 alpha:1], @"关于 MuziSplit", nil],
                nil];
    }
    return meta;
}

#pragma mark - 图标磁贴

static int gSFLayoutLogs = 60;
static int gSFHeightLogs = 20;

static const CGFloat kSFTileSize = 29.0;
static const CGFloat kSFRowInset = 16.0;
static const CGFloat kSFGap = 12.0;

@interface SFIconTile : UIView
@property (nonatomic, strong) UIImageView *glyph;
+ (instancetype)tileWithColor:(UIColor *)color symbol:(NSString *)symbol;
- (void)updateColor:(UIColor *)color symbol:(NSString *)symbol;
@end

@implementation SFIconTile

+ (instancetype)tileWithColor:(UIColor *)color symbol:(NSString *)symbol {
    SFIconTile *tile = [[SFIconTile alloc] initWithFrame:CGRectMake(0, 0, kSFTileSize, kSFTileSize)];
    tile.layer.cornerRadius = 8.0;
    if (@available(iOS 13.0, *)) tile.layer.cornerCurve = kCACornerCurveContinuous;
    tile.userInteractionEnabled = NO;
    tile.glyph = [[UIImageView alloc] initWithFrame:CGRectMake((kSFTileSize - 17.0) / 2.0, (kSFTileSize - 17.0) / 2.0, 17.0, 17.0)];
    tile.glyph.contentMode = UIViewContentModeScaleAspectFit;
    tile.glyph.tintColor = [UIColor whiteColor];
    [tile addSubview:tile.glyph];
    [tile updateColor:color symbol:symbol];
    return tile;
}

- (void)updateColor:(UIColor *)color symbol:(NSString *)symbol {
    self.backgroundColor = color ?: SFAccent;
    if (@available(iOS 13.0, *)) {
        UIImage *img = symbol.length ? [UIImage systemImageNamed:symbol] : nil;
        self.glyph.image = img;
        self.glyph.hidden = (img == nil);
    }
}

@end

#pragma mark - 通用行（图标 + 标题）

@interface SFIconCell : PSTableCell
@property (nonatomic, strong) SFIconTile *tile;
@property (nonatomic, strong) UILabel *sfTitle;
@property (nonatomic, strong) UILabel *sfValueLabel;
@property (nonatomic, strong) UIColor *sfRowColor;
@end

@implementation SFIconCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style
              reuseIdentifier:(NSString *)reuseIdentifier
                    specifier:(PSSpecifier *)specifier {
    SFBreadcrumb(@"cell:init %@ spec=%@", NSStringFromClass([self class]), [specifier name]);
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier specifier:specifier];
    SFBreadcrumb(@"cell:init-super-done %@ self=%@", NSStringFromClass([self class]), self ? @"ok" : @"nil");
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
        self.textLabel.text = @"";
        self.textLabel.hidden = YES;
        if (self.detailTextLabel) self.detailTextLabel.hidden = YES;

        NSString *hex = [specifier propertyForKey:@"sfColor"];
        _sfRowColor = SFColorHex(hex, SFAccent);

        _tile = [SFIconTile tileWithColor:_sfRowColor symbol:[specifier propertyForKey:@"sfSymbol"]];
        [self.contentView addSubview:_tile];

        _sfTitle = [[UILabel alloc] initWithFrame:CGRectZero];
        _sfTitle.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightRegular];
        _sfTitle.textColor = [UIColor labelColor];
        _sfTitle.numberOfLines = 1;
        _sfTitle.adjustsFontSizeToFitWidth = YES;
        _sfTitle.minimumScaleFactor = 0.8;
        [self.contentView addSubview:_sfTitle];

        _sfValueLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _sfValueLabel.font = [UIFont monospacedDigitSystemFontOfSize:13.0 weight:UIFontWeightMedium];
        _sfValueLabel.textColor = [UIColor secondaryLabelColor];
        _sfValueLabel.textAlignment = NSTextAlignmentRight;
        [self.contentView addSubview:_sfValueLabel];
    }
    return self;
}

- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier {
    SFBreadcrumb(@"cell:refresh %@", NSStringFromClass([self class]));
    [super refreshCellContentsWithSpecifier:specifier];
    self.sfTitle.text = [specifier name];
    NSString *hex = [specifier propertyForKey:@"sfColor"];
    self.sfRowColor = SFColorHex(hex, self.sfRowColor ?: SFAccent);
    [self.tile updateColor:self.sfRowColor symbol:[specifier propertyForKey:@"sfSymbol"]];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    if (gSFLayoutLogs > 0) { gSFLayoutLogs--; SFBreadcrumb(@"cell:layout %@", NSStringFromClass([self class])); }
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width;
    CGFloat h = self.contentView.bounds.size.height;
    self.tile.frame = CGRectMake(kSFRowInset, (h - kSFTileSize) / 2.0, kSFTileSize, kSFTileSize);
    CGFloat left = kSFRowInset + kSFTileSize + kSFGap;
    CGFloat rightPad = kSFRowInset;
    CGFloat valueW = 0;
    if (self.sfValueLabel.text.length) {
        valueW = [self.sfValueLabel sizeThatFits:CGSizeMake(120, h)].width;
    }
    self.sfValueLabel.frame = CGRectMake(w - rightPad - valueW, 0, valueW, h);
    CGFloat titleRight = (valueW > 0) ? (w - rightPad - valueW - 8) : (w - rightPad);
    self.sfTitle.frame = CGRectMake(left, 0, MAX(60, titleRight - left), h);
}

@end

#pragma mark - 开关行

@interface SFSwitchCell : SFIconCell
@end

@implementation SFSwitchCell {
    UISwitch *_sw;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style
              reuseIdentifier:(NSString *)reuseIdentifier
                    specifier:(PSSpecifier *)specifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier specifier:specifier];
    if (self) {
        _sw = [[UISwitch alloc] initWithFrame:CGRectZero];
        _sw.onTintColor = SFAccent;
        [_sw addTarget:self action:@selector(sfToggle:) forControlEvents:UIControlEventValueChanged];
        self.accessoryView = _sw;
    }
    return self;
}

- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier {
    [super refreshCellContentsWithSpecifier:specifier];
    id value = [specifier performGetter];
    _sw.on = [value respondsToSelector:@selector(boolValue)] ? [value boolValue] : NO;
}

- (void)sfToggle:(UISwitch *)sender {
    [self.specifier performSetterWithValue:[NSNumber numberWithBool:sender.isOn]];
}

@end

#pragma mark - 滑块行

@interface SFSliderCell : SFIconCell
@end

@implementation SFSliderCell {
    UISlider *_slider;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style
              reuseIdentifier:(NSString *)reuseIdentifier
                    specifier:(PSSpecifier *)specifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier specifier:specifier];
    if (self) {
        _slider = [[UISlider alloc] initWithFrame:CGRectZero];
        _slider.minimumTrackTintColor = SFAccent;
        [_slider addTarget:self action:@selector(sfSlide:) forControlEvents:UIControlEventValueChanged];
        [self.contentView addSubview:_slider];
    }
    return self;
}

- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier {
    [super refreshCellContentsWithSpecifier:specifier];
    CGFloat lo = [[specifier propertyForKey:@"min"] doubleValue];
    CGFloat hi = [[specifier propertyForKey:@"max"] doubleValue];
    if (hi > lo) { _slider.minimumValue = lo; _slider.maximumValue = hi; }
    id value = [specifier performGetter];
    double v = [value respondsToSelector:@selector(doubleValue)] ? [value doubleValue] : lo;
    _slider.value = v;
    [self sfUpdateValueText:v specifier:specifier];
    [self setNeedsLayout];
}

- (void)sfUpdateValueText:(double)v specifier:(PSSpecifier *)specifier {
    NSString *format = [specifier propertyForKey:@"sfFormat"];
    if ([format isEqualToString:@"percent"]) {
        self.sfValueLabel.text = [NSString stringWithFormat:@"%.0f%%", v * 100.0];
    } else if ([format isEqualToString:@"pt"]) {
        self.sfValueLabel.text = [NSString stringWithFormat:@"%.0f pt", v];
    } else if ([format isEqualToString:@"sec"]) {
        self.sfValueLabel.text = [NSString stringWithFormat:@"%.0f 秒", v];
    } else {
        self.sfValueLabel.text = [NSString stringWithFormat:@"%.2f", v];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width;
    CGFloat left = kSFRowInset + kSFTileSize + kSFGap;
    CGFloat topRow = 36.0;
    self.tile.frame = CGRectMake(kSFRowInset, (topRow - kSFTileSize) / 2.0 + 4.0, kSFTileSize, kSFTileSize);
    CGFloat valueW = 78.0;
    self.sfValueLabel.frame = CGRectMake(w - kSFRowInset - valueW, 4.0, valueW, 26.0);
    self.sfTitle.frame = CGRectMake(left, 4.0, w - left - valueW - kSFRowInset - 8.0, 26.0);
    _slider.frame = CGRectMake(left - 2.0, topRow + 2.0, w - left - kSFRowInset + 2.0, 30.0);
}

- (void)sfSlide:(UISlider *)sender {
    [self.specifier performSetterWithValue:[NSNumber numberWithDouble:sender.value]];
    [self sfUpdateValueText:sender.value specifier:self.specifier];
}

@end

#pragma mark - 分段行

@interface SFSegmentCell : SFIconCell
@end

@implementation SFSegmentCell {
    UISegmentedControl *_seg;
    NSArray *_values;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style
              reuseIdentifier:(NSString *)reuseIdentifier
                    specifier:(PSSpecifier *)specifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier specifier:specifier];
    if (self) {
        NSArray *titles = [specifier propertyForKey:@"sfTitles"];
        _values = [specifier propertyForKey:@"sfValues"];
        _seg = [[UISegmentedControl alloc] initWithItems:titles ?: [NSArray array]];
        [_seg addTarget:self action:@selector(sfSegment:) forControlEvents:UIControlEventValueChanged];
        [self.contentView addSubview:_seg];
    }
    return self;
}

- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier {
    [super refreshCellContentsWithSpecifier:specifier];
    _values = [specifier propertyForKey:@"sfValues"];
    id value = [specifier performGetter];
    NSInteger idx = [_values indexOfObject:value];
    if (idx == NSNotFound && [value respondsToSelector:@selector(intValue)]) {
        idx = [_values indexOfObject:[NSNumber numberWithInt:[value intValue]]];
    }
    if (idx != NSNotFound && idx < (NSInteger)_seg.numberOfSegments) _seg.selectedSegmentIndex = idx;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width;
    CGFloat left = kSFRowInset + kSFTileSize + kSFGap;
    self.tile.frame = CGRectMake(kSFRowInset, 8.0, kSFTileSize, kSFTileSize);
    self.sfTitle.frame = CGRectMake(left, 6.0, w - left - kSFRowInset, 28.0);
    self.sfValueLabel.frame = CGRectZero;
    _seg.frame = CGRectMake(left - 2.0, 34.0, w - left - kSFRowInset + 2.0, 32.0);
}

- (void)sfSegment:(UISegmentedControl *)sender {
    NSInteger idx = sender.selectedSegmentIndex;
    if (idx < 0 || idx >= (NSInteger)_values.count) return;
    [self.specifier performSetterWithValue:[_values objectAtIndex:idx]];
}

@end

#pragma mark - 按钮行

@interface SFButtonCell : SFIconCell
@end

@implementation SFButtonCell

- (void)setSelected:(BOOL)selected animated:(BOOL)animated {
    BOOL was = self.selected;
    [super setSelected:selected animated:animated];
    if (selected && !was) {
        NSString *selName = [self.specifier propertyForKey:@"sfSelector"];
        id target = [self.specifier target];
        SEL sel = selName.length ? NSSelectorFromString(selName) : NULL;
        if (target && sel && [target respondsToSelector:sel]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
            [target performSelector:sel withObject:self.specifier];
#pragma clang diagnostic pop
        }
        [self performSelector:@selector(sfDeselect) withObject:nil afterDelay:0.15];
    }
}

- (void)sfDeselect {
    [self setSelected:NO animated:YES];
}

- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier {
    [super refreshCellContentsWithSpecifier:specifier];
    NSString *hex = [specifier propertyForKey:@"sfTextColor"];
    self.sfTitle.textColor = hex.length ? SFColorHex(hex, [UIColor systemBlueColor]) : [UIColor systemBlueColor];
    self.sfTitle.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightMedium];
    self.sfValueLabel.text = @"";
    [self setNeedsLayout];
}

@end

#pragma mark - 控制器

@implementation SFRootListController

- (UITableViewStyle)tableViewStyle {
    return UITableViewStyleInsetGrouped;
}

#pragma mark - 读写

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    id value = [SFLoad() objectForKey:key];
    return value ?: [specifier propertyForKey:@"default"];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (key.length == 0) return;
    NSMutableDictionary *settings = SFLoad();
    if (value) [settings setObject:value forKey:key];
    else [settings removeObjectForKey:key];
    SFSave(settings);
}

#pragma mark - 行构造

- (PSSpecifier *)group:(NSString *)title footer:(NSString *)footer {
    PSSpecifier *group = [PSSpecifier groupSpecifierWithName:title];
    if (footer.length) [group setProperty:footer forKey:@"footerText"];
    return group;
}

// 基础行：symbol 是 SF Symbol 名，color 是这一行的主题色（十六进制）
- (PSSpecifier *)row:(NSString *)title
                key:(NSString *)key
            cellCls:(NSString *)cellCls
               cell:(PSCellType)cellType
            default:(id)def
             symbol:(NSString *)symbol
              color:(NSString *)color
             height:(CGFloat)height
             extras:(NSDictionary *)extras {
    PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:title
                                                       target:self
                                                          set:@selector(setPreferenceValue:specifier:)
                                                          get:@selector(readPreferenceValue:)
                                                       detail:nil
                                                     cell:cellType
                                                         edit:nil];
    if (!spec) return nil;
    if (key.length) [spec setProperty:key forKey:@"key"];
    if (def) [spec setProperty:def forKey:@"default"];
    if (cellCls) [spec setProperty:cellCls forKey:@"cellClass"];
    if (symbol) [spec setProperty:symbol forKey:@"sfSymbol"];
    if (color) [spec setProperty:color forKey:@"sfColor"];
    [spec setProperty:[NSNumber numberWithDouble:height] forKey:@"height"];
    for (NSString *k in extras) [spec setProperty:[extras objectForKey:k] forKey:k];
    return spec;
}

- (PSSpecifier *)sw:(NSString *)title key:(NSString *)key def:(BOOL)def color:(NSString *)color {
    return [self row:title key:key cellCls:@"SFSwitchCell" cell:PSSwitchCell
             default:[NSNumber numberWithBool:def]
              symbol:[self symbolForTitle:title] color:color height:56.0 extras:nil];
}

- (PSSpecifier *)sl:(NSString *)title key:(NSString *)key def:(double)def lo:(double)lo hi:(double)hi
             symbol:(NSString *)symbol color:(NSString *)color format:(NSString *)format {
    return [self row:title key:key cellCls:@"SFSliderCell" cell:PSSliderCell
             default:[NSNumber numberWithDouble:def] symbol:symbol color:color height:74.0
              extras:[NSDictionary dictionaryWithObjectsAndKeys:
                      [NSNumber numberWithDouble:lo], @"min",
                      [NSNumber numberWithDouble:hi], @"max",
                      [NSNumber numberWithBool:YES], @"showValue",
                      format ?: @"", @"sfFormat", nil]];
}

- (PSSpecifier *)seg:(NSString *)title key:(NSString *)key
              values:(NSArray *)values titles:(NSArray *)titles def:(id)def
              symbol:(NSString *)symbol color:(NSString *)color {
    return [self row:title key:key cellCls:@"SFSegmentCell" cell:PSSegmentCell
             default:def symbol:symbol color:color height:80.0
              extras:[NSDictionary dictionaryWithObjectsAndKeys:
                      values, @"sfValues", titles, @"sfTitles", nil]];
}

- (PSSpecifier *)info:(NSString *)title text:(NSString *)text color:(NSString *)color {
    return [self row:title key:nil cellCls:@"SFButtonCell" cell:PSButtonCell
             default:nil symbol:@"questionmark.circle.fill" color:color height:56.0
              extras:[NSDictionary dictionaryWithObjectsAndKeys:
                      text, @"SFInfoText",
                      @"showInfo:", @"sfSelector", nil]];
}

- (PSSpecifier *)button:(NSString *)title action:(SEL)action symbol:(NSString *)symbol
                  color:(NSString *)color textColor:(NSString *)textColor {
    return [self row:title key:nil cellCls:@"SFButtonCell" cell:PSButtonCell
             default:nil symbol:symbol color:color height:56.0
              extras:[NSDictionary dictionaryWithObjectsAndKeys:
                      NSStringFromSelector(action), @"sfSelector",
                      textColor ?: @"#0A84FF", @"sfTextColor", nil]];
}

// 行图标按标题关键字挑，保持同类同图
- (NSString *)symbolForTitle:(NSString *)title {
    if ([title containsString:@"贴哪"]) return @"arrow.left.and.right";
    if ([title containsString:@"透明度"]) return @"circle.lefthalf.filled";
    if ([title containsString:@"把手颜色"]) return @"paintpalette.fill";
    if ([title containsString:@"把手"]) return @"hand.draw.fill";
    if ([title containsString:@"多指"]) return @"hand.tap.fill";
    if ([title containsString:@"URL"]) return @"link";
    if ([title containsString:@"搜索框"]) return @"keyboard";
    if ([title containsString:@"横幅"]) return @"text.bubble";
    if ([title containsString:@"键盘"]) return @"rectangle.on.rectangle";
    if ([title containsString:@"压过一切"]) return @"square.3.layers.3d";
    if ([title containsString:@"结束"]) return @"xmark.circle";
    if ([title containsString:@"图标长按"]) return @"square.on.square";
    return @"circle.fill";
}

- (void)showInfo:(PSSpecifier *)specifier {
    NSString *text = [specifier propertyForKey:@"SFInfoText"];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:[specifier name]
                                                                  message:text
                                                           preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - specifiers

- (NSArray *)specifiers {
    if (!_specifiers) {
        SFBreadcrumb(@"spec:build-start");
        @try {
        NSMutableArray *specs = [NSMutableArray array];
        NSString *pink   = @"#FF5C8C";
        NSString *blue   = @"#4C86FF";
        NSString *orange = @"#FF9A1F";
        NSString *green  = @"#2FC08F";

        SFBreadcrumb(@"spec:group 唤出方式");
        [specs addObject:[self group:@"唤出方式"
                              footer:@"把手和手势至少留一个。改动即时生效，不用注销。"]];
        [specs addObject:[self sw:@"边缘把手" key:@"SFEnableEdgeHandle" def:YES color:pink]];
        [specs addObject:[self seg:@"把手贴哪一边" key:@"SFEdgeHandleSide"
                           values:[NSArray arrayWithObjects:@"right", @"left", nil]
                           titles:[NSArray arrayWithObjects:@"贴右缘", @"贴左缘", nil]
                              def:@"right" symbol:@"arrow.left.and.right" color:pink]];
        [specs addObject:[self sl:@"把手透明度" key:@"SFEdgeHandleAlpha" def:0.35 lo:0.05 hi:1.0
                          symbol:@"circle.lefthalf.filled" color:pink format:@"percent"]];
        [specs addObject:[self seg:@"把手颜色" key:@"SFEdgeHandleColor"
                           values:[NSArray arrayWithObjects:@"#FFFFFF", @"#C8C8C8", @"#3C9DFF", @"#38D39F", @"#FFCC33", nil]
                           titles:[NSArray arrayWithObjects:@"白", @"灰", @"蓝", @"绿", @"黄", nil]
                              def:@"#FFFFFF" symbol:@"paintpalette.fill" color:pink]];
        [specs addObject:[self sw:@"桌面多指双击唤起" key:@"SFEnableSummonGesture" def:YES color:pink]];
        [specs addObject:[self seg:@"手指数" key:@"SFSummonTouchCount"
                           values:[NSArray arrayWithObjects:[NSNumber numberWithInt:2], [NSNumber numberWithInt:3], [NSNumber numberWithInt:4], nil]
                           titles:[NSArray arrayWithObjects:@"两指", @"三指", @"四指", nil]
                              def:[NSNumber numberWithInt:3] symbol:@"hand.point.up.left.fill" color:pink]];
        [specs addObject:[self sw:@"图标长按「悬浮启动」" key:@"SFEnableIconMenu" def:YES color:pink]];
        [specs addObject:[self sw:@"URL Schemes 唤起也走浮窗" key:@"SFURLSchemeFloating" def:YES color:pink]];
        [specs addObject:[self sw:@"搜索框点不动时自动回桌面调键盘" key:@"SFPickerAutoHomeForKeyboard" def:YES color:pink]];
        [specs addObject:[self sw:@"注销后显示「已加载」横幅" key:@"SFShowLoadBanner" def:NO color:pink]];
        [specs addObject:[self info:@"关于唤出" text:@"「URL Schemes 唤起也走浮窗」：别的 App 里点链接跳到微信 / 淘宝这类，不再全屏打开，而是直接开成小窗。\n\n「搜索框点不动时自动回桌面调键盘」：面板里点搜索框如果等不到系统键盘（前台 App 占着键盘），会把那个 App 挂起一下、把键盘让出来。\n\n把手可以上下拖动换位置；贴左还是贴右由「把手贴哪一边」决定，横屏翻过来也始终贴边。" color:pink]];

        SFBreadcrumb(@"spec:group 小窗");
        [specs addObject:[self group:@"小窗"
                              footer:@"只影响之后新开的小窗；已有小窗拖右下角即可等比例缩放。"]];
        [specs addObject:[self sl:@"宽度占屏比" key:@"SFWindowWidthRatio" def:0.62 lo:0.3 hi:0.95
                          symbol:@"arrow.up.left.and.arrow.down.right" color:blue format:@"percent"]];
        [specs addObject:[self sw:@"键盘 / 相机独立图层" key:@"SFEnableExternalLayerWindow" def:YES color:blue]];
        [specs addObject:[self sw:@"小窗压过一切（会挡住授权弹窗）" key:@"SFHighWindowLevel" def:NO color:blue]];
        [specs addObject:[self sw:@"关闭小窗时结束 App" key:@"SFKillAppOnClose" def:NO color:blue]];
        [specs addObject:[self seg:@"最多同时小窗" key:@"SFMaxWindows"
                           values:[NSArray arrayWithObjects:[NSNumber numberWithInt:3], [NSNumber numberWithInt:4], [NSNumber numberWithInt:5], nil]
                           titles:[NSArray arrayWithObjects:@"3 个", @"4 个", @"5 个", nil]
                              def:[NSNumber numberWithInt:5] symbol:@"square.grid.2x2" color:blue]];
        [specs addObject:[self seg:@"缩小时的图标位置" key:@"SFMinimizeTopRight"
                           values:[NSArray arrayWithObjects:[NSNumber numberWithInt:1], [NSNumber numberWithInt:0], nil]
                           titles:[NSArray arrayWithObjects:@"右上角", @"左上角", nil]
                              def:[NSNumber numberWithInt:1] symbol:@"rectangle.inset.filled" color:blue]];
        [specs addObject:[self info:@"关于小窗" text:@"小窗比例和屏幕完全一致，App 画面铺满、没有黑边，所以只调宽度。\n\n键盘必须放到独立窗口才不会在卡片里被裁掉，默认开。\n\n「小窗压过一切」默认关。关着的时候，相机 / 麦克风 / 相册授权弹窗才能压在小窗上面被点掉。\n\n超过数量上限时自动收起最早打开的那个。" color:blue]];

        SFBreadcrumb(@"spec:group 缩小图标");
        [specs addObject:[self group:@"缩小图标"
                              footer:@"收纳后图标从屏幕上消失，不再挡着别的 App；点边缘把手打开面板，被收起的 App 排在最上面一条。"]];
        [specs addObject:[self sl:@"图标大小" key:@"SFMinimizedIconSize" def:52 lo:36 hi:84
                          symbol:@"arrow.up.left.and.arrow.down.right" color:orange format:@"pt"]];
        [specs addObject:[self seg:@"无操作自动收纳" key:@"SFMinimizedIconAutoHideDelay"
                           values:[NSArray arrayWithObjects:[NSNumber numberWithInt:0], [NSNumber numberWithInt:1], [NSNumber numberWithInt:5], [NSNumber numberWithInt:10], [NSNumber numberWithInt:30], [NSNumber numberWithInt:60], [NSNumber numberWithInt:-1], nil]
                           titles:[NSArray arrayWithObjects:@"关", @"1 秒", @"5 秒", @"10 秒", @"30 秒", @"60 秒", @"自定义", nil]
                              def:[NSNumber numberWithInt:10] symbol:@"timer" color:orange]];
        [specs addObject:[self sl:@"自定义收纳秒数" key:@"SFMinimizedIconAutoHideCustom" def:15 lo:1 hi:300
                          symbol:@"clock" color:orange format:@"sec"]];
        [specs addObject:[self info:@"关于缩小图标" text:@"图标大小改完立即生效，已经缩小的图标也会跟着变。\n\n「自定义」：先把上面拨到「自定义」，再用下面那行调秒数（1–300）。\n\n图标可以上下拖动，位置会被记住。" color:orange]];

        SFBreadcrumb(@"spec:group 玩法与手势");
        [specs addObject:[self group:@"玩法与手势"
                              footer:@"唤出\n· 点屏幕边缘把手 → App 面板（长按把手直达设置）\n· 桌面多指双击 → App 面板\n· 桌面长按任意 App 图标 → 「悬浮启动」\n\n小窗上\n· 顶部细条轻点 → 切回原生全屏；拖动 → 移动\n· 右上角 × → 缩成图标\n· 卡片任意位置按下 → 立刻置顶\n· 底部上划超过一半 → 关闭（跟手，不用松手）\n· 右下角斜箭头拖动 → 等比例缩放\n· 双指长按 → 直接关闭\n\n缩小后的图标\n· 上下拖动 → 挪位置；轻点 → 还原；长按 → 关闭"]];

        SFBreadcrumb(@"spec:group 关于 MuziSplit");
        [specs addObject:[self group:@"关于 MuziSplit"
                              footer:[NSString stringWithFormat:@"版本 %@\n设置文件：%@\n日志：/var/mobile/Library/Caches/SplitFloat.log",
                                      kSFVersion, SFPrimaryPath()]]];
        [specs addObject:[self button:@"恢复默认值" action:@selector(resetSettings:)
                               symbol:@"arrow.counterclockwise" color:green textColor:@"#2FC08F"]];
        [specs addObject:[self button:@"注销 SpringBoard" action:@selector(respringDevice:)
                               symbol:@"arrow.clockwise" color:@"#FF453A" textColor:@"#FF453A"]];

        _specifiers = specs;
        } @catch (NSException *e) {
            SFBreadcrumb(@"spec:EXCEPTION %@: %@", e.name, e.reason);
            if (!_specifiers) _specifiers = [NSArray array];
        }
        SFBreadcrumb(@"spec:build-end count=%lu", (unsigned long)[_specifiers count]);
    }
    return _specifiers;
}

#pragma mark - 行高 / 分组标题

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (gSFHeightLogs > 0) { gSFHeightLogs--; SFBreadcrumb(@"height:%ld-%ld", (long)indexPath.section, (long)indexPath.row); }
    if ([self respondsToSelector:@selector(specifierAtIndexPath:)]) {
        PSSpecifier *spec = [self specifierAtIndexPath:indexPath];
        NSNumber *h = [spec propertyForKey:@"height"];
        if ([h isKindOfClass:[NSNumber class]]) return h.doubleValue;
    }
    return 56.0;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return 42.0;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    NSArray *meta = SFGroupMeta();
    if (section < 0 || section >= (NSInteger)meta.count) return nil;

    NSArray *item = [meta objectAtIndex:section];
    UIView *view = [[UIView alloc] initWithFrame:CGRectMake(0, 0, tableView.bounds.size.width, 42)];
    CGFloat left = 32.0;

    UIImageView *icon = [[UIImageView alloc] initWithFrame:CGRectMake(left, 13, 16, 16)];
    if ([UIImage respondsToSelector:@selector(systemImageNamed:)]) {
        icon.image = [UIImage systemImageNamed:[item objectAtIndex:0]];
        icon.tintColor = [item objectAtIndex:1];
    }
    [view addSubview:icon];

    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(left + 22, 10, view.bounds.size.width - left - 30, 22)];
    label.text = [item objectAtIndex:2];
    label.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    label.textColor = [item objectAtIndex:1];
    [view addSubview:label];
    return view;
}

#pragma mark - 渐变 Hero

- (UIImage *)bundleIcon {
    NSBundle *bundle = [NSBundle bundleForClass:[self class]];
    NSArray *names = [NSArray arrayWithObjects:@"icon@3x", @"icon@2x", @"icon", nil];
    for (NSString *name in names) {
        NSString *path = [bundle pathForResource:name ofType:@"png"];
        if (!path.length) continue;
        UIImage *img = [UIImage imageWithContentsOfFile:path];
        if (img) return img;
    }
    return nil;
}

- (UIView *)heroView {
    CGFloat width = self.view.bounds.size.width - 32.0;
    if (width <= 0) width = 350.0;
    CGFloat topInset = 56.0;
    CGFloat heroH = 150.0;

    UIView *wrap = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, topInset + heroH + 8.0)];

    UIView *hero = [[UIView alloc] initWithFrame:CGRectMake(16.0, topInset, width, heroH)];
    hero.layer.cornerRadius = 22.0;
    if (@available(iOS 13.0, *)) hero.layer.cornerCurve = kCACornerCurveContinuous;
    hero.clipsToBounds = YES;

    CAGradientLayer *grad = [CAGradientLayer layer];
    grad.frame = hero.bounds;
    grad.colors = [NSArray arrayWithObjects:(id)[UIColor colorWithRed:1.00 green:0.45 blue:0.62 alpha:1].CGColor,
                                            (id)[UIColor colorWithRed:0.62 green:0.34 blue:0.92 alpha:1].CGColor, nil];
    grad.startPoint = CGPointMake(0, 0);
    grad.endPoint = CGPointMake(1, 1);
    [hero.layer addSublayer:grad];

    // 用 bundle 里的插件图标；拿不到就退回 SF Symbol
    UIView *iconTile = [[UIView alloc] initWithFrame:CGRectMake(20, 20, 52, 52)];
    iconTile.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.24];
    iconTile.layer.cornerRadius = 13.0;
    if (@available(iOS 13.0, *)) iconTile.layer.cornerCurve = kCACornerCurveContinuous;
    [hero addSubview:iconTile];

    UIImage *icon = [self bundleIcon];
    UIImageView *iconView = [[UIImageView alloc] initWithFrame:CGRectMake(6, 6, 40, 40)];
    iconView.contentMode = UIViewContentModeScaleAspectFit;
    if (icon) {
        iconView.image = icon;
        iconView.layer.cornerRadius = 9.0;
        iconView.clipsToBounds = YES;
    } else if ([UIImage respondsToSelector:@selector(systemImageNamed:)]) {
        iconView.image = [UIImage systemImageNamed:@"rectangle.on.rectangle"];
        iconView.tintColor = [UIColor whiteColor];
    }
    [iconTile addSubview:iconView];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(86, 22, width - 108, 30)];
    title.text = @"MuziSplit";
    title.font = [UIFont systemFontOfSize:25 weight:UIFontWeightBold];
    title.textColor = [UIColor whiteColor];
    [hero addSubview:title];

    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(86, 52, width - 108, 18)];
    sub.text = @"悬浮多窗 · 实时画面";
    sub.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    sub.textColor = [UIColor colorWithWhite:1.0 alpha:0.85];
    [hero addSubview:sub];

    NSArray *chips = [NSArray arrayWithObjects:
                      [NSString stringWithFormat:@"v%@", kSFVersion], @"roothide", @"即时生效", nil];
    CGFloat x = 20.0;
    for (NSString *text in chips) {
        CGFloat w = [text sizeWithAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold]}].width + 24.0;
        if (x + w > width - 16) break;
        UIView *chip = [[UIView alloc] initWithFrame:CGRectMake(x, 96, w, 26)];
        chip.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.20];
        chip.layer.cornerRadius = 13.0;
        if (@available(iOS 13.0, *)) chip.layer.cornerCurve = kCACornerCurveContinuous;
        UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(12, 0, w - 24, 26)];
        l.text = text;
        l.font = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
        l.textColor = [UIColor whiteColor];
        [chip addSubview:l];
        [hero addSubview:chip];
        x += w + 8.0;
    }

    [wrap addSubview:hero];
    return wrap;
}

- (void)viewDidLoad {
    SFBreadcrumb(@"vdl:enter %@", NSStringFromClass([self class]));
    [super viewDidLoad];
    SFBreadcrumb(@"vdl:super-done");
    if ([self respondsToSelector:@selector(setTitle:)]) self.title = @"MuziSplit";
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;

    UITableView *tv = nil;
    if ([self respondsToSelector:@selector(table)]) tv = [self table];
    if (!tv) {
        for (UIView *v in self.view.subviews) {
            if ([v isKindOfClass:[UITableView class]]) { tv = (UITableView *)v; break; }
        }
    }
    SFBreadcrumb(@"vdl:table=%@", tv ? @"ok" : @"nil");
    if (tv) {
        SFBreadcrumb(@"vdl:hero-start");
        UIView *hero = nil;
        @try {
            hero = [self heroView];
        } @catch (NSException *e) {
            SFBreadcrumb(@"vdl:hero-EXCEPTION %@: %@", e.name, e.reason);
        }
        SFBreadcrumb(@"vdl:hero-done");
        if (hero) tv.tableHeaderView = hero;
        tv.backgroundColor = [UIColor colorWithRed:0.95 green:0.95 blue:0.97 alpha:1.0];
        tv.separatorInset = UIEdgeInsetsMake(0, kSFRowInset + kSFTileSize + kSFGap, 0, 0);
    }
    SFBreadcrumb(@"vdl:done rows=%ld", (long)[tv numberOfRowsInSection:0]);
}

#pragma mark - 动作

- (void)resetSettings:(id)sender {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *paths = [NSArray arrayWithObjects:SFPrimaryPath(), SF_SETTINGS_RELATIVE, nil];
    for (NSString *path in paths) [fm removeItemAtPath:path error:NULL];
    notify_post(SF_SETTINGS_NOTIFY);
    _specifiers = nil;
    [self reloadSpecifiers];
}

- (void)respringDevice:(id)sender {
    SFRespring();
}

@end
