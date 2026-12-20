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

%end

%ctor {
    @autoreleasepool {
        SFWriteHeartbeat();
        %init(SFMainGroup);
        if ([SFPreferences boolForKey:@"SFEnableKeepAlive" fallback:NO]) {
            %init(SFKeepAliveGroup);
            SFFileLog(@"已安装场景保活 hook");
        } else {
            SFFileLog(@"未安装场景保活 hook（开关关闭）");
        }
        SFLog(@"SplitFloat 2.3.0 注入 SpringBoard");
    }
}
