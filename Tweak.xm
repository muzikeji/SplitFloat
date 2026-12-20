#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

#import "SFWindowManager.h"
#import "SFConfig.h"

// Logos 需要知道父类，否则 self 是个前向类，拿不到 .view
@interface SBHomeScreenViewController : UIViewController
@end

// SpringBoard 主进程起来后初始化插件（越狱环境下 SpringBoard 的 delegate 就是 SpringBoard 类）
%hook SpringBoard

- (void)applicationDidFinishLaunching:(id)application {
    %orig;
    [[SFWindowManager sharedInstance] start];
}

%end

// 每回桌面都补一次唤出手势（桌面视图可能会被重建）
%hook SBHomeScreenViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    [[SFWindowManager sharedInstance] attachSummonGestureToView:self.view];
}

%end

%ctor {
    @autoreleasepool {
        SFLog(@"SplitFloat 1.4.0 注入 SpringBoard");
    }
}
