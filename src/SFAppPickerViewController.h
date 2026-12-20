//
//  SFAppPickerViewController.h
//  唤出后弹出的 App 选择器：搜索 + 列表，点一个即开小窗。
//

#import <UIKit/UIKit.h>
#import "SFAppInfo.h"

@interface SFAppPickerViewController : UIViewController

@property (nonatomic, copy) void (^onSelect)(SFAppInfo *info);
@property (nonatomic, copy) void (^onDismiss)(void);
@property (nonatomic, copy) void (^onOpenSettings)(void);
@property (nonatomic, copy) void (^onOpenDiagnostics)(void);

@end
