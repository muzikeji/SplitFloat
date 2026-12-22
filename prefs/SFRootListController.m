#import "SFRootListController.h"
#import "SFSettingsFile.h"
#import "SFTheme.h"
#import "SFModularCell.h"
#import "SFMuziAuth.h"
#import <objc/message.h>
#import <notify.h>
#import <spawn.h>
#import <signal.h>
#import <sys/sysctl.h>
#import <dlfcn.h>
#import <UIKit/UIKit.h>

// PSSpecifier 的 values / titleDictionary 是私有 ivar，plist 解析会自动填，
// 代码建分段控件时必须显式调用这个运行时方法，否则分段控件不渲染。
@interface PSSpecifier (SFSegment)
- (void)setValues:(NSArray *)values titles:(NSArray *)titles;
@end

static NSString *const kSFVersion = @"3.9.0";

// 在设置里直接做自检：设置面板本身能加载（说明 bundle 没问题），
// 那就让它替我们去查「插件本体到底有没有被 SpringBoard 加载」。
static NSString *SFPrimaryPath(void) {
#ifdef ROOTHIDE_BUILD
    return jbroot(SF_SETTINGS_RELATIVE);
#else
    return SF_SETTINGS_RELATIVE;
#endif
}

static NSString *SFBundleDiagnosis(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray *lines = [NSMutableArray array];

    NSMutableArray *logPaths = [NSMutableArray arrayWithObject:@"/var/mobile/Library/Caches/SplitFloat.log"];
    NSString *jbrootLog = jbroot(@"/var/mobile/Library/Caches/SplitFloat.log");
    if (jbrootLog.length && ![logPaths containsObject:jbrootLog]) [logPaths addObject:jbrootLog];
    NSString *logPath = nil;
    NSDictionary *logAttrs = nil;
    for (NSString *candidate in logPaths) {
        NSDictionary *attrs = [fm attributesOfItemAtPath:candidate error:NULL];
        if (attrs) { logPath = candidate; logAttrs = attrs; break; }
    }
    if (logAttrs) {
        NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
        formatter.dateFormat = @"MM-dd HH:mm";
        [lines addObject:[NSString stringWithFormat:@"插件本体：已加载（日志 %@）",
                          [formatter stringFromDate:logAttrs[NSFileModificationDate]]]];
    } else {
        [lines addObject:@"插件本体：未加载（没有日志，说明 dylib 没进 SpringBoard）"];
    }

    NSArray *roots = @[@"/var/jb", @"/"];
    NSMutableArray *candidates = [NSMutableArray arrayWithArray:roots];
    for (NSString *dir in @[@"/var/containers/Bundle/Application"]) {
        for (NSString *name in [fm contentsOfDirectoryAtPath:dir error:NULL]) {
            if ([name hasPrefix:@".jbroot"]) [candidates addObject:[dir stringByAppendingPathComponent:name]];
        }
    }

    for (NSString *root in candidates) {
        NSString *dl = [root stringByAppendingPathComponent:@"Library/MobileSubstrate/DynamicLibraries"];
        NSString *dylib = [dl stringByAppendingPathComponent:@"SplitFloat.dylib"];
        if (![fm fileExistsAtPath:dylib]) continue;

        NSString *jbLink = [dl stringByAppendingPathComponent:@".jbroot"];
        NSString *linkTarget = [fm destinationOfSymbolicLinkAtPath:jbLink error:NULL];
        NSString *substrate = [root stringByAppendingPathComponent:@"usr/lib/libsubstrate.dylib"];
        [lines addObject:[NSString stringWithFormat:@"%@：dylib 有 / .jbroot %@ → %@ / substrate %@",
                          [root isEqualToString:@"/"] ? @"真实根" : [root lastPathComponent],
                          linkTarget ? @"有" : @"无",
                          linkTarget ?: @"?",
                          [fm fileExistsAtPath:substrate] ? @"有" : @"无"]];

        // 同目录里还有哪些 tweak？如果只有我们一个，说明这不是系统扫的目录
        NSArray *siblings = [fm contentsOfDirectoryAtPath:dl error:NULL];
        NSMutableArray *dylibs = [NSMutableArray array];
        for (NSString *f in siblings) if ([f hasSuffix:@".dylib"]) [dylibs addObject:f];
        [lines addObject:[NSString stringWithFormat:@"同目录 tweak %lu 个：%@", (unsigned long)dylibs.count,
                          [dylibs componentsJoinedByString:@", "]]];
    }

    if (lines.count <= 1) [lines addObject:@"没有在任何注入目录里找到 SplitFloat.dylib"];

    // 设置文件
    [lines addObject:[NSString stringWithFormat:@"设置文件：%@", SFPrimaryPath()]];

    // postinst 生成的安装报告（含注入目录清单、.jbroot 指向、substrate 位置）
    NSString *report = nil;
    NSMutableArray *reportPaths = [NSMutableArray arrayWithObject:@"/var/mobile/Library/Caches/SplitFloat.install"];
    NSString *jbReport = jbroot(@"/var/mobile/Library/Caches/SplitFloat.install");
    if (jbReport.length && ![reportPaths containsObject:jbReport]) [reportPaths addObject:jbReport];
    for (NSString *p in reportPaths) {
        NSString *text = [NSString stringWithContentsOfFile:p encoding:NSUTF8StringEncoding error:NULL];
        if (text.length) { report = text; break; }
    }
    if (report.length) {
        if (report.length > 1400) report = [report substringFromIndex:report.length - 1400];
        [lines addObject:report];
    } else {
        [lines addObject:@"没有安装报告（postinst 没跑或路径不可读）"];
    }
    return [lines componentsJoinedByString:@"\n"];
}



static NSMutableDictionary *SFLoad(void) {
    NSMutableDictionary *merged = [NSMutableDictionary dictionary];
    for (NSString *path in @[SFPrimaryPath(), SF_SETTINGS_RELATIVE]) {
        NSDictionary *disk = [NSDictionary dictionaryWithContentsOfFile:path];
        if (disk) [merged addEntriesFromDictionary:disk];
    }
    return merged;
}

static void SFSave(NSDictionary *settings) {
    // 同时写 jbroot 展开路径和普通路径：插件端会自己挑能看到的那份
    for (NSString *path in @[SFPrimaryPath(), SF_SETTINGS_RELATIVE]) {
        NSString *dir = [path stringByDeletingLastPathComponent];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:NULL];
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

@implementation SFRootListController

- (UITableViewStyle)tableViewStyle {
    // 用普通 grouped（cell 满宽），卡片留白全部由 SFTheme 自己控制，
    // 避免 insetGrouped 自带的缩进和我们的 16pt 叠加成两层边距。
    return UITableViewStyleGrouped;
}

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key = specifier.properties[@"key"];
    id value = SFLoad()[key];
    return value ?: specifier.properties[@"default"];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = specifier.properties[@"key"];
    if (key.length == 0) return;
    NSMutableDictionary *settings = SFLoad();
    if (value) {
        settings[key] = value;
    } else {
        [settings removeObjectForKey:key];
    }
    SFSave(settings);
}

#pragma mark - 构造界面

#pragma mark - 构造界面（模块化：卡片 + 彩色图标）

static NSString *const kSFCellSwitch  = @"SFModularSwitchCell";
static NSString *const kSFCellSlider  = @"SFModularSliderCell";
static NSString *const kSFCellSegment = @"SFModularSegmentCell";
static NSString *const kSFCellRow     = @"SFModularCell";

- (void)addSection:(NSMutableArray *)specs title:(NSString *)title icon:(NSString *)icon
             accent:(UIColor *)accent footer:(NSString *)footer {
    // 第 0 行：高度 1 的空分组格（只为切出一个 section）
    PSSpecifier *empty = [PSSpecifier emptyGroupSpecifier];
    [empty setProperty:@1.0 forKey:@"height"];
    if (footer.length) [empty setProperty:footer forKey:@"footerText"];
    [specs addObject:empty];

    // 第 1 行：我们自己的分区标题行（彩色图标 + 彩色粗体标题，卡片之外）
    PSSpecifier *header = [PSSpecifier preferenceSpecifierNamed:title
                                                         target:nil set:nil get:nil detail:nil
                                                           cell:PSStaticTextCell edit:nil];
    [header setProperty:@"SFHeaderCell" forKey:@"cellClass"];
    [header setProperty:@40.0 forKey:@"height"];
    [header setProperty:icon ?: @"" forKey:@"SFIcon"];
    [header setProperty:accent ?: SFAccentBlue() forKey:@"SFAccent"];
    [specs addObject:header];
}

- (PSSpecifier *)styled:(PSSpecifier *)spec icon:(NSString *)icon accent:(UIColor *)accent subtitle:(NSString *)subtitle {
    [spec setProperty:icon ?: @"" forKey:@"SFIcon"];
    [spec setProperty:accent ?: SFAccentBlue() forKey:@"SFAccent"];
    if (subtitle.length) [spec setProperty:subtitle forKey:@"SFSubtitle"];
    return spec;
}

- (PSSpecifier *)switchRow:(NSString *)title key:(NSString *)key fallback:(BOOL)fallback
                      icon:(NSString *)icon accent:(UIColor *)accent {
    PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:title
                                                      target:self
                                                         set:@selector(setPreferenceValue:specifier:)
                                                         get:@selector(readPreferenceValue:)
                                                      detail:nil
                                                        cell:PSSwitchCell
                                                        edit:nil];
    [spec setProperty:kSFCellSwitch forKey:@"cellClass"];
    [spec setProperty:key forKey:@"key"];
    [spec setProperty:@(fallback) forKey:@"default"];
    [spec setProperty:@52.0 forKey:@"height"];
    return [self styled:spec icon:icon accent:accent subtitle:nil];
}

- (PSSpecifier *)sliderRow:(NSString *)title key:(NSString *)key fallback:(double)fallback
                       min:(double)min max:(double)max interval:(double)interval
                      icon:(NSString *)icon accent:(UIColor *)accent {
    PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:title
                                                      target:self
                                                         set:@selector(setPreferenceValue:specifier:)
                                                         get:@selector(readPreferenceValue:)
                                                      detail:nil
                                                        cell:PSSliderCell
                                                        edit:nil];
    [spec setProperty:kSFCellSlider forKey:@"cellClass"];
    [spec setProperty:key forKey:@"key"];
    [spec setProperty:@(fallback) forKey:@"default"];
    [spec setProperty:@(min) forKey:@"min"];
    [spec setProperty:@(max) forKey:@"max"];
    [spec setProperty:@(interval) forKey:@"interval"];
    [spec setProperty:@YES forKey:@"showValue"];
    [spec setProperty:@68.0 forKey:@"height"];
    return [self styled:spec icon:icon accent:accent subtitle:nil];
}

- (PSSpecifier *)segmentRow:(NSString *)title key:(NSString *)key
                     values:(NSArray *)values titles:(NSArray *)titles fallback:(id)fallback
                       icon:(NSString *)icon accent:(UIColor *)accent {
    PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:title
                                                      target:self
                                                         set:@selector(setPreferenceValue:specifier:)
                                                         get:@selector(readPreferenceValue:)
                                                      detail:nil
                                                        cell:PSSegmentCell
                                                        edit:nil];
    [spec setProperty:kSFCellSegment forKey:@"cellClass"];
    [spec setProperty:key forKey:@"key"];
    [spec setProperty:fallback forKey:@"default"];
    [spec setProperty:values forKey:@"SFValues"];
    [spec setProperty:titles forKey:@"SFTitles"];
    [spec setValues:values titles:titles];
    [spec setProperty:@80.0 forKey:@"height"];
    return [self styled:spec icon:icon accent:accent subtitle:nil];
}

/// 可点的一行：SFModularCell 自己渲染图标 / 标题 / 副标题 / 右侧值，
/// 点击统一走 SFAction（在 tableView:didSelectRowAtIndexPath: 里派发）
- (PSSpecifier *)actionRow:(NSString *)title action:(NSString *)action
                      icon:(NSString *)icon accent:(UIColor *)accent
                  subtitle:(NSString *)subtitle value:(NSString *)value
                  chevron:(BOOL)chevron button:(BOOL)button {
    PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:title
                                                      target:self
                                                         set:nil
                                                         get:nil
                                                      detail:nil
                                                        cell:PSButtonCell
                                                        edit:nil];
    [spec setProperty:kSFCellRow forKey:@"cellClass"];
    if (action.length) [spec setProperty:action forKey:@"SFAction"];
    if (button) [spec setProperty:@YES forKey:@"SFButton"];
    if (chevron) [spec setProperty:@YES forKey:@"SFChevron"];
    if (value.length) [spec setProperty:value forKey:@"SFValue"];
    [spec setProperty:@(subtitle.length ? 66.0 : 52.0) forKey:@"height"];
    return [self styled:spec icon:icon accent:accent subtitle:subtitle];
}

- (PSSpecifier *)infoRow:(NSString *)title text:(NSString *)text icon:(NSString *)icon accent:(UIColor *)accent {
    PSSpecifier *spec = [self actionRow:title action:@"showInfo:" icon:icon accent:accent
                               subtitle:nil value:nil chevron:YES button:NO];
    [spec setProperty:text forKey:@"SFInfoText"];
    return spec;
}

- (PSSpecifier *)aboutRow:(NSString *)title subtitle:(NSString *)subtitle url:(NSString *)url
                     icon:(NSString *)icon accent:(UIColor *)accent {
    PSSpecifier *spec = [self actionRow:title action:@"openDeveloper:" icon:icon accent:accent
                               subtitle:subtitle value:nil chevron:YES button:NO];
    [spec setProperty:url forKey:@"SFURL"];
    return spec;
}

- (NSArray *)specifiers {
    if (!_specifiers) {
        NSMutableArray *specs = [NSMutableArray array];
        BOOL activated = SFIsActivated();
        NSString *udid = SFLicenseUDID();
        NSString *udidShort = udid;
        if (udid.length > 22) {
            udidShort = [NSString stringWithFormat:@"%@…%@", [udid substringToIndex:8],
                          [udid substringFromIndex:udid.length - 6]];
        }
        if (udidShort.length == 0) udidShort = @"读取失败";

        // ---- Hero 卡：渐变 + 版本 + 启用/授权状态 ----
        PSSpecifier *hero = [PSSpecifier preferenceSpecifierNamed:@""
                                                           target:nil
                                                              set:nil
                                                              get:nil
                                                           detail:nil
                                                             cell:PSStaticTextCell
                                                             edit:nil];
        [hero setProperty:@"SFHeroCell" forKey:@"cellClass"];
        [hero setProperty:@176.0 forKey:@"height"];
        [hero setProperty:kSFVersion forKey:@"SFHeroVersion"];
        [hero setProperty:@(activated) forKey:@"SFHeroActivated"];
        [hero setProperty:@"licenseAction:" forKey:@"SFAction"];
        [specs addObject:hero];

        // ---- 授权（与 MUPill 同一套：同一激活码，同一共享存储）----
        [self addSection:specs title:@"授权" icon:@"checkmark.shield.fill" accent:SFAccentOrange() footer:nil];
        [specs addObject:[self actionRow:@"授权状态"
                                  action:@"licenseAction:"
                                    icon:activated ? @"checkmark.seal.fill" : @"exclamationmark.triangle.fill"
                                  accent:activated ? SFAccentTeal() : SFAccentOrange()
                                subtitle:activated ? @"已激活 · 与 MUPill 共用同一个激活码"
                                                   : @"未激活 · 点这里输入激活码"
                                   value:nil chevron:YES button:NO]];
        [specs addObject:[self actionRow:@"输入激活码"
                                  action:@"activateAction:"
                                    icon:@"key.fill" accent:SFAccentOrange()
                                subtitle:activated ? @"换码 / 重新激活" : @"MUPill 买过的码直接可用"
                                   value:nil chevron:YES button:NO]];
        if (activated) {
            [specs addObject:[self actionRow:@"注销本设备授权"
                                      action:@"deactivateAction:"
                                        icon:@"trash.fill" accent:SFAccentRed()
                                    subtitle:@"MUPill 那边也会一起失效" value:nil chevron:YES button:NO]];
        }
        [specs addObject:[self actionRow:@"复制设备 UDID"
                                  action:@"copyUDIDAction:"
                                    icon:@"doc.on.doc.fill" accent:SFAccentBlue()
                                subtitle:udidShort value:nil chevron:NO button:NO]];
        [specs addObject:[self infoRow:@"ⓘ 关于授权"
                                  text:@"MuziSplit 用的是 MUPill 那套在线授权（Ed25519 验签 + 7 天令牌自动续期）。\n\n"
                                       @"· 同一个激活码同时激活 MUPill 与 MuziSplit，激活状态两边共享：\n"
                                       @"  在哪边激活都算，在哪边注销都会一起失效。\n"
                                       @"· 授权与设备绑定，换机要重新激活；激活后每 7 天自动续期，不需要手动操作。\n"
                                       @"· 没有激活时插件本体仍会加载，但开小窗会被拦下并提示去激活。\n"
                                       @"· 激活码要联网校验，请保证设备能访问授权服务器。"
                                   icon:@"info.circle.fill" accent:SFAccentGray()]];

        // ---- 玩法与手势 ----
        [self addSection:specs title:@"玩法与手势" icon:@"hand.tap.fill" accent:SFAccentPink() footer:nil];
        [specs addObject:[self infoRow:@"ⓘ 玩法与手势"
                                  text:@"把任意 App 装进悬浮小窗里实时运行，可以同时开多个。\n\n"
                                       @"小窗上：\n"
                                       @"· 顶部细条轻点 → 切回 App 原生全屏\n"
                                       @"· 顶部细条拖动 → 移动；右上角 × → 缩成图标\n"
                                       @"· 卡片任意位置按下 → 立刻置顶\n"
                                       @"· 底部往上划超过一半 → 关闭（跟手，不用松手）\n"
                                       @"· 右下角斜箭头拖动 → 等比例缩放\n"
                                       @"· 双指长按 → 直接关闭\n\n"
                                       @"缩小后的图标：\n"
                                       @"· 上下拖动 → 挪开位置，避开别的 App 的按钮\n"
                                       @"· 轻点 → 还原小窗；长按 → 直接关掉\n"
                                       @"· 闲置到设定时间 → 自动收起，从把手面板顶部还原\n\n"
                                       @"唤出：\n"
                                       @"· 点右缘把手 → App 面板；往屏幕里一划 → 直接展开面板；长按把手 → 设置\n"
                                       @"· 桌面多指双击 → App 面板\n"
                                       @"· 桌面长按 App 图标 → 「悬浮启动」"
                                   icon:@"sparkles" accent:SFAccentPink()]];

        // ---- 唤出 ----
        [self addSection:specs title:@"唤出" icon:@"hand.point.up.left.fill" accent:SFAccentBlue() footer:nil];
        [specs addObject:[self switchRow:@"右缘把手" key:@"SFEnableEdgeHandle" fallback:YES
                                    icon:@"sidebar.right" accent:SFAccentBlue()]];
        [specs addObject:[self sliderRow:@"把手透明度" key:@"SFEdgeHandleAlpha"
                                fallback:0.35 min:0.05 max:1.0 interval:0.05
                                    icon:@"circle.lefthalf.filled" accent:SFAccentBlue()]];
        [specs addObject:[self segmentRow:@"把手颜色" key:@"SFEdgeHandleColor"
                                   values:@[@"#FFFFFF", @"#C8C8C8", @"#3C9DFF", @"#38D39F", @"#FFCC33"]
                                   titles:@[@"白", @"灰", @"蓝", @"绿", @"黄"]
                                 fallback:@"#FFFFFF"
                                     icon:@"paintpalette.fill" accent:SFAccentBlue()]];
        [specs addObject:[self switchRow:@"桌面多指双击" key:@"SFEnableSummonGesture" fallback:YES
                                    icon:@"hand.tap.fill" accent:SFAccentBlue()]];
        [specs addObject:[self segmentRow:@"手指数" key:@"SFSummonTouchCount"
                                   values:@[@2, @3, @4]
                                   titles:@[@"两指", @"三指", @"四指"]
                                 fallback:@3
                                     icon:@"hand.point.up.left.fill" accent:SFAccentBlue()]];
        [specs addObject:[self switchRow:@"图标长按「悬浮启动」" key:@"SFEnableIconMenu" fallback:YES
                                    icon:@"square.on.square" accent:SFAccentBlue()]];
        [specs addObject:[self switchRow:@"URL Schemes 唤起也走浮窗" key:@"SFURLSchemeFloating" fallback:YES
                                    icon:@"link" accent:SFAccentBlue()]];
        [specs addObject:[self switchRow:@"搜索框点不动时自动回桌面调键盘"
                                    key:@"SFPickerAutoHomeForKeyboard" fallback:YES
                                    icon:@"keyboard" accent:SFAccentBlue()]];
        [specs addObject:[self infoRow:@"ⓘ 关于唤出"
                                  text:@"把手和手势至少留一个：把手关掉时会缩成一个几乎看不见的小点，仍可点开。\n\n"
                                       @"把手可以上下拖动换位置，往屏幕里面一划就直接打开 App 面板；"
                                       @"透明度越低越不碍眼；颜色改的是把手本体、描边和箭头。\n\n"
                                       @"「URL Schemes 唤起也走浮窗」：别的 App 里点链接跳到微信 / 淘宝这类，"
                                       @"不再全屏打开，而是直接开成小窗。\n\n"
                                       @"面板里点搜索框如果等不到系统键盘（前台 App 占着键盘），"
                                       @"会自动把那个 App 挂起一下、把键盘让出来，面板是全屏的，看不出跳转。\n\n"
                                       @"多指双击在桌面上生效：几根手指同时轻点屏幕即打开 App 面板。\n\n"
                                       @"「图标长按悬浮启动」打开后，桌面长按任意 App 图标，菜单里会多一项，点一下直接开小窗。"
                                   icon:@"info.circle.fill" accent:SFAccentGray()]];

        // ---- 小窗 ----
        [self addSection:specs title:@"小窗" icon:@"rectangle.on.rectangle" accent:SFAccentTeal() footer:nil];
        [specs addObject:[self sliderRow:@"宽度占屏比" key:@"SFWindowWidthRatio"
                                fallback:0.62 min:0.3 max:0.95 interval:0.01
                                    icon:@"arrow.left.and.right" accent:SFAccentTeal()]];
        [specs addObject:[self switchRow:@"键盘 / 相机独立图层" key:@"SFEnableExternalLayerWindow" fallback:YES
                                    icon:@"square.stack.3d.up.fill" accent:SFAccentTeal()]];
        [specs addObject:[self switchRow:@"小窗压过一切（会挡住授权弹窗）" key:@"SFHighWindowLevel" fallback:NO
                                    icon:@"square.stack.fill" accent:SFAccentTeal()]];
        [specs addObject:[self switchRow:@"关闭小窗时结束 App" key:@"SFKillAppOnClose" fallback:NO
                                    icon:@"xmark.circle.fill" accent:SFAccentTeal()]];
        [specs addObject:[self segmentRow:@"最多同时小窗" key:@"SFMaxWindows"
                                   values:@[@3, @4, @5]
                                   titles:@[@"3 个", @"4 个", @"5 个"]
                                 fallback:@5
                                     icon:@"square.grid.2x2.fill" accent:SFAccentTeal()]];
        [specs addObject:[self segmentRow:@"缩小时的图标位置" key:@"SFMinimizeTopRight"
                                   values:@[@1, @0]
                                   titles:@[@"右上角", @"左上角"]
                                 fallback:@1
                                     icon:@"arrow.up.right" accent:SFAccentTeal()]];
        [specs addObject:[self infoRow:@"ⓘ 关于小窗"
                                  text:@"小窗比例和屏幕完全一致，App 画面铺满、没有黑边，所以只调宽度。\n"
                                       @"只影响之后新开的小窗；已有小窗拖右下角即可等比例缩放。\n\n"
                                       @"键盘 / 相机独立图层：键盘必须放到独立窗口才不会在卡片里被裁掉，默认开。"
                                       @"相机预览走卡片本身，跟着小窗一起缩放。\n\n"
                                       @"相机为什么现在能用了：相机是否放行是相机守护进程（mediaserverd）判的，"
                                       @"不是 App 自己判的。插件新增了一个注入守护进程的小补丁，"
                                       @"只对「当前最上层那个小窗里的 App」把「后台可用相机」报成允许。\n\n"
                                       @"「小窗压过一切」默认关。关着的时候，相机 / 麦克风 / 相册的「允许访问」"
                                       @"弹窗才能压在小窗上面被点掉；开着会把小窗顶到系统弹窗之上，"
                                       @"代价是这类授权弹窗被小窗遮住，点了相机像没反应。\n\n"
                                       @"超过数量上限时会自动收起最早打开的那个。\n\n"
                                       @"面板里长按任意 App 可以「收藏」，收藏的 App 置顶单独一组显示。"
                                   icon:@"info.circle.fill" accent:SFAccentGray()]];

        // ---- 缩小图标 ----
        [self addSection:specs title:@"缩小图标" icon:@"arrow.down.right.and.arrow.up.left" accent:SFAccentPurple() footer:nil];
        [specs addObject:[self sliderRow:@"图标大小" key:@"SFMinimizedIconSize"
                                fallback:52 min:36 max:84 interval:1
                                    icon:@"aspectratio" accent:SFAccentPurple()]];
        [specs addObject:[self segmentRow:@"无操作自动收纳" key:@"SFMinimizedIconAutoHideDelay"
                                   values:@[@0, @1, @5, @10, @30, @60, @(-1)]
                                   titles:@[@"关", @"1 秒", @"5 秒", @"10 秒", @"30 秒", @"60 秒", @"自定义"]
                                 fallback:@10
                                     icon:@"timer" accent:SFAccentPurple()]];
        [specs addObject:[self sliderRow:@"自定义收纳秒数" key:@"SFMinimizedIconAutoHideCustom"
                                fallback:15 min:1 max:300 interval:1
                                    icon:@"hourglass" accent:SFAccentPurple()]];
        [specs addObject:[self infoRow:@"ⓘ 关于缩小图标"
                                  text:@"图标大小改完立即生效，已经缩小的图标也会跟着变。\n\n"
                                       @"收纳时间到了以后，图标会自动从屏幕上消失，不再挡着别的 App；"
                                       @"点右缘把手打开面板，被收起的 App 排在最上面一条，点一下即还原。\n\n"
                                       @"「自定义」：先把上面拨到「自定义」，再用下面那行调秒数（1–300）。\n\n"
                                       @"图标可以上下拖动，位置会被记住。"
                                   icon:@"info.circle.fill" accent:SFAccentGray()]];

        // ---- 维护 ----
        [self addSection:specs title:@"维护" icon:@"wrench.and.screwdriver.fill" accent:SFAccentGray() footer:nil];
        [specs addObject:[self infoRow:@"ⓘ 关于 MuziSplit"
                                  text:[NSString stringWithFormat:@"版本 %@\n\n"
                                       @"设置写在同一份 plist，插件实时读取，改完立即生效；"
                                       @"换唤出方式后如果没反应，注销一次 SpringBoard。\n\n"
                                       @"日志（排查用）：/var/mobile/Library/Caches/SplitFloat.log", kSFVersion]
                                   icon:@"info.circle.fill" accent:SFAccentGray()]];
        [specs addObject:[self actionRow:@"恢复默认值" action:@"resetSettings:" icon:@"arrow.counterclockwise"
                                  accent:SFAccentGray() subtitle:@"授权状态不受影响" value:nil chevron:NO button:YES]];
        [specs addObject:[self actionRow:@"注销 SpringBoard" action:@"respringDevice:" icon:@"power"
                                  accent:SFAccentRed() subtitle:nil value:nil chevron:NO button:YES]];

        // ---- 关于（从 MUPill 搬过来）----
        [self addSection:specs title:@"关于" icon:@"heart.fill" accent:SFAccentPink() footer:[NSString stringWithFormat:@"MuziSplit %@ © 2026 • by Muzi\n与 MUPill 同一套授权，同一张激活码", kSFVersion]];
        [specs addObject:[self aboutRow:@"加入 QQ 群" subtitle:@"群号 806146241"
                                    url:@"https://qun.qq.com/universal-share/share?ac=1&authKey=aey19ZXlzUALdRdRgvP6aZZmPV2lRIeOYZvHiP0OrTKw9ar1gOjKGX%2Bi2QGvQ62T&busi_data=eyJncm91cENvZGUiOiI4MDYxNDYyNDEiLCJ0b2tlbiI6IjMwZGNlcDB4QmZaVEZVUStOTzdkU2ZDVzdiRTJJY1cwOFIrVDFsOUM3Vmc0K05tUXBSb0d4NGhHR2hyOEFxc04iLCJ1aW4iOiI1Njc5NDUwMSJ9&data=JCmmDxJEv8-s-rZtLqjPeLaiyoe5sLjDb6s2TT6tZlO7t5JLIlH-fIFVldYGeisr181ijMizL4gTCDKGmExqBg&svctype=4&tempid=h5_group_info"
                                   icon:@"person.2.fill" accent:SFAccentPink()]];
        [specs addObject:[self aboutRow:@"GitHub" subtitle:@"github.com/muzikeji"
                                    url:@"https://github.com/muzikeji"
                                   icon:@"chevron.left.forwardslash.chevron.right" accent:SFAccentPurple()]];
        [specs addObject:[self aboutRow:@"Sini921 · 合作开发者" subtitle:@"sini921.github.io"
                                    url:@"https://github.com/Sini921/sini921.github.io"
                                   icon:@"person.crop.circle.fill" accent:SFAccentBlue()]];
        [specs addObject:[self aboutRow:@"木子源 · 软件源" subtitle:@"muzikeji.github.io/sileo"
                                    url:@"sileo://source/https://muzikeji.github.io/sileo"
                                   icon:@"shippingbox.fill" accent:SFAccentOrange()]];

        _specifiers = specs;
    }
    return _specifiers;
}

#pragma mark - 点击派发

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
    PSSpecifier *spec = [cell isKindOfClass:[PSTableCell class]] ? [(PSTableCell *)cell specifier] : nil;
    NSString *action = [spec propertyForKey:@"SFAction"];
    if (action.length) {
        SEL selector = NSSelectorFromString(action);
        if ([self respondsToSelector:selector]) {
            ((void (*)(id, SEL, id))objc_msgSend)(self, selector, spec);
            return;
        }
    }
    [super tableView:tableView didSelectRowAtIndexPath:indexPath];
}

#pragma mark - 授权

- (void)showInfo:(PSSpecifier *)specifier {
    NSString *text = [specifier propertyForKey:@"SFInfoText"];
    [self sfAlertTitle:[specifier name] message:text ?: @""];
}

- (void)sfAlertTitle:(NSString *)title message:(NSString *)message {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                       message:message
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
        UIViewController *host = self;
        while (host.presentedViewController) host = host.presentedViewController;
        [host presentViewController:alert animated:YES completion:nil];
    });
}

- (void)licenseAction:(PSSpecifier *)specifier {
    if (!SFIsActivated()) {
        [self activateAction:specifier];
        return;
    }
    NSString *udid = SFLicenseUDID();
    [self sfAlertTitle:@"已激活"
               message:[NSString stringWithFormat:@"MuziSplit 与 MUPill 共用同一张激活码。\n\n设备 UDID：\n%@\n\n令牌 7 天自动续期，不用管它。", udid]];
}

- (void)activateAction:(PSSpecifier *)specifier {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"激活 MuziSplit"
                                                                   message:@"输入 MUPill 同款激活码，一次激活两边通用。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"粘贴激活码";
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"激活" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        NSString *code = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:
                          [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (code.length == 0) {
            [self sfAlertTitle:@"激活失败" message:@"激活码不能为空"];
            return;
        }
        UIAlertController *progress = [UIAlertController alertControllerWithTitle:@"正在激活"
                                                                          message:@"正在连接授权服务器…"
                                                                   preferredStyle:UIAlertControllerStyleAlert];
        UIViewController *host = self;
        while (host.presentedViewController) host = host.presentedViewController;
        [host presentViewController:progress animated:YES completion:^{
            SFActivateWithCode(code, ^(BOOL success, NSString *message) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [progress dismissViewControllerAnimated:YES completion:^{
                        if (success) {
                            notify_post(SF_SETTINGS_NOTIFY);   // 让 SpringBoard 立刻刷新授权缓存
                            self->_specifiers = nil;
                            [self reloadSpecifiers];
                            [self sfAlertTitle:@"激活成功"
                                       message:@"MuziSplit 已激活。\nMUPill 与 MuziSplit 共用这张激活码，两边现在都是已激活状态。"];
                        } else {
                            [self sfAlertTitle:@"激活失败" message:message ?: @"请稍后重试"];
                        }
                    }];
                });
            });
        }];
    }]];
    UIViewController *host = self;
    while (host.presentedViewController) host = host.presentedViewController;
    [host presentViewController:alert animated:YES completion:nil];
}

- (void)deactivateAction:(PSSpecifier *)specifier {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"注销本设备授权"
                                                                   message:@"注销后 MuziSplit 与 MUPill 都会变成未激活，需要重新输入激活码。"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"注销" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        SFDeactivateLicense();
        notify_post(SF_SETTINGS_NOTIFY);
        self->_specifiers = nil;
        [self reloadSpecifiers];
        [self sfAlertTitle:@"已注销" message:@"本设备授权已清除。"];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    alert.popoverPresentationController.sourceView = self.view;
    alert.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2, self.view.bounds.size.height / 2, 1, 1);
    UIViewController *host = self;
    while (host.presentedViewController) host = host.presentedViewController;
    [host presentViewController:alert animated:YES completion:nil];
}

- (void)copyUDIDAction:(PSSpecifier *)specifier {
    NSString *udid = SFLicenseUDID();
    if (udid.length == 0) {
        [self sfAlertTitle:@"读取失败" message:@"没能读到设备 UDID，请稍后重试。"];
        return;
    }
    [UIPasteboard generalPasteboard].string = udid;
    [self sfAlertTitle:@"已复制 UDID" message:udid];
}

- (void)openDeveloper:(PSSpecifier *)specifier {
    NSString *string = [specifier propertyForKey:@"SFURL"];
    NSURL *url = string.length ? [NSURL URLWithString:string] : nil;
    if (!url) return;
    [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.table.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.table.backgroundColor = [UIColor systemGroupedBackgroundColor];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.table.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.table.backgroundColor = [UIColor systemGroupedBackgroundColor];
    if (@available(iOS 15.0, *)) {
        self.table.sectionHeaderTopPadding = 8.0;
    }
}

- (void)testDylibLoad {
    NSString *path = jbroot(@"/Library/MobileSubstrate/DynamicLibraries/SplitFloat.dylib");
    NSMutableString *msg = [NSMutableString stringWithFormat:@"路径：%@\n\n", path];
    void *handle = dlopen(path.fileSystemRepresentation, RTLD_LAZY | RTLD_LOCAL);
    if (handle) {
        [msg appendString:@"结果：加载成功。\n\n说明 dylib 本身和依赖都没问题，问题出在 SpringBoard 的注入环节。"];
    } else {
        const char *err = dlerror();
        [msg appendFormat:@"结果：加载失败。\n\ndyld 报错：\n%s", err ?: "（无信息）"];
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"dylib 加载测试"
                                                                  message:msg
                                                           preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)resetSettings:(id)sender {
    for (NSString *path in @[SFPrimaryPath(), SF_SETTINGS_RELATIVE]) {
        [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
    }
    notify_post(SF_SETTINGS_NOTIFY);
    _specifiers = nil;
    [self reloadSpecifiers];
}

- (void)respringDevice:(id)sender {
    SFRespring();
}

@end
