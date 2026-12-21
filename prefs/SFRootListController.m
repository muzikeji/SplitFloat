#import "SFRootListController.h"
#import "SFSettingsFile.h"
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

static NSString *const kSFVersion = @"3.4.3";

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
    return UITableViewStyleInsetGrouped;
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

- (PSSpecifier *)group:(NSString *)title footer:(NSString *)footer {
    PSSpecifier *group = [PSSpecifier groupSpecifierWithName:title];
    if (footer.length) [group setProperty:footer forKey:@"footerText"];
    return group;
}

- (PSSpecifier *)switchRow:(NSString *)title key:(NSString *)key fallback:(BOOL)fallback {
    PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:title
                                                      target:self
                                                         set:@selector(setPreferenceValue:specifier:)
                                                         get:@selector(readPreferenceValue:)
                                                      detail:nil
                                                        cell:PSSwitchCell
                                                        edit:nil];
    [spec setProperty:key forKey:@"key"];
    [spec setProperty:@(fallback) forKey:@"default"];
    return spec;
}

- (PSSpecifier *)sliderRow:(NSString *)title
                       key:(NSString *)key
                  fallback:(double)fallback
                       min:(double)min
                       max:(double)max
                  interval:(double)interval {
    PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:title
                                                      target:self
                                                         set:@selector(setPreferenceValue:specifier:)
                                                         get:@selector(readPreferenceValue:)
                                                      detail:nil
                                                        cell:PSSliderCell
                                                        edit:nil];
    [spec setProperty:key forKey:@"key"];
    [spec setProperty:@(fallback) forKey:@"default"];
    [spec setProperty:@(min) forKey:@"min"];
    [spec setProperty:@(max) forKey:@"max"];
    [spec setProperty:@(interval) forKey:@"interval"];
    [spec setProperty:@YES forKey:@"showValue"];
    return spec;
}

- (PSSpecifier *)segmentRow:(NSString *)title
                       key:(NSString *)key
                    values:(NSArray *)values
                    titles:(NSArray *)titles
                  fallback:(id)fallback {
    PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:title
                                                      target:self
                                                         set:@selector(setPreferenceValue:specifier:)
                                                         get:@selector(readPreferenceValue:)
                                                      detail:nil
                                                        cell:PSSegmentCell
                                                        edit:nil];
    [spec setProperty:key forKey:@"key"];
    [spec setProperty:fallback forKey:@"default"];
    [spec setValues:values titles:titles];
    return spec;
}

- (PSSpecifier *)buttonRow:(NSString *)title detail:(NSString *)detail action:(SEL)action {
    PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:title
                                                      target:self
                                                         set:nil
                                                         get:nil
                                                      detail:nil
                                                        cell:PSButtonCell
                                                        edit:nil];
    [spec setProperty:NSStringFromSelector(action) forKey:@"actionSelector"];
    [spec setButtonAction:action];
    if (detail.length) [spec setProperty:detail forKey:@"subtitle"];
    return spec;
}

- (NSArray *)specifiers {
    if (!_specifiers) {
        NSMutableArray *specs = [NSMutableArray array];

        [specs addObject:[self group:@"MuziSplit · 功能简介"
                              footer:@"把任意 App 装进一个悬浮小窗里跑，画面是实时的，不是截图。\n"
                                     @"· 多开：默认最多 5 个，点任意位置即置顶\n"
                                     @"· 画面锁屏幕比例，App 原生全屏，四周不留黑边\n"
                                     @"· 小窗里键盘、相机、扫码都能正常用\n"
                                     @"· 点顶部横条 → 切回 App 原生全屏；右上角 × → 缩成图标\n"
                                     @"· 缩小的图标可上下拖、闲置自动收纳，收起后仍能从把手面板顶部还原"]];
        [specs addObject:[self group:@"唤出方式"
                              footer:@"把手和手势至少留一个：把手关掉时会变成一个几乎看不见的小点，仍然可以点开。改完立即生效。"]];
        [specs addObject:[self switchRow:@"右缘把手" key:@"SFEnableEdgeHandle" fallback:YES]];
        [specs addObject:[self sliderRow:@"把手透明度" key:@"SFEdgeHandleAlpha"
                                fallback:0.35 min:0.05 max:1.0 interval:0.05]];
        [specs addObject:[self segmentRow:@"把手颜色" key:@"SFEdgeHandleColor"
                                   values:@[@"#FFFFFF", @"#C8C8C8", @"#3C9DFF", @"#38D39F", @"#FFCC33"]
                                   titles:@[@"白", @"灰", @"蓝", @"绿", @"黄"]
                                 fallback:@"#FFFFFF"]];
        [specs addObject:[self switchRow:@"桌面多指双击" key:@"SFEnableSummonGesture" fallback:YES]];
        [specs addObject:[self switchRow:@"图标长按「悬浮启动」" key:@"SFEnableIconMenu" fallback:YES]];
        [specs addObject:[self segmentRow:@"手指数" key:@"SFSummonTouchCount"
                                   values:@[@2, @3, @4]
                                   titles:@[@"两指", @"三指", @"四指"]
                                 fallback:@3]];

        [specs addObject:[self group:@"小窗尺寸"
                              footer:@"小窗比例和屏幕完全一致，App 画面正好铺满、没有黑边，所以只需要调宽度。\n只影响之后新打开的小窗；已有小窗拖右下角即可等比例缩放。\n关闭小窗：在卡片最底部往上划（或双指长按）。"]];
        [specs addObject:[self sliderRow:@"宽度占屏比" key:@"SFWindowWidthRatio"
                                fallback:0.62 min:0.3 max:0.95 interval:0.01]];

        [specs addObject:[self group:@"缩小图标"
                              footer:@"缩成图标后可以上下拖动，避开别的 App 的关键按钮；拖动后的位置会记住。\n「无操作自动收纳」到时间后图标会缩进右缘把手（或左上角把手位置），点一下立刻还原。"]];
        [specs addObject:[self sliderRow:@"图标大小" key:@"SFMinimizedIconSize"
                                fallback:52 min:36 max:84 interval:1]];
        [specs addObject:[self segmentRow:@"无操作自动收纳" key:@"SFMinimizedIconAutoHideDelay"
                                   values:@[@0, @1, @5, @10, @30, @60, @(-1)]
                                   titles:@[@"关", @"1 秒", @"5 秒", @"10 秒", @"30 秒", @"60 秒", @"自定义"]
                                 fallback:@10]];
        [specs addObject:[self sliderRow:@"自定义收纳秒数" key:@"SFMinimizedIconAutoHideCustom"
                                fallback:15 min:1 max:300 interval:1]];

        [specs addObject:[self group:@"窗口行为"
                              footer:@"键盘 / 相机走独立高层级窗口，小窗里才能正常打字和扫码。"]];
        [specs addObject:[self switchRow:@"键盘 / 相机独立图层" key:@"SFEnableExternalLayerWindow" fallback:YES]];
        [specs addObject:[self switchRow:@"小窗压过系统弹窗" key:@"SFHighWindowLevel" fallback:YES]];
        [specs addObject:[self switchRow:@"关闭小窗时结束 App" key:@"SFKillAppOnClose" fallback:NO]];
        [specs addObject:[self segmentRow:@"缩小时的图标位置" key:@"SFMinimizeTopRight"
                                   values:@[@1, @0]
                                   titles:@[@"右上角", @"左上角"]
                                 fallback:@1]];
        [specs addObject:[self segmentRow:@"最多同时小窗" key:@"SFMaxWindows"
                                   values:@[@3, @4, @5]
                                   titles:@[@"3 个", @"4 个", @"5 个"]
                                 fallback:@5]];
        [specs addObject:[self group:@"实验"
                              footer:@"后台渲染：拦截系统的场景去激活，让小窗里的 App 真正出画面。默认关闭，开启后如果 SpringBoard 变得不稳定就先关掉它。"]];
        [specs addObject:[self switchRow:@"后台渲染（场景保活）" key:@"SFEnableKeepAlive" fallback:NO]];

        [specs addObject:[self group:@"手势与操作"
                              footer:@"小窗上\n"
                                     @"· 顶部细条轻点 → 切回该 App 原生全屏\n"
                                     @"· 顶部细条拖动 → 移动小窗；右上角 × → 缩成图标\n"
                                     @"· 卡片任意位置按下 → 立刻置顶\n"
                                     @"· 底部往上划，超过卡片一半 → 关闭小窗（跟手，不用松手）\n"
                                     @"· 右下角斜箭头拖动 → 等比例缩放（热区 64pt，箭头常显）\n"
                                     @"· 双指长按 → 直接关闭\n\n"
                                     @"缩小的图标\n"
                                     @"· 上下拖动 → 挪开位置，避开别的 App 的关键按钮\n"
                                     @"· 轻点 → 还原小窗；长按 → 直接关掉\n"
                                     @"· 闲置到设定时间 → 自动收起，从把手面板顶部还原\n\n"
                                     @"唤出\n"
                                     @"· 点右缘把手 → 打开 App 面板；长按把手 → 进设置\n"
                                     @"· 桌面多指双击 → 打开 App 面板\n"
                                     @"· 桌面长按 App 图标 → 菜单里的「悬浮启动」"]];
        [specs addObject:[self group:@"维护"
                              footer:[NSString stringWithFormat:@"MuziSplit %@ · 改完立即生效，无需注销（换唤出方式建议注销一次）", kSFVersion]]];
        [specs addObject:[self buttonRow:@"恢复默认值" detail:nil action:@selector(resetSettings)]];
        [specs addObject:[self buttonRow:@"注销 SpringBoard" detail:@"改完唤起方式后建议注销一次" action:@selector(respringDevice)]];

        _specifiers = specs;
    }
    return _specifiers;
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

- (void)resetSettings {
    for (NSString *path in @[SFPrimaryPath(), SF_SETTINGS_RELATIVE]) {
        [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
    }
    notify_post(SF_SETTINGS_NOTIFY);
    _specifiers = nil;
    [self reloadSpecifiers];
}

- (void)respringDevice {
    SFRespring();
}

@end
