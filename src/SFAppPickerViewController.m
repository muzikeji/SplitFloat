#import "SFAppPickerViewController.h"
#import <dispatch/dispatch.h>
#import <objc/runtime.h>
#import "SFAppListProvider.h"
#import "SFUtil.h"
#import "SFConfig.h"
#import "SFSceneRegistry.h"
#import "SFWindowManager.h"
#import "SFMinimizedIconWindow.h"

static NSString *const SFAppCellIdentifier = @"SFAppCell";
static char kSFHiddenBundleIDKey;

#pragma mark - 单元格

@interface SFAppCell : UITableViewCell
@property (nonatomic, strong) UIImageView *appIconView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *identifierLabel;
@end

@implementation SFAppCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;

    self.backgroundColor = [UIColor clearColor];
    self.selectionStyle = UITableViewCellSelectionStyleDefault;
    self.separatorInset = UIEdgeInsetsMake(0, 62, 0, 16);

    UIView *selected = [[UIView alloc] init];
    selected.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
    self.selectedBackgroundView = selected;

    _appIconView = [[UIImageView alloc] init];
    _appIconView.contentMode = UIViewContentModeScaleAspectFit;
    _appIconView.layer.cornerRadius = 9.0;
    _appIconView.layer.masksToBounds = YES;
    _appIconView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
    [self.contentView addSubview:_appIconView];

    _nameLabel = [[UILabel alloc] init];
    _nameLabel.textColor = [UIColor colorWithWhite:0.96 alpha:1.0];
    _nameLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
    [self.contentView addSubview:_nameLabel];

    _identifierLabel = [[UILabel alloc] init];
    _identifierLabel.textColor = [UIColor colorWithWhite:0.6 alpha:1.0];
    _identifierLabel.font = [UIFont systemFontOfSize:10.5];
    _identifierLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [self.contentView addSubview:_identifierLabel];

    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat height = self.contentView.bounds.size.height;
    _appIconView.frame = CGRectMake(14, (height - 40) / 2, 40, 40);
    CGFloat textX = 62;
    CGFloat textWidth = self.contentView.bounds.size.width - textX - 16;
    _nameLabel.frame = CGRectMake(textX, height / 2 - 18, textWidth, 20);
    _identifierLabel.frame = CGRectMake(textX, height / 2 + 2, textWidth, 14);
}

@end

#pragma mark - 选择器

@interface SFAppPickerViewController () <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UITextField *searchField;   // 真输入框：系统键盘、系统候选、中文输入都走它
@property (nonatomic, strong) UIVisualEffectView *bottomBar;
@property (nonatomic, strong) UILabel *keyboardHint;
@property (nonatomic) BOOL keyboardVisible;
@property (nonatomic, strong) NSString *query;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) NSArray<SFAppInfo *> *allApps;
@property (nonatomic, strong) NSArray<SFAppInfo *> *filteredApps;
@property (nonatomic, strong) NSMutableDictionary<NSString *, UIImage *> *iconCache;
@property (nonatomic, strong) UIScrollView *hiddenStrip;   // 顶部：自动收纳起来的小窗
@property (nonatomic, assign) BOOL hasHiddenStrip;

- (void)buildBottomBar;
- (void)handleDiagnostics;
- (void)handleSettings;
@end

@implementation SFAppPickerViewController

- (void)viewDidLoad {
    [super viewDidLoad];

    self.view.backgroundColor = [UIColor clearColor];
    _iconCache = [NSMutableDictionary dictionary];

    [self buildBackground];
    [self buildHeader];
    [self buildHiddenStrip];
    [self buildSearchBar];
    [self buildTableView];
    [self buildBottomBar];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<SFAppInfo *> *apps = [SFAppListProvider allUserApps];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.allApps = apps;
            self.filteredApps = apps;
            [self.tableView reloadData];
            SFLog(@"可小窗 App 共 %lu 个", (unsigned long)apps.count);
        });
    });
}

- (void)buildBackground {
    UIVisualEffectView *blur =
        [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterialDark]];
    blur.frame = self.view.bounds;
    blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:blur];

    UIView *dim = [[UIView alloc] initWithFrame:self.view.bounds];
    dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.45];
    dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:dim];
}

- (void)buildHeader {
    CGFloat top = SFTopInset();
    _titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, top + 12, self.view.bounds.size.width - 100, 28)];
    _titleLabel.text = @"小窗运行";
    _titleLabel.textColor = [UIColor whiteColor];
    _titleLabel.font = [UIFont systemFontOfSize:22.0 weight:UIFontWeightBold];
    [self.view addSubview:_titleLabel];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    close.frame = CGRectMake(self.view.bounds.size.width - 46, top + 12, 32, 32);
    [close setImage:[UIImage systemImageNamed:@"xmark.circle.fill"] forState:UIControlStateNormal];
    close.tintColor = [UIColor colorWithWhite:1.0 alpha:0.6];
    close.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [close addTarget:self action:@selector(handleClose) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:close];

    UIButton *gear = [UIButton buttonWithType:UIButtonTypeSystem];
    gear.frame = CGRectMake(self.view.bounds.size.width - 88, top + 12, 32, 32);
    [gear setImage:[UIImage systemImageNamed:@"gearshape.fill"] forState:UIControlStateNormal];
    gear.tintColor = [UIColor colorWithWhite:1.0 alpha:0.6];
    gear.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [gear addTarget:self action:@selector(handleSettings) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:gear];
}

// 自动收起来的缩小图标在这里（面板顶部），点一下即可还原成小窗
- (void)buildHiddenStrip {
    NSArray<SFMinimizedIconWindow *> *hidden = [[SFWindowManager sharedInstance] autoHiddenIcons];
    if (hidden.count == 0) return;

    self.hasHiddenStrip = YES;
    CGFloat top = SFTopInset() + 46.0;
    CGFloat height = 76.0;

    _hiddenStrip = [[UIScrollView alloc] initWithFrame:CGRectMake(0, top, self.view.bounds.size.width, height)];
    _hiddenStrip.showsHorizontalScrollIndicator = NO;
    _hiddenStrip.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.view addSubview:_hiddenStrip];

    UILabel *caption = [[UILabel alloc] initWithFrame:CGRectMake(20, 0, 200, 14)];
    caption.text = @"已收纳（点一下还原）";
    caption.textColor = [UIColor colorWithWhite:1.0 alpha:0.55];
    caption.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
    [_hiddenStrip addSubview:caption];

    CGFloat x = 16.0;
    for (SFMinimizedIconWindow *icon in hidden) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        button.frame = CGRectMake(x, 18, 52, 52);
        button.layer.cornerRadius = 52 * 0.225;
        button.layer.cornerCurve = kCACornerCurveContinuous;
        button.clipsToBounds = YES;
        button.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.1];
        UIImage *image = icon.appInfo.icon ?: [SFAppInfo iconForBundleIdentifier:icon.appInfo.bundleIdentifier];
        [button setImage:image forState:UIControlStateNormal];
        button.imageView.contentMode = UIViewContentModeScaleAspectFit;
        button.accessibilityLabel = icon.appInfo.displayName;
        [button addTarget:self action:@selector(handleHiddenIconTap:) forControlEvents:UIControlEventTouchUpInside];
        objc_setAssociatedObject(button, &kSFHiddenBundleIDKey,
                                 icon.appInfo.bundleIdentifier, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [_hiddenStrip addSubview:button];
        x += 52.0 + 10.0;
    }
    _hiddenStrip.contentSize = CGSizeMake(x + 16.0, height);
}

- (void)handleHiddenIconTap:(UIButton *)sender {
    NSString *bundleIdentifier = objc_getAssociatedObject(sender, &kSFHiddenBundleIDKey);
    if (bundleIdentifier.length == 0) return;
    if (self.onDismiss) self.onDismiss();
    [[SFWindowManager sharedInstance] restoreWindowForBundleIdentifier:bundleIdentifier];
}

// 真输入框：系统键盘、候选栏、中文输入、长按选词都由系统负责。
- (void)buildSearchBar {
    CGFloat top = SFTopInset() + (self.hasHiddenStrip ? 126.0 : 48.0);
    CGFloat width = self.view.bounds.size.width - 24;

    _searchField = [[UITextField alloc] initWithFrame:CGRectMake(12, top, width, 40)];
    _searchField.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _searchField.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    _searchField.layer.cornerRadius = 12.0;
    _searchField.layer.cornerCurve = kCACornerCurveContinuous;
    _searchField.textColor = [UIColor whiteColor];
    _searchField.tintColor = [UIColor colorWithRed:0.2 green:0.6 blue:1.0 alpha:1.0];
    _searchField.font = [UIFont systemFontOfSize:15.0];
    _searchField.attributedPlaceholder =
        [[NSAttributedString alloc] initWithString:@"搜索 App（名称或包名）"
                                        attributes:@{NSForegroundColorAttributeName:
                                                         [UIColor colorWithWhite:1.0 alpha:0.45]}];
    _searchField.returnKeyType = UIReturnKeySearch;
    _searchField.clearButtonMode = UITextFieldViewModeWhileEditing;
    _searchField.autocorrectionType = UITextAutocorrectionTypeNo;
    _searchField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _searchField.spellCheckingType = UITextSpellCheckingTypeNo;
    _searchField.delegate = self;
    _searchField.keyboardAppearance = UIKeyboardAppearanceDark;
    [_searchField addTarget:self action:@selector(searchTextChanged:)
           forControlEvents:UIControlEventEditingChanged];
    [self.view addSubview:_searchField];

    UIView *pad = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 34, 40)];
    UIImageView *magnifier = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"magnifyingglass"]];
    magnifier.tintColor = [UIColor colorWithWhite:1.0 alpha:0.55];
    magnifier.frame = CGRectMake(12, 11, 18, 18);
    magnifier.contentMode = UIViewContentModeScaleAspectFit;
    [pad addSubview:magnifier];
    _searchField.leftView = pad;
    _searchField.leftViewMode = UITextFieldViewModeAlways;

    _keyboardHint = [[UILabel alloc] initWithFrame:CGRectMake(16, top + 44, width - 8, 32)];
    _keyboardHint.text = @"当前 App 占着系统键盘，点一下输入框或先回桌面再搜；也可以直接滚动列表";
    _keyboardHint.textColor = [UIColor colorWithWhite:1.0 alpha:0.5];
    _keyboardHint.font = [UIFont systemFontOfSize:11.5];
    _keyboardHint.numberOfLines = 2;
    _keyboardHint.hidden = YES;
    [self.view addSubview:_keyboardHint];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleKeyboardWillShow:)
                                                 name:UIKeyboardWillShowNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleKeyboardWillHide:)
                                                 name:UIKeyboardWillHideNotification
                                               object:nil];
}

- (void)searchTextChanged:(UITextField *)field {
    self.query = field.text ?: @"";
    [self applyQuery:self.query];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

- (void)textFieldDidBeginEditing:(UITextField *)textField {
    // 系统键盘只服务前台 scene：App 在前台时这里会一直等不到键盘，
    // 与其让用户以为卡死，不如把原因和替代方式直接写出来。
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.keyboardHint.hidden = self.keyboardVisible;
    });
}

- (void)handleKeyboardWillShow:(NSNotification *)note {
    self.keyboardVisible = YES;
    self.keyboardHint.hidden = YES;
    self.bottomBar.hidden = YES;

    CGRect keyboard = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    UIEdgeInsets inset = self.tableView.contentInset;
    inset.bottom = keyboard.size.height + 16.0;
    self.tableView.contentInset = inset;
    self.tableView.scrollIndicatorInsets = inset;
}

- (void)handleKeyboardWillHide:(NSNotification *)note {
    self.keyboardVisible = NO;
    self.bottomBar.hidden = NO;
    UIEdgeInsets inset = self.tableView.contentInset;
    inset.bottom = 78.0;
    self.tableView.contentInset = inset;
    self.tableView.scrollIndicatorInsets = inset;
}

- (void)applyQuery:(NSString *)searchText {
    if (searchText.length == 0) {
        self.filteredApps = self.allApps;
    } else {
        NSPredicate *predicate = [NSPredicate predicateWithBlock:^BOOL(SFAppInfo *info, NSDictionary *bindings) {
            return [info.displayName localizedCaseInsensitiveContainsString:searchText] ||
                   [info.bundleIdentifier localizedCaseInsensitiveContainsString:searchText];
        }];
        self.filteredApps = [self.allApps filteredArrayUsingPredicate:predicate];
    }
    [self.tableView reloadData];
}

- (void)buildBottomBar {
    CGFloat height = 54.0;
    CGFloat y = self.view.bounds.size.height - height - 12.0;

    UIVisualEffectView *bar = [[UIVisualEffectView alloc] initWithEffect:
        [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterialDark]];
    bar.frame = CGRectMake(16, y, self.view.bounds.size.width - 32, height);
    bar.layer.cornerRadius = 16.0;
    bar.clipsToBounds = YES;
    bar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    [self.view addSubview:bar];
    self.bottomBar = bar;

    UIButton *settings = [UIButton buttonWithType:UIButtonTypeSystem];
    [settings setTitle:@"设置" forState:UIControlStateNormal];
    [settings setImage:[UIImage systemImageNamed:@"gearshape.fill"] forState:UIControlStateNormal];
    settings.tintColor = [UIColor whiteColor];
    settings.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    settings.frame = CGRectMake(8, 0, (bar.bounds.size.width - 16) / 2.0, height);
    [settings addTarget:self action:@selector(handleSettings) forControlEvents:UIControlEventTouchUpInside];
    [bar.contentView addSubview:settings];

    UIButton *diagnose = [UIButton buttonWithType:UIButtonTypeSystem];
    [diagnose setTitle:@"自检" forState:UIControlStateNormal];
    [diagnose setImage:[UIImage systemImageNamed:@"stethoscope"] forState:UIControlStateNormal];
    diagnose.tintColor = [UIColor whiteColor];
    diagnose.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    diagnose.frame = CGRectMake(8 + (bar.bounds.size.width - 16) / 2.0, 0,
                                (bar.bounds.size.width - 16) / 2.0, height);
    [diagnose addTarget:self action:@selector(handleDiagnostics) forControlEvents:UIControlEventTouchUpInside];
    [bar.contentView addSubview:diagnose];

    // 列表底部留出空间，别被这条挡住
    self.tableView.contentInset = UIEdgeInsetsMake(0, 0, height + 24.0, 0);
    self.tableView.scrollIndicatorInsets = self.tableView.contentInset;
}

- (void)handleDiagnostics {
    if (self.onOpenDiagnostics) self.onOpenDiagnostics();
}

- (void)buildTableView {
    CGFloat top = SFTopInset() + (self.hasHiddenStrip ? 170.0 : 92.0);
    _tableView = [[UITableView alloc] initWithFrame:CGRectMake(0, top,
                                                               self.view.bounds.size.width,
                                                               self.view.bounds.size.height - top)
                                              style:UITableViewStylePlain];
    _tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _tableView.backgroundColor = [UIColor clearColor];
    _tableView.separatorColor = [UIColor colorWithWhite:1.0 alpha:0.08];
    _tableView.dataSource = self;
    _tableView.delegate = self;
    _tableView.rowHeight = 60;
    _tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [_tableView registerClass:[SFAppCell class] forCellReuseIdentifier:SFAppCellIdentifier];
    [self.view addSubview:_tableView];
}

- (void)handleSettings {
    if (self.onOpenSettings) self.onOpenSettings();
}

- (void)handleClose {
    [self.searchField resignFirstResponder];
    if (self.onDismiss) self.onDismiss();
}

#pragma mark - 搜索（走自绘键盘）

#pragma mark - UITableView

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.filteredApps.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    SFAppCell *cell = [tableView dequeueReusableCellWithIdentifier:SFAppCellIdentifier forIndexPath:indexPath];
    SFAppInfo *info = self.filteredApps[indexPath.row];

    cell.nameLabel.text = info.displayName;
    cell.identifierLabel.text = info.bundleIdentifier;

    UIImage *cached = self.iconCache[info.bundleIdentifier];
    if (cached) {
        cell.appIconView.image = cached;
    } else {
        cell.appIconView.image = nil;
        NSString *bid = info.bundleIdentifier;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            UIImage *icon = [SFAppInfo iconForBundleIdentifier:bid];
            if (!icon) return;
            dispatch_async(dispatch_get_main_queue(), ^{
                self.iconCache[bid] = icon;
                // 列表可能在取图期间被搜索结果刷新，拿当前可见 cell 直接替换更安全
                if (indexPath.row < (NSInteger)self.filteredApps.count) {
                    SFAppCell *visibleCell = (SFAppCell *)[tableView cellForRowAtIndexPath:indexPath];
                    if (visibleCell) visibleCell.appIconView.image = icon;
                }
            });
        });
    }
    return cell;
}

// 手指按到某一行就先预热那个 App，抬起手才算点中 —— 又是一段白赚的启动时间
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [self.searchField resignFirstResponder];
    if (indexPath.row >= (NSInteger)self.filteredApps.count) return;
    SFAppInfo *info = self.filteredApps[indexPath.row];
    [SFAppListProvider rememberBundleIdentifier:info.bundleIdentifier];
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.onSelect) self.onSelect(info);
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    [self.searchField resignFirstResponder];
}

- (void)tableView:(UITableView *)tableView didHighlightRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.row < (NSInteger)self.filteredApps.count) {
        [SFSceneRegistry prewarmBundleIdentifier:self.filteredApps[indexPath.row].bundleIdentifier];
    }
}

@end
