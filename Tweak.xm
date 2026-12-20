#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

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

@interface UIMutableApplicationSceneSettings : NSObject
- (void)setDeactivationReasons:(unsigned long long)reasons;
@end

// SpringBoard 主进程起来后初始化插件（越狱环境下 SpringBoard 的 delegate 就是 SpringBoard 类）
%group SFMainGroup

%hook SpringBoard

- (void)applicationDidFinishLaunching:(id)application {
    %orig;
    SFFileLog(@"SpringBoard didFinishLaunching，开始初始化");
    [[SFWindowManager sharedInstance] start];
    SFFileLog(@"初始化完成");
}

%end

// 每回桌面都补一次唤出手势（桌面视图可能会被重建）
%hook SBHomeScreenViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    [[SFWindowManager sharedInstance] attachSummonGestureToView:self.view];
    // 桌面每次出现都确认一次把手：启动早期拿不到场景时这里能补上
    [[SFWindowManager sharedInstance] ensureHandleVisible];
}

%end

%end

// ============================================================
// 核心：让「被托管」的 App 场景一直保持前台态，不被系统去激活。
// 少了这两个 hook，App 一退到后台，系统就把它的渲染图层拆掉，
// 小窗拿到的场景里图层数是 0，只能看到黑屏。
// ============================================================

%group SFKeepAliveGroup

%hook FBScene

- (void)updateSettings:(id)settings withTransitionContext:(id)context completion:(id)completion {
    if (![SFPreferences boolForKey:@"SFEnableKeepAlive" fallback:NO]) {
        %orig;
        return;
    }
    if (settings && [SFSceneRegistry shouldKeepSceneForeground:self]) {
        @try {
            id mutableSettings = [settings mutableCopy];
            if ([mutableSettings respondsToSelector:@selector(setForeground:)]) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(mutableSettings, @selector(setForeground:), YES);
                %orig(mutableSettings, context, completion);
                return;
            }
        } @catch (NSException *e) {
            SFLog(@"强制前台态异常: %@", e.reason);
        }
    }
    %orig;
}

%end

%hook UIMutableApplicationSceneSettings

- (void)setDeactivationReasons:(unsigned long long)reasons {
    @try {
        if (![SFPreferences boolForKey:@"SFEnableKeepAlive" fallback:NO]) {
            %orig;
            return;
        }
        if (reasons != 0 && [SFSceneRegistry shouldBlockDeactivationForSettings:self]) {
            // 拦截去激活原因，场景就不会被拆掉
            %orig(0ULL);
            return;
        }
    } @catch (NSException *e) {
        SFFileLog(@"去激活拦截异常: %@", e.reason);
    }
    %orig;
}

%end


%end

// 全局多指双击唤出：不依赖桌面视图，手势/把手失效时仍能进
%hook UIApplication

- (void)sendEvent:(UIEvent *)event {
    @try {
        if (event.type == UIEventTypeTouches) {
            [[SFWindowManager sharedInstance] handleGlobalEvent:event];
        }
    } @catch (NSException *e) {
        // 绝不影响事件分发
    }
    %orig;
}

%end

%ctor {
    @autoreleasepool {
        SFWriteHeartbeat();
        %init(SFMainGroup);
        // 只有用户在设置里打开「后台渲染」时才安装 FBScene 的两个 hook；
        // 默认不安装，避免又出现「装上就整个 SpringBoard 起不来」的情况。
        if ([SFPreferences boolForKey:@"SFEnableKeepAlive" fallback:NO]) {
            %init(SFKeepAliveGroup);
            SFFileLog(@"已安装场景保活 hook");
        } else {
            SFFileLog(@"未安装场景保活 hook（开关关闭）");
        }
        SFLog(@"SplitFloat 2.2.0 注入 SpringBoard");
    }
}
