//  MuziSplit 设置面板 —— 4.0.0 重写版
//
//  设计约束（为什么这么写）：
//  1. 整个 bundle 只有 SFRootListController 一个类，不引入任何自定义 cell /
//     自定义 view / 主题类。对象元数据越少，越不容易在真机加载期出问题。
//  2. 全部使用 Preferences 框架自带的 specifier 类型（分组、开关、滑条、
//     分段、按钮、说明行），布局即 iOS 原生 inset-grouped「模块化卡片」。
//  3. 不使用 @[] / @{} / @() 字面量，避免多出 __objc_arrayobj / __objc_intobj
//     等段落；数值统一用 NSNumber 构造。
//  4. 只保留必要的 C 函数（读写设置、注销 SpringBoard），不做任何 +load、
//     constructor、静态初始化，加载期不执行任何业务代码。

#import "SFRootListController.h"
#import "SFSettingsFile.h"
#import <notify.h>
#import <signal.h>
#import <sys/sysctl.h>
#import <UIKit/UIKit.h>

// PSSpecifier 的 values / titleDictionary 是私有 ivar，plist 解析会自动填，
// 代码建分段控件时必须显式调用这个运行时方法，否则分段控件不渲染。
@interface PSSpecifier (SFSegment)
- (void)setValues:(NSArray *)values titles:(NSArray *)titles;
@end

static NSString *const kSFVersion = @"4.0.0";

static NSString *SFPrimaryPath(void) {
#ifdef ROOTHIDE_BUILD
    return jbroot(SF_SETTINGS_RELATIVE);
#else
    return SF_SETTINGS_RELATIVE;
#endif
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
    // 两份路径都写：插件端会自己挑能看到的那份
    NSArray *paths = [NSArray arrayWithObjects:SFPrimaryPath(), SF_SETTINGS_RELATIVE, nil];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *path in paths) {
        NSString *dir = [path stringByDeletingLastPathComponent];
        [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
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

#pragma mark - 读写设置

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    id value = [SFLoad() objectForKey:key];
    return value ?: [specifier propertyForKey:@"default"];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (key.length == 0) return;
    NSMutableDictionary *settings = SFLoad();
    if (value) {
        [settings setObject:value forKey:key];
    } else {
        [settings removeObjectForKey:key];
    }
    SFSave(settings);
}

#pragma mark - 行构造器（全部是系统自带 cell）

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
    [spec setProperty:[NSNumber numberWithBool:fallback] forKey:@"default"];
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
    [spec setProperty:[NSNumber numberWithDouble:fallback] forKey:@"default"];
    [spec setProperty:[NSNumber numberWithDouble:min] forKey:@"min"];
    [spec setProperty:[NSNumber numberWithDouble:max] forKey:@"max"];
    [spec setProperty:[NSNumber numberWithDouble:interval] forKey:@"interval"];
    [spec setProperty:[NSNumber numberWithBool:YES] forKey:@"showValue"];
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

- (PSSpecifier *)buttonRow:(NSString *)title action:(SEL)action {
    PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:title
                                                       target:self
                                                          set:nil
                                                          get:nil
                                                       detail:nil
                                                         cell:PSButtonCell
                                                         edit:nil];
    [spec setButtonAction:action];
    return spec;
}

// 一行「说明」：长文字不铺在界面上，点开才看
- (PSSpecifier *)infoRow:(NSString *)title text:(NSString *)text {
    PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:title
                                                       target:self
                                                          set:nil
                                                          get:nil
                                                       detail:nil
                                                         cell:PSButtonCell
                                                         edit:nil];
    [spec setButtonAction:@selector(showInfo:)];
    [spec setProperty:text forKey:@"SFInfoText"];
    return spec;
}

- (void)showInfo:(PSSpecifier *)specifier {
    NSString *text = [specifier propertyForKey:@"SFInfoText"];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:[specifier name]
                                                                  message:text
                                                           preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"知道了"
                                             style:UIAlertActionStyleDefault
                                           handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - 界面

- (NSArray *)specifiers {
    if (!_specifiers) {
        NSMutableArray *specs = [NSMutableArray array];

        // ===== 1. 总览 =====
        [specs addObject:[self group:[NSString stringWithFormat:@"MuziSplit  %@", kSFVersion]
                              footer:@"把任意 App 装进悬浮小窗实时运行，可多开、可缩成图标。\n所有改动即时生效，无需重启。"]];
        [specs addObject:[self infoRow:@"玩法与手势"
                                  text:@"唤出\n"
                                       @"· 点屏幕右缘把手 → App 面板（长按把手直达设置）\n"
                                       @"· 桌面多指双击 → App 面板\n"
                                       @"· 桌面长按任意 App 图标 → 「悬浮启动」\n\n"
                                       @"小窗上\n"
                                       @"· 顶部细条轻点 → 切回原生全屏；拖动 → 移动\n"
                                       @"· 右上角 × → 缩成图标\n"
                                       @"· 卡片任意位置按下 → 立刻置顶\n"
                                       @"· 底部上划超过一半 → 关闭（跟手，不用松手）\n"
                                       @"· 右下角斜箭头拖动 → 等比例缩放\n"
                                       @"· 双指长按 → 直接关闭\n\n"
                                       @"缩小后的图标\n"
                                       @"· 上下拖动 → 挪位置；轻点 → 还原；长按 → 关闭\n"
                                       @"· 闲置到设定时间 → 自动收起，在面板顶部一条可还原"]];

        // ===== 2. 唤出 =====
        [specs addObject:[self group:@"唤出方式"
                              footer:@"把手和手势至少留一个：把手全关时会退成几乎看不见的小点，仍可点开。"]];
        [specs addObject:[self switchRow:@"右缘把手" key:@"SFEnableEdgeHandle" fallback:YES]];
        [specs addObject:[self sliderRow:@"把手透明度" key:@"SFEdgeHandleAlpha"
                                fallback:0.35 min:0.05 max:1.0 interval:0.05]];
        [specs addObject:[self segmentRow:@"把手颜色" key:@"SFEdgeHandleColor"
                                   values:[NSArray arrayWithObjects:@"#FFFFFF", @"#C8C8C8", @"#3C9DFF", @"#38D39F", @"#FFCC33", nil]
                                   titles:[NSArray arrayWithObjects:@"白", @"灰", @"蓝", @"绿", @"黄", nil]
                                 fallback:@"#FFFFFF"]];
        [specs addObject:[self switchRow:@"桌面多指双击唤起" key:@"SFEnableSummonGesture" fallback:YES]];
        [specs addObject:[self segmentRow:@"手指数" key:@"SFSummonTouchCount"
                                   values:[NSArray arrayWithObjects:
                                           [NSNumber numberWithInt:2],
                                           [NSNumber numberWithInt:3],
                                           [NSNumber numberWithInt:4], nil]
                                   titles:[NSArray arrayWithObjects:@"两指", @"三指", @"四指", nil]
                                 fallback:[NSNumber numberWithInt:3]]];
        [specs addObject:[self switchRow:@"图标长按「悬浮启动」" key:@"SFEnableIconMenu" fallback:YES]];
        [specs addObject:[self switchRow:@"URL Schemes 唤起也走浮窗" key:@"SFURLSchemeFloating" fallback:YES]];
        [specs addObject:[self switchRow:@"搜索框点不动时自动回桌面调键盘" key:@"SFPickerAutoHomeForKeyboard" fallback:YES]];
        [specs addObject:[self infoRow:@"关于这几项"
                                  text:@"「URL Schemes 唤起也走浮窗」：别的 App 里点链接跳到微信 / 淘宝这类，不再全屏打开，而是直接开成小窗。\n\n"
                                       @"「搜索框点不动时自动回桌面调键盘」：面板里点搜索框如果等不到系统键盘（前台 App 占着键盘），会把那个 App 挂起一下、把键盘让出来；面板是全屏的，看不出跳转。\n\n"
                                       @"把手可以上下拖动换位置；往屏幕里面一划直接打开 App 面板。透明度越低越不碍眼；颜色改的是把手本体、描边和箭头。"]];

        // ===== 3. 小窗 =====
        [specs addObject:[self group:@"小窗"
                              footer:@"只影响之后新开的小窗；已有小窗拖右下角即可等比例缩放。"]];
        [specs addObject:[self sliderRow:@"宽度占屏比" key:@"SFWindowWidthRatio"
                                fallback:0.62 min:0.3 max:0.95 interval:0.01]];
        [specs addObject:[self switchRow:@"键盘 / 相机独立图层" key:@"SFEnableExternalLayerWindow" fallback:YES]];
        [specs addObject:[self switchRow:@"小窗压过一切（会挡住授权弹窗）" key:@"SFHighWindowLevel" fallback:NO]];
        [specs addObject:[self switchRow:@"关闭小窗时结束 App" key:@"SFKillAppOnClose" fallback:NO]];
        [specs addObject:[self segmentRow:@"最多同时小窗" key:@"SFMaxWindows"
                                   values:[NSArray arrayWithObjects:
                                           [NSNumber numberWithInt:3],
                                           [NSNumber numberWithInt:4],
                                           [NSNumber numberWithInt:5], nil]
                                   titles:[NSArray arrayWithObjects:@"3 个", @"4 个", @"5 个", nil]
                                 fallback:[NSNumber numberWithInt:5]]];
        [specs addObject:[self segmentRow:@"缩小时的图标位置" key:@"SFMinimizeTopRight"
                                   values:[NSArray arrayWithObjects:
                                           [NSNumber numberWithInt:1],
                                           [NSNumber numberWithInt:0], nil]
                                   titles:[NSArray arrayWithObjects:@"右上角", @"左上角", nil]
                                 fallback:[NSNumber numberWithInt:1]]];
        [specs addObject:[self infoRow:@"关于小窗与相机"
                                  text:@"小窗比例和屏幕完全一致，App 画面铺满、没有黑边，所以只调宽度。\n\n"
                                       @"键盘 / 相机独立图层：键盘必须放到独立窗口才不会在卡片里被裁掉，默认开。相机预览走卡片本身，跟着小窗一起缩放。\n\n"
                                       @"相机能否使用由相机守护进程判定，插件只对「当前最上层小窗里的 App」把「后台可用相机」报成允许。\n\n"
                                       @"「小窗压过一切」默认关。关着的时候，相机 / 麦克风 / 相册的授权弹窗才能压在小窗上面被点掉；开着会遮住这类弹窗。\n\n"
                                       @"超过数量上限时自动收起最早打开的那个；面板里长按任意 App 可以「收藏」，收藏的 App 置顶单独一组。"]];

        // ===== 4. 缩小图标 =====
        [specs addObject:[self group:@"缩小图标"
                              footer:@"收纳后图标从屏幕上消失，不再挡着别的 App；点右缘把手打开面板，被收起的 App 排在最上面一条。"]];
        [specs addObject:[self sliderRow:@"图标大小" key:@"SFMinimizedIconSize"
                                fallback:52 min:36 max:84 interval:1]];
        [specs addObject:[self segmentRow:@"无操作自动收纳" key:@"SFMinimizedIconAutoHideDelay"
                                   values:[NSArray arrayWithObjects:
                                           [NSNumber numberWithInt:0],
                                           [NSNumber numberWithInt:1],
                                           [NSNumber numberWithInt:5],
                                           [NSNumber numberWithInt:10],
                                           [NSNumber numberWithInt:30],
                                           [NSNumber numberWithInt:60],
                                           [NSNumber numberWithInt:-1], nil]
                                   titles:[NSArray arrayWithObjects:@"关", @"1 秒", @"5 秒", @"10 秒", @"30 秒", @"60 秒", @"自定义", nil]
                                 fallback:[NSNumber numberWithInt:10]]];
        [specs addObject:[self sliderRow:@"自定义收纳秒数" key:@"SFMinimizedIconAutoHideCustom"
                                fallback:15 min:1 max:300 interval:1]];
        [specs addObject:[self infoRow:@"关于缩小图标"
                                  text:@"图标大小改完立即生效，已经缩小的图标也会跟着变。\n\n"
                                       @"「自定义」：先把上面拨到「自定义」，再用下面那行调秒数（1–300）。\n\n"
                                       @"图标可以上下拖动，位置会被记住。"]];

        // ===== 5. 维护 =====
        [specs addObject:[self group:@"维护"
                              footer:@"设置写在同一份 plist，插件实时读取。换唤出方式后如果没反应，注销一次 SpringBoard。"]];
        [specs addObject:[self infoRow:@"关于 MuziSplit"
                                  text:[NSString stringWithFormat:@"版本 %@\n\n设置文件：%@\n日志：/var/mobile/Library/Caches/SplitFloat.log\n\n面板为原生模块化布局（系统分组卡片），只保留稳定实现，不含任何授权或第三方代码。",
                                       kSFVersion, SFPrimaryPath()]]];
        [specs addObject:[self buttonRow:@"恢复默认值" action:@selector(resetSettings:)]];
        [specs addObject:[self buttonRow:@"注销 SpringBoard" action:@selector(respringDevice:)]];

        _specifiers = specs;
    }
    return _specifiers;
}

#pragma mark - 动作

- (void)resetSettings:(id)sender {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *paths = [NSArray arrayWithObjects:SFPrimaryPath(), SF_SETTINGS_RELATIVE, nil];
    for (NSString *path in paths) {
        [fm removeItemAtPath:path error:NULL];
    }
    notify_post(SF_SETTINGS_NOTIFY);
    _specifiers = nil;
    [self reloadSpecifiers];
}

- (void)respringDevice:(id)sender {
    SFRespring();
}

@end
