//
//  SFSettingsViewController.h
//  插件自带的设置面板。不依赖 PreferenceLoader / 设置 App 的路径，
//  在 SpringBoard 里直接弹出来，改完立刻生效。
//

#import <UIKit/UIKit.h>

@interface SFSettingsViewController : UIViewController

@property (nonatomic, copy) void (^onDismiss)(void);

@end
