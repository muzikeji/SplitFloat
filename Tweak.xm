#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <objc/message.h>

#import "SFWindowManager.h"
#import "SFSceneRegistry.h"
#import "SFConfig.h"
#import "SFDiagnostics.h"
#import "SFPreferences.h"

// Logos 需要知道父类，否则 self 是个前向类，拿不到 .view
@interface SBHomeScreenViewController : UIViewController
@end

// 只在运行时存在的私有类，声明方法签名给 Logos 用
@interface FBScene : NSObject
- (void)updateSettings:(id)settings withTransitionContext:(id)context completion:(id)completion;
@end

@interface SBApplication : NSObject
@property (nonatomic, copy, readonly) NSString *bundleIdentifier;
@end

@interface FBSceneLayerManager : NSObject
@end

@interface UIMutableApplicationSceneSettings : NSObject
- (void)setDeactivationReasons:(unsigned long long)reasons;
@end

// ============================================================
// 主 hook 组：启动、桌面手势、全局多指唤出
// ============================================================
%group SFMainGroup

%hook SpringBoard

- (void)applicationDidFinishLaunching:(id)application {
    %orig;
    SFFileLog(@"SpringBoard didFinishLaunching，开始初始化");
    [[SFWindowManager sharedInstance] start];
    SFFileLog(@"初始化完成");
}

%end

// 每回桌面都补一次唤出手势与把手（桌面视图可能会被重建）
%hook SBHomeScreenViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    [[SFWindowManager sharedInstance] attachSummonGestureToView:self.view];
    [[SFWindowManager sharedInstance] ensureHandleVisible];
}

%end

// ============================================================
// 图标长按菜单里加「悬浮启动」。
// 不自己造菜单，而是包住系统返回的 UIContextMenuConfiguration，
// 在它的 actionProvider 里把系统菜单取出来、追加一项再返回，
// 这样原生「移除 App / 编辑主屏幕 / 分享」等全部保留。
// ============================================================

@interface SBIconView : UIView
@end

@interface SBIconView (SplitFloatMenu)
- (id)contextMenuInteraction:(id)interaction configurationForMenuAtLocation:(CGPoint)location;
@end

static NSString *SFBundleIdentifierForIconView(SBIconView *iconView) {
    @try {
        id icon = [iconView valueForKey:@"icon"];
        if (!icon) return nil;

        for (NSString *selectorName in @[@"applicationBundleID", @"applicationBundleIdentifier"]) {
            SEL selector = NSSelectorFromString(selectorName);
            if ([icon respondsToSelector:selector]) {
                id value = ((id (*)(id, SEL))objc_msgSend)(icon, selector);
                if ([value isKindOfClass:[NSString class]] && [value length]) return value;
            }
        }

        id application = [icon valueForKey:@"application"];
        if (application) {
            SEL selector = NSSelectorFromString(@"bundleIdentifier");
            if ([application respondsToSelector:selector]) {
                id value = ((id (*)(id, SEL))objc_msgSend)(application, selector);
                if ([value isKindOfClass:[NSString class]] && [value length]) return value;
            }
        }
    } @catch (NSException *e) {
        SFFileLog(@"取图标 bundle id 异常: %@", e.reason);
    }
    return nil;
}

%hook SBIconView

- (id)contextMenuInteraction:(id)interaction configurationForMenuAtLocation:(CGPoint)location {
    id configuration = %orig;
    if (![SFPreferences boolForKey:@"SFEnableIconMenu" fallback:YES]) return configuration;
    if (!configuration) return configuration;

    NSString *bundleIdentifier = SFBundleIdentifierForIconView(self);
    if (bundleIdentifier.length == 0) return configuration;

    // 菜单一弹出来就预热：等用户看清菜单、点「悬浮启动」的时候 App 已经在后台起来了，
    // 小窗几乎是立刻出画面（这是打开速度最关键的一步）。
    [SFSceneRegistry prewarmBundleIdentifier:bundleIdentifier];

    id previewProvider = nil;
    id actionProvider = nil;
    @try {
        previewProvider = [configuration valueForKey:@"previewProvider"];
        actionProvider = [configuration valueForKey:@"actionProvider"];
    } @catch (NSException *e) {
    }

    UIContextMenuConfiguration *wrapped =
        [UIContextMenuConfiguration configurationWithIdentifier:[configuration valueForKey:@"identifier"]
                                               previewProvider:previewProvider
                                                actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggestedActions) {
        UIMenu *menu = nil;
        if (actionProvider) {
            @try {
                UIMenu *(^provider)(NSArray<UIMenuElement *> *) = actionProvider;
                menu = provider(suggestedActions);
            } @catch (NSException *e) {
                SFFileLog(@"调用系统菜单构造器异常: %@", e.reason);
            }
        }

        UIAction *floatAction =
            [UIAction actionWithTitle:@"悬浮启动"
                                image:[UIImage systemImageNamed:@"rectangle.on.rectangle"]
                           identifier:nil
                              handler:^(UIAction *action) {
            SFFileLog(@"图标菜单点击：悬浮启动 %@", bundleIdentifier);
            [[SFWindowManager sharedInstance] openFloatingForBundleIdentifier:bundleIdentifier];
        }];
        floatAction.attributes = 0;

        if ([menu isKindOfClass:[UIMenu class]]) {
            return [menu menuByReplacingChildren:[menu.children arrayByAddingObject:floatAction]];
        }
        return [UIMenu menuWithTitle:@"" children:@[floatAction]];
    }];

    return wrapped ?: configuration;
}

%end

// 全局多指双击唤出：不依赖桌面视图，手势/把手失效时仍能进
%hook UIApplication

- (void)sendEvent:(UIEvent *)event {
    @try {
        if (event.type == UIEventTypeTouches) {
            // 先给浮窗用：按下即置顶 + 底部上划关闭（浮窗里的 App 画面会吞掉自己的手指，
            // 只有这一层能同时看到「所有」触摸）
            [[SFWindowManager sharedInstance] handleFloatingTouchEvent:event];
            [[SFWindowManager sharedInstance] handleGlobalEvent:event];
        }
    } @catch (NSException *e) {
        // 绝不影响事件分发
    }
    %orig;
}

%end

%end

// ============================================================
// 场景保活：让被托管的 App 场景一直前台态，不被系统去激活。
// 少了这两个 hook，App 一退后台图层就被拆，小窗只能看到黑屏。
// 风险较高（会拦系统对场景的设置），所以默认不安装，
// 只有用户在设置里打开「后台渲染（场景保活）」时才 %init。
// ============================================================
%group SFKeepAliveGroup

%hook FBScene

- (void)updateSettings:(id)settings withTransitionContext:(id)context completion:(id)completion {
    @try {
        if (settings && [SFSceneRegistry shouldKeepSceneForeground:self]) {
            id mutableSettings = [settings mutableCopy];
            // 顺手把方向钉成竖屏：App 自己会因为转手机把方向改成横屏，
            // 那样小窗里就会「跟随重力旋转」，用户明确不要这个行为。
            SEL ioSelector = NSSelectorFromString(@"setInterfaceOrientation:");
            if ([mutableSettings respondsToSelector:ioSelector]) {
                ((void (*)(id, SEL, NSInteger))objc_msgSend)(mutableSettings, ioSelector,
                                                             (NSInteger)UIInterfaceOrientationPortrait);
            }
            if ([mutableSettings respondsToSelector:@selector(setForeground:)]) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(mutableSettings, @selector(setForeground:), YES);
                %orig(mutableSettings, context, completion);
                return;
            }
        }
    } @catch (NSException *e) {
        SFFileLog(@"强制前台态异常: %@", e.reason);
    }
    %orig;
}

- (void)updateSettings:(id)settings withTransitionContext:(id)context {
    @try {
        if (settings && [SFSceneRegistry shouldKeepSceneForeground:self]) {
            id mutableSettings = [settings mutableCopy];
            SEL ioSelector = NSSelectorFromString(@"setInterfaceOrientation:");
            if ([mutableSettings respondsToSelector:ioSelector]) {
                ((void (*)(id, SEL, NSInteger))objc_msgSend)(mutableSettings, ioSelector,
                                                             (NSInteger)UIInterfaceOrientationPortrait);
            }
            if ([mutableSettings respondsToSelector:@selector(setForeground:)]) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(mutableSettings, @selector(setForeground:), YES);
                %orig(mutableSettings, context);
                return;
            }
        }
    } @catch (NSException *e) {
        SFFileLog(@"强制前台/竖屏异常: %@", e.reason);
    }
    %orig;
}

%end

%hook UIMutableApplicationSceneSettings

- (void)setDeactivationReasons:(unsigned long long)reasons {
    @try {
        if (reasons != 0 && [SFSceneRegistry shouldBlockDeactivationForSettings:self]) {
            %orig(0ULL);
            return;
        }
    } @catch (NSException *e) {
        SFFileLog(@"去激活拦截异常: %@", e.reason);
    }
    %orig;
}

%end

// 允许被托管的 App 具备多窗口能力：系统才会把它的场景交给 SpringBoard 宿主渲染
%hook SBApplication

- (BOOL)isMedusaCapable {
    if ([SFSceneRegistry shouldKeepSceneForegroundForBundleIdentifier:self.bundleIdentifier]) return YES;
    return %orig;
}

%end

// 图层被系统重建时立刻同步到小窗，避免「图层 0 个」后一直空着
%hook FBSceneLayerManager

- (void)_setLayers:(id)layers {
    %orig;
    if ([SFSceneRegistry managedBundleIdentifiers].count > 0) {
        [[NSNotificationCenter defaultCenter] postNotificationName:@"SFSceneLayersChanged" object:nil];
    }
}

%end

%end


// ============================================================
// URL Schemes 唤起 → 一律走浮窗启动
// 微信里点链接、Safari 跳 App、快捷指令打开 xxx:// 都会经过 SpringBoard 的
// FBSystemService。这里识别「这次打开是不是带 URL」，是的话不开原生全屏，
// 直接开成小窗；App 已经在跑就复用它的 scene。
// ============================================================
static NSString *SFFindURLInObject(id object, NSInteger depth) {
    if (!object || depth > 4) return nil;
    if ([object isKindOfClass:[NSURL class]]) {
        NSString *string = [(NSURL *)object absoluteString];
        return string.length > 0 ? string : nil;
    }
    if ([object isKindOfClass:[NSString class]]) {
        NSString *string = (NSString *)object;
        NSRange range = [string rangeOfString:@"://"];
        // 只认「协议://…」这种形状，顺便排除掉一堆无关的长字符串
        if (range.location != NSNotFound && range.location > 0 && range.location < 24) return string;
        return nil;
    }
    if ([object isKindOfClass:[NSDictionary class]]) {
        for (id value in [(NSDictionary *)object allValues]) {
            NSString *found = SFFindURLInObject(value, depth + 1);
            if (found) return found;
        }
        return nil;
    }
    if ([object isKindOfClass:[NSArray class]]) {
        for (id value in (NSArray *)object) {
            NSString *found = SFFindURLInObject(value, depth + 1);
            if (found) return found;
        }
    }
    return nil;
}

static NSString *SFBundleIdentifierOfApplication(id application) {
    if (!application) return nil;
    @try {
        if ([application respondsToSelector:@selector(bundleIdentifier)]) {
            id value = [application valueForKey:@"bundleIdentifier"];
            if ([value isKindOfClass:[NSString class]]) return value;
        }
        id proxy = nil;
        @try { proxy = [application valueForKey:@"appProxy"]; } @catch (NSException *e) { proxy = nil; }
        id value = [proxy valueForKey:@"bundleIdentifier"];
        if ([value isKindOfClass:[NSString class]]) return value;
    } @catch (NSException *e) {
    }
    return nil;
}

// 把一段 URL 解析成「该由哪个 App 打开」，能解析就改成浮窗启动并返回 YES
static NSString *SFBundleIdentifierForURLString(NSString *string) {
    if (string.length == 0) return nil;
    NSString *bundleIdentifier = nil;
    @try {
        Class workspaceClass = NSClassFromString(@"LSApplicationWorkspace");
        id workspace = nil;
        SEL defaultSel = NSSelectorFromString(@"defaultWorkspace");
        if ([workspaceClass respondsToSelector:defaultSel]) {
            workspace = ((id (*)(id, SEL))objc_msgSend)((id)workspaceClass, defaultSel);
        }
        SEL lookup = NSSelectorFromString(@"applicationForOpeningURL:");
        if (workspace && [workspace respondsToSelector:lookup]) {
            id proxy = ((id (*)(id, SEL, id))objc_msgSend)(workspace, lookup, [NSURL URLWithString:string]);
            bundleIdentifier = SFBundleIdentifierOfApplication(proxy);
        }
    } @catch (NSException *e) {
        bundleIdentifier = nil;
    }
    return bundleIdentifier;
}

static BOOL SFFloatForURLString(NSString *string, NSString *bundleIdentifier) {
    if (string.length == 0) return NO;
    if (bundleIdentifier.length == 0) {
        SFFileLog(@"URL 唤起 %@：没解析出 App，交给系统", string);
        return NO;
    }
    if ([bundleIdentifier isEqualToString:@"com.apple.springboard"]) return NO;
    if (![SFPreferences boolForKey:@"SFURLSchemeFloating" fallback:YES]) {
        SFFileLog(@"URL 唤起 %@：开关是关的，走系统", string);
        return NO;
    }

    SFFileLog(@"URL 唤起 %@（%@），改为浮窗启动", bundleIdentifier, string);
    __block NSString *target = bundleIdentifier;
    dispatch_async(dispatch_get_main_queue(), ^{
        [[SFWindowManager sharedInstance] openFloatingForBundleIdentifier:target];
    });
    return YES;
}

%group SFURLGroup

%hook FBSystemService

- (void)openApplication:(id)application withOptions:(id)options completion:(id)completion {
    if ([SFPreferences boolForKey:@"SFURLSchemeFloating" fallback:YES]) {
        NSString *url = SFFindURLInObject(options, 0);
        NSString *bundleIdentifier = SFBundleIdentifierOfApplication(application);
        if (SFFloatForURLString(url, bundleIdentifier)) {
            if (completion) {
                void (^done)(id, id) = completion;
                done(nil, nil);
            }
            return;
        }
    }
    %orig;
}

- (void)openURL:(id)url withOptions:(id)options completion:(id)completion {
    NSString *string = SFFindURLInObject(url, 0);
    if (SFFloatForURLString(string, SFBundleIdentifierForURLString(string))) {
        if (completion) {
            void (^done)(id, id) = completion;
            done(nil, nil);
        }
        return;
    }
    %orig;
}

%end

// iOS 16/17 里不少 URL 唤起并不经过 FBSystemService，而是直接落到 LSApplicationWorkspace，
// 这三个入口都得拦，否则「URL Schemes 唤起也走浮窗」看起来就是不生效。
%hook LSApplicationWorkspace

- (BOOL)openURL:(id)url withOptions:(id)options {
    NSString *string = SFFindURLInObject(url, 0);
    if (SFFloatForURLString(string, SFBundleIdentifierForURLString(string))) return YES;
    return %orig;
}

- (BOOL)openSensitiveURL:(id)url withOptions:(id)options {
    NSString *string = SFFindURLInObject(url, 0);
    if (SFFloatForURLString(string, SFBundleIdentifierForURLString(string))) return YES;
    return %orig;
}

- (BOOL)openURL:(id)url {
    NSString *string = SFFindURLInObject(url, 0);
    if (SFFloatForURLString(string, SFBundleIdentifierForURLString(string))) return YES;
    return %orig;
}

- (BOOL)openURL:(id)url withOptions:(id)options error:(id *)error {
    NSString *string = SFFindURLInObject(url, 0);
    if (SFFloatForURLString(string, SFBundleIdentifierForURLString(string))) return YES;
    return %orig;
}

%end

%end

%ctor {
    @autoreleasepool {
        SFWriteHeartbeat();
        %init(SFMainGroup);
        // 保活 hook 必须装上：它只对被登记进 SFSceneRegistry 的 App 生效，
        // 平时完全不干预系统；不装的话小窗里的 App 一退后台图层就被拆，永远是黑屏。
        %init(SFKeepAliveGroup);
        %init(SFURLGroup);
        [SFSceneRegistry markHooksInstalled];
        SFInstallSelfCheckResponder();
        SFFileLog(@"已安装场景保活 hook（仅对已登记 App 生效）");
        SFLog(@"SplitFloat 3.0.0 注入 SpringBoard");

        // 兜底：即使 applicationDidFinishLaunching 的 hook 没命中，也自己起一次
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            SFFileLog(@"ctor 兜底启动");
            [[SFWindowManager sharedInstance] start];
        });
    }
}
