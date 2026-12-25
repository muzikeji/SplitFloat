//  MuziSplit 设置面板 5.0.0（Apple 工具链构建版）
//
//  设计：卡片式模块化布局
//  · 顶部渐变 Hero（图标 + 名称 + 版本/状态胶囊）
//  · 每个分组标题带彩色图标
//  · 行内图标 + 脚注说明
//  所有自定义绘制都在本文件内完成，不依赖额外类。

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

static NSString *const kSFVersion = @"5.5.3";

// 面板追踪日志：设置进程崩掉时崩溃报告经常落不了盘，这里把每一步立刻写文件，
// 事后看最后一行就知道停在哪一步。路径 /var/mobile/Library/Caches/MuziSplit-prefs.log
static NSString *SFBreadcrumbPath(void) {
    static NSString *path = nil;
    if (path) return path;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *dirs = [NSArray arrayWithObjects:@"/var/mobile/Library/Caches", NSTemporaryDirectory(), nil];
    for (NSString *dir in dirs) {
        if (dir.length == 0) continue;
        if ([fm isWritableFileAtPath:dir]) {
            path = [dir stringByAppendingPathComponent:@"MuziSplit-prefs.log"];
            return path;
        }
    }
    return nil;
}

static void SFBreadcrumb(NSString *fmt, ...) {
    static int budget = 160;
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
    NSString *line = [NSString stringWithFormat:@"%@ %@\n", [NSDate date], msg];
    [[old stringByAppendingString:line] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

@interface SFLogViewController : UIViewController
@property (nonatomic, copy) NSString *logText;
@end


@interface PSSpecifier (SFSegment)
- (void)setValues:(NSArray *)values titles:(NSArray *)titles;
@end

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

#pragma mark - 分组标题图标

static NSArray *SFGroupMeta(void) {
    static NSArray *meta = nil;
    if (!meta) {
        meta = [NSArray arrayWithObjects:
                [NSArray arrayWithObjects:@"dial.medium.fill", [UIColor colorWithRed:1.00 green:0.36 blue:0.55 alpha:1], @"唤出方式", nil],
                [NSArray arrayWithObjects:@"macwindow", [UIColor colorWithRed:0.36 green:0.55 blue:1.00 alpha:1], @"小窗", nil],
                [NSArray arrayWithObjects:@"rectangle.compress.vertical", [UIColor colorWithRed:1.00 green:0.62 blue:0.10 alpha:1], @"缩小图标", nil],
                [NSArray arrayWithObjects:@"hand.draw.fill", [UIColor colorWithRed:0.22 green:0.78 blue:0.62 alpha:1], @"玩法与手势", nil],
                [NSArray arrayWithObjects:@"info.circle.fill", [UIColor colorWithRed:0.55 green:0.55 blue:0.58 alpha:1], @"关于 MuziSplit", nil],
                nil];
    }
    return meta;
}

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

- (PSSpecifier *)row:(NSString *)title
                key:(NSString *)key
               cell:(PSCellType)cellType
            default:(id)def
               icon:(NSString *)icon
             extras:(NSDictionary *)extras {
    PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:title
                                                       target:self
                                                          set:@selector(setPreferenceValue:specifier:)
                                                          get:@selector(readPreferenceValue:)
                                                       detail:nil
                                                     cell:cellType
                                                         edit:nil];
    if (!spec) return nil;
    [spec setProperty:key forKey:@"key"];
    if (def) [spec setProperty:def forKey:@"default"];
    if (icon) [spec setProperty:icon forKey:@"icon"];
    for (NSString *k in extras) [spec setProperty:[extras objectForKey:k] forKey:k];
    return spec;
}

- (PSSpecifier *)sw:(NSString *)title key:(NSString *)key def:(BOOL)def icon:(NSString *)icon {
    return [self row:title key:key cell:PSSwitchCell default:[NSNumber numberWithBool:def] icon:icon extras:nil];
}

- (PSSpecifier *)sl:(NSString *)title key:(NSString *)key def:(double)def lo:(double)lo hi:(double)hi icon:(NSString *)icon {
    return [self row:title key:key cell:PSSliderCell
             default:[NSNumber numberWithDouble:def] icon:icon
              extras:[NSDictionary dictionaryWithObjectsAndKeys:
                      [NSNumber numberWithDouble:lo], @"min",
                      [NSNumber numberWithDouble:hi], @"max",
                      [NSNumber numberWithBool:YES], @"showValue", nil]];
}

- (PSSpecifier *)seg:(NSString *)title key:(NSString *)key
              values:(NSArray *)values titles:(NSArray *)titles def:(id)def icon:(NSString *)icon {
    PSSpecifier *spec = [self row:title key:key cell:PSSegmentCell default:def icon:icon extras:nil];
    if ([spec respondsToSelector:@selector(setValues:titles:)]) {
        [spec setValues:values titles:titles];
    }
    return spec;
}

- (PSSpecifier *)info:(NSString *)title text:(NSString *)text {
    PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:title target:self set:nil get:nil
                                                       detail:nil cell:PSButtonCell edit:nil];
    [spec setButtonAction:@selector(showInfo:)];
    [spec setProperty:text forKey:@"SFInfoText"];
    return spec;
}

- (PSSpecifier *)button:(NSString *)title action:(SEL)action icon:(NSString *)icon {
    PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:title target:self set:nil get:nil
                                                       detail:nil cell:PSButtonCell edit:nil];
    [spec setButtonAction:action];
    if (icon) [spec setProperty:icon forKey:@"icon"];
    return spec;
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

        [specs addObject:[self group:@"唤出方式"
                              footer:@"把手和手势至少留一个：把手全关时会退成几乎看不见的小点，仍可点开。改动即时生效。"]];
        [specs addObject:[self sw:@"边缘把手" key:@"SFEnableEdgeHandle" def:YES icon:@"sf_handle.png"]];
        [specs addObject:[self seg:@"把手贴哪一边" key:@"SFEdgeHandleSide"
                           values:[NSArray arrayWithObjects:@"right", @"left", nil]
                           titles:[NSArray arrayWithObjects:@"贴右缘", @"贴左缘", nil]
                              def:@"right" icon:@"sf_handle.png"]];
        [specs addObject:[self sl:@"把手透明度" key:@"SFEdgeHandleAlpha" def:0.35 lo:0.05 hi:1.0 icon:@"sf_handle.png"]];
        [specs addObject:[self seg:@"把手颜色" key:@"SFEdgeHandleColor"
                           values:[NSArray arrayWithObjects:@"#FFFFFF", @"#C8C8C8", @"#3C9DFF", @"#38D39F", @"#FFCC33", nil]
                           titles:[NSArray arrayWithObjects:@"白", @"灰", @"蓝", @"绿", @"黄", nil]
                              def:@"#FFFFFF" icon:@"sf_handle.png"]];
        [specs addObject:[self sw:@"桌面多指双击唤起" key:@"SFEnableSummonGesture" def:YES icon:@"sf_hand.png"]];
        [specs addObject:[self seg:@"手指数" key:@"SFSummonTouchCount"
                           values:[NSArray arrayWithObjects:[NSNumber numberWithInt:2], [NSNumber numberWithInt:3], [NSNumber numberWithInt:4], nil]
                           titles:[NSArray arrayWithObjects:@"两指", @"三指", @"四指", nil]
                              def:[NSNumber numberWithInt:3] icon:@"sf_hand.png"]];
        [specs addObject:[self sw:@"图标长按「悬浮启动」" key:@"SFEnableIconMenu" def:YES icon:@"sf_hand.png"]];
        [specs addObject:[self sw:@"URL Schemes 唤起也走浮窗" key:@"SFURLSchemeFloating" def:YES icon:@"sf_link.png"]];
        [specs addObject:[self sw:@"搜索框点不动时自动回桌面调键盘" key:@"SFPickerAutoHomeForKeyboard" def:YES icon:@"sf_link.png"]];
        [specs addObject:[self sw:@"锁定窗口不跟随旋转（实验）" key:@"SFLockWindowRotation" def:NO icon:@"sf_window.png"]];
        [specs addObject:[self sw:@"注销后显示「已加载」横幅" key:@"SFShowLoadBanner" def:NO icon:@"sf_link.png"]];
        [specs addObject:[self info:@"关于唤出" text:@"「URL Schemes 唤起也走浮窗」：别的 App 里点链接跳到微信 / 淘宝这类，不再全屏打开，而是直接开成小窗。\n\n「搜索框点不动时自动回桌面调键盘」：面板里点搜索框如果等不到系统键盘（前台 App 占着键盘），会把那个 App 挂起一下、把键盘让出来。\n\n把手可以上下拖动换位置；贴左边还是贴右边由上面「把手贴哪一边」决定，横屏翻过来也始终贴边，不会跟着重力转到屏幕中间；往屏幕里面一划直接打开 App 面板。"]];

        [specs addObject:[self group:@"小窗"
                              footer:@"只影响之后新开的小窗；已有小窗拖右下角即可等比例缩放。"]];
        [specs addObject:[self sl:@"宽度占屏比" key:@"SFWindowWidthRatio" def:0.62 lo:0.3 hi:0.95 icon:@"sf_window.png"]];
        [specs addObject:[self sw:@"键盘 / 相机独立图层" key:@"SFEnableExternalLayerWindow" def:YES icon:@"sf_window.png"]];
        [specs addObject:[self sw:@"小窗压过一切（会挡住授权弹窗）" key:@"SFHighWindowLevel" def:NO icon:@"sf_window.png"]];
        [specs addObject:[self sw:@"关闭小窗时结束 App" key:@"SFKillAppOnClose" def:NO icon:@"sf_window.png"]];
        [specs addObject:[self seg:@"最多同时小窗" key:@"SFMaxWindows"
                           values:[NSArray arrayWithObjects:[NSNumber numberWithInt:3], [NSNumber numberWithInt:4], [NSNumber numberWithInt:5], nil]
                           titles:[NSArray arrayWithObjects:@"3 个", @"4 个", @"5 个", nil]
                              def:[NSNumber numberWithInt:5] icon:@"sf_window.png"]];
        [specs addObject:[self seg:@"缩小时的图标位置" key:@"SFMinimizeTopRight"
                           values:[NSArray arrayWithObjects:[NSNumber numberWithInt:1], [NSNumber numberWithInt:0], nil]
                           titles:[NSArray arrayWithObjects:@"右上角", @"左上角", nil]
                              def:[NSNumber numberWithInt:1] icon:@"sf_mini.png"]];
        [specs addObject:[self info:@"关于小窗" text:@"小窗比例和屏幕完全一致，App 画面铺满、没有黑边，所以只调宽度。\n\n键盘必须放到独立窗口才不会在卡片里被裁掉，默认开。\n\n「小窗压过一切」默认关。关着的时候，相机 / 麦克风 / 相册授权弹窗才能压在小窗上面被点掉。\n\n超过数量上限时自动收起最早打开的那个。"]];

        [specs addObject:[self group:@"缩小图标"
                              footer:@"收纳后图标从屏幕上消失，不再挡着别的 App；点右缘把手打开面板，被收起的 App 排在最上面一条。"]];
        [specs addObject:[self sl:@"图标大小" key:@"SFMinimizedIconSize" def:52 lo:36 hi:84 icon:@"sf_mini.png"]];
        [specs addObject:[self seg:@"无操作自动收纳" key:@"SFMinimizedIconAutoHideDelay"
                           values:[NSArray arrayWithObjects:[NSNumber numberWithInt:0], [NSNumber numberWithInt:1], [NSNumber numberWithInt:5], [NSNumber numberWithInt:10], [NSNumber numberWithInt:30], [NSNumber numberWithInt:60], [NSNumber numberWithInt:-1], nil]
                           titles:[NSArray arrayWithObjects:@"关", @"1 秒", @"5 秒", @"10 秒", @"30 秒", @"60 秒", @"自定义", nil]
                              def:[NSNumber numberWithInt:10] icon:@"sf_mini.png"]];
        [specs addObject:[self sl:@"自定义收纳秒数" key:@"SFMinimizedIconAutoHideCustom" def:15 lo:1 hi:300 icon:@"sf_mini.png"]];
        [specs addObject:[self info:@"关于缩小图标" text:@"图标大小改完立即生效，已经缩小的图标也会跟着变。\n\n「自定义」：先把上面拨到「自定义」，再用下面那行调秒数（1–300）。\n\n图标可以上下拖动，位置会被记住。"]];

        [specs addObject:[self group:@"玩法与手势"
                              footer:@"唤出\n· 点屏幕右缘把手 → App 面板（长按把手直达设置）\n· 桌面多指双击 → App 面板\n· 桌面长按任意 App 图标 → 「悬浮启动」\n\n小窗上\n· 顶部细条轻点 → 切回原生全屏；拖动 → 移动\n· 右上角 × → 缩成图标\n· 卡片任意位置按下 → 立刻置顶\n· 底部上划超过一半 → 关闭（跟手，不用松手）\n· 右下角斜箭头拖动 → 等比例缩放\n· 双指长按 → 直接关闭\n\n缩小后的图标\n· 上下拖动 → 挪位置；轻点 → 还原；长按 → 关闭"]];

        [specs addObject:[self group:@"关于 MuziSplit"
                              footer:[NSString stringWithFormat:@"版本 %@\n设置文件：%@\n日志：/var/mobile/Library/Caches/SplitFloat.log",
                                      kSFVersion, SFPrimaryPath()]]];
        [specs addObject:[self button:@"运行自检（判断插件是否在跑）" action:@selector(runSelfCheck:) icon:@"sf_info.png"]];
        [specs addObject:[self button:@"查看运行日志" action:@selector(showLogs:) icon:@"sf_info.png"]];
        [specs addObject:[self button:@"恢复默认值" action:@selector(resetSettings:) icon:@"sf_info.png"]];
        [specs addObject:[self button:@"注销 SpringBoard" action:@selector(respringDevice:) icon:@"sf_info.png"]];

        _specifiers = specs;
        } @catch (NSException *e) {
            SFBreadcrumb(@"spec:EXCEPTION %@: %@", e.name, e.reason);
            if (!_specifiers) _specifiers = [NSArray array];
        }
        SFBreadcrumb(@"spec:build-end count=%lu", (unsigned long)[_specifiers count]);
    }
    return _specifiers;
}


#pragma mark - 渐变 Hero

- (UIView *)heroView {
    CGFloat width = self.view.bounds.size.width - 40.0;
    if (width <= 0) width = 340.0;

    UIView *hero = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 150)];
    hero.layer.cornerRadius = 22.0;
    if (@available(iOS 13.0, *)) hero.layer.cornerCurve = kCACornerCurveContinuous;
    hero.layer.masksToBounds = YES;

    CAGradientLayer *grad = [CAGradientLayer layer];
    grad.frame = hero.bounds;
    grad.colors = [NSArray arrayWithObjects:(id)SFAccent.CGColor, (id)SFAccent2.CGColor, nil];
    grad.startPoint = CGPointMake(0, 0);
    grad.endPoint = CGPointMake(1, 1);
    [hero.layer addSublayer:grad];

    UIView *iconTile = [[UIView alloc] initWithFrame:CGRectMake(20, 22, 46, 46)];
    iconTile.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.22];
    iconTile.layer.cornerRadius = 12.0;
    if (@available(iOS 13.0, *)) iconTile.layer.cornerCurve = kCACornerCurveContinuous;
    [hero addSubview:iconTile];

    UIImageView *glyph = [[UIImageView alloc] initWithFrame:CGRectMake(11, 11, 24, 24)];
    if ([UIImage respondsToSelector:@selector(systemImageNamed:)]) {
        glyph.image = [UIImage systemImageNamed:@"rectangle.on.rectangle"];
        glyph.tintColor = [UIColor whiteColor];
    }
    [iconTile addSubview:glyph];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(78, 20, width - 100, 30)];
    title.text = @"MuziSplit";
    title.font = [UIFont systemFontOfSize:24 weight:UIFontWeightBold];
    title.textColor = [UIColor whiteColor];
    [hero addSubview:title];

    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(78, 50, width - 100, 18)];
    sub.text = @"悬浮多窗 · 实时画面";
    sub.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    sub.textColor = [UIColor colorWithWhite:1.0 alpha:0.85];
    [hero addSubview:sub];

    NSArray *chips = [NSArray arrayWithObjects:
                      [NSString stringWithFormat:@"v%@", kSFVersion], @"已安装", @"即时生效", nil];
    CGFloat x = 20.0;
    for (NSString *text in chips) {
        CGFloat w = [text sizeWithAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold]}].width + 24.0;
        if (x + w > width - 12) break;
        UIView *chip = [[UIView alloc] initWithFrame:CGRectMake(x, 88, w, 26)];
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

    UIView *wrap = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 166)];
    CGRect f = hero.frame;
    f.origin.x = 20.0;
    f.origin.y = 8.0;
    hero.frame = f;
    [wrap addSubview:hero];
    return wrap;
}

- (void)viewDidLoad {
    SFBreadcrumb(@"vdl:enter 5.5.3");
    [super viewDidLoad];
    SFBreadcrumb(@"vdl:super-done");
    UITableView *tv = nil;
    if ([self respondsToSelector:@selector(table)]) tv = [self table];
    if (!tv) {
        for (UIView *v in self.view.subviews) {
            if ([v isKindOfClass:[UITableView class]]) { tv = (UITableView *)v; break; }
        }
    }
    if (tv) {
        tv.tableHeaderView = [self heroView];
        tv.backgroundColor = [UIColor colorWithRed:0.95 green:0.95 blue:0.97 alpha:1.0];
    }
    if ([self respondsToSelector:@selector(setTitle:)]) self.title = @"MuziSplit";
    SFBreadcrumb(@"vdl:done sections=%ld", (long)[tv numberOfSections]);
}

#pragma mark - 分组标题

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

#pragma mark - 动作


- (NSArray<NSString *> *)logFilePaths {
    NSMutableArray *paths = [NSMutableArray arrayWithObject:@"/var/mobile/Library/Caches/SplitFloat.log"];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *base = @"/var/containers/Bundle/Application";
    for (NSString *name in [fm contentsOfDirectoryAtPath:base error:NULL]) {
        if (![name hasPrefix:@".jbroot"]) continue;
        NSString *path = [NSString stringWithFormat:@"%@/%@/var/mobile/Library/Caches/SplitFloat.log", base, name];
        if (![paths containsObject:path]) [paths addObject:path];
    }
    return paths;
}

- (void)showLogs:(id)sender {
    NSMutableString *text = [NSMutableString string];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *path in [self logFilePaths]) {
        if (![fm fileExistsAtPath:path]) continue;
        NSData *data = [NSData dataWithContentsOfFile:path];
        if (data.length == 0) continue;
        NSUInteger limit = 80 * 1024;
        if (data.length > limit) data = [data subdataWithRange:NSMakeRange(data.length - limit, limit)];
        NSString *chunk = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (chunk.length == 0) continue;
        [text appendFormat:@"===== %@ =====\n%@\n", path, chunk];
    }
    if (text.length == 0) {
        [text appendString:@"没找到日志文件。说明插件在 SpringBoard 里没有被加载（或者日志被清理了）。\n路径：/var/mobile/Library/Caches/SplitFloat.log"];
    }

    SFLogViewController *controller = [[SFLogViewController alloc] init];
    controller.logText = text;
    if (self.navigationController) {
        [self.navigationController pushViewController:controller animated:YES];
    } else {
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:controller];
        [self presentViewController:nav animated:YES completion:nil];
    }
}


- (NSString *)logTail {
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *path in [self logFilePaths]) {
        if (![fm fileExistsAtPath:path]) continue;
        NSData *data = [NSData dataWithContentsOfFile:path];
        if (data.length == 0) continue;
        NSUInteger limit = 24 * 1024;
        if (data.length > limit) data = [data subdataWithRange:NSMakeRange(data.length - limit, limit)];
        NSString *chunk = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (chunk.length) return chunk;
    }
    return nil;
}

static NSMutableSet *gSFSelfCheckHits = nil;

static void SFSelfCheckObserver(CFNotificationCenterRef center, void *observer,
                                CFNotificationName name, const void *object,
                                CFDictionaryRef userInfo) {
    NSString *identifier = (__bridge NSString *)name;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!gSFSelfCheckHits) gSFSelfCheckHits = [NSMutableSet set];
        if (identifier.length) [gSFSelfCheckHits addObject:identifier];
    });
}

- (NSArray<NSString *> *)dylibReport {
    NSMutableArray *lines = [NSMutableArray array];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray *candidates = [NSMutableArray arrayWithObjects:
        @"/Library/MobileSubstrate/DynamicLibraries/SplitFloat.dylib",
        @"/var/jb/Library/MobileSubstrate/DynamicLibraries/SplitFloat.dylib", nil];
    NSString *base = @"/var/containers/Bundle/Application";
    for (NSString *name in [fm contentsOfDirectoryAtPath:base error:NULL]) {
        if (![name hasPrefix:@".jbroot"]) continue;
        NSString *path = [NSString stringWithFormat:@"%@/%@/Library/MobileSubstrate/DynamicLibraries/SplitFloat.dylib", base, name];
        if (![candidates containsObject:path]) [candidates addObject:path];
    }
    for (NSString *path in candidates) {
        NSDictionary *attrs = [fm attributesOfItemAtPath:path error:NULL];
        if (!attrs) {
            [lines addObject:[NSString stringWithFormat:@"✗ %@", path]];
        } else {
            NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
            formatter.dateFormat = @"MM-dd HH:mm";
            [lines addObject:[NSString stringWithFormat:@"✓ %@  %llu KB  %@", path,
                              [attrs fileSize] / 1024,
                              [formatter stringFromDate:[attrs fileModificationDate]]]];
        }
    }
    return lines;
}

- (void)runSelfCheck:(id)sender {
    if (!gSFSelfCheckHits) gSFSelfCheckHits = [NSMutableSet set];
    [gSFSelfCheckHits removeAllObjects];

    NSArray<NSString *> *names = @[@"com.muzikeji.splitfloat.selfcheck.alive",
                                   @"com.muzikeji.splitfloat.selfcheck.a",
                                   @"com.muzikeji.splitfloat.selfcheck.b",
                                   @"com.muzikeji.splitfloat.selfcheck.c"];
    CFNotificationCenterRef center = CFNotificationCenterGetDarwinNotifyCenter();
    for (NSString *name in names) {
        CFNotificationCenterAddObserver(center, NULL, SFSelfCheckObserver,
                                        (__bridge CFStringRef)name, NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
    }

    CFNotificationCenterPostNotification(center,
                                         CFSTR("com.muzikeji.splitfloat.selfcheck"),
                                         NULL, NULL, true);

    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        for (NSString *name in names) {
            CFNotificationCenterRemoveObserver(center, NULL, (__bridge CFStringRef)name, NULL);
        }

        NSDictionary *state = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("SFSelfCheckState"),
                                                                         CFSTR("com.muzikeji.splitfloat.prefs")));
        BOOL prefsAlive = NO;
        if ([state isKindOfClass:[NSDictionary class]]) {
            NSTimeInterval stamp = [[state objectForKey:@"time"] doubleValue];
            prefsAlive = ([[NSDate date] timeIntervalSince1970] - stamp) < 120.0;
        }

        NSMutableString *text = [NSMutableString string];
        [text appendString:@"=== SpringBoard 回话 ===\n"];
        if ([gSFSelfCheckHits containsObject:names[0]]) {
            [text appendString:@"✓ 收到 alive：插件 dylib 在 SpringBoard 里加载并运行了。\n"];
            if ([gSFSelfCheckHits containsObject:names[1]]) {
                [text appendString:@"✓ 状态 a：已启动 + 把手在屏上（入口正常，问题在小窗构建）。\n"];
            } else if ([gSFSelfCheckHits containsObject:names[2]]) {
                [text appendString:@"⚠ 状态 b：已启动，但把手不在屏上（窗口没显示出来）。\n"];
            } else if ([gSFSelfCheckHits containsObject:names[3]]) {
                [text appendString:@"⚠ 状态 c：插件加载了，但 start 没跑起来（入口没安装）。\n"];
            }
        } else if (prefsAlive) {
            [text appendString:@"✓ 通知没收到，但偏好里读到了刚写入的状态：插件在跑，通知通道被拦。\n"];
            [text appendFormat:@"  started=%@ 把手=%@ 小窗=%@ 空间=%@\n",
             [state objectForKey:@"started"], [state objectForKey:@"handle"],
             [state objectForKey:@"windows"], [state objectForKey:@"space"]];
        } else {
            [text appendString:@"✗ 一条回话都没收到，偏好里也没有新状态：这个 dylib 没有被 SpringBoard 加载（或加载时崩了被跳过）。\n"];
        }

        [text appendString:@"\n=== 设备上的 dylib ===\n"];
        [text appendString:[[self dylibReport] componentsJoinedByString:@"\n"]];

        NSString *tail = [self logTail];
        [text appendString:@"\n\n=== 最近日志 ===\n"];
        [text appendString:tail.length ? tail : @"（没有日志文件：说明 SpringBoard 侧连写日志都没跑到，或写盘被拒）"];

        SFLogViewController *controller = [[SFLogViewController alloc] init];
        controller.logText = text;
        if (self.navigationController) {
            [self.navigationController pushViewController:controller animated:YES];
        } else {
            UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:controller];
            [self presentViewController:nav animated:YES completion:nil];
        }
    });
}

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

#pragma mark - 运行日志


@implementation SFLogViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"运行日志";
    if ([self.view respondsToSelector:@selector(setBackgroundColor:)]) {
        self.view.backgroundColor = [UIColor systemBackgroundColor];
    }
    UITextView *textView = [[UITextView alloc] initWithFrame:self.view.bounds];
    textView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    textView.editable = NO;
    textView.alwaysBounceVertical = YES;
    textView.font = [UIFont monospacedSystemFontOfSize:10 weight:UIFontWeightRegular];
    textView.text = self.logText.length ? self.logText : @"日志还是空的。";
    [self.view addSubview:textView];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"复制"
                                         style:UIBarButtonItemStylePlain
                                        target:self
                                        action:@selector(copyLog)];
}

- (void)copyLog {
    [UIPasteboard generalPasteboard].string = self.logText ?: @"";
}

@end
