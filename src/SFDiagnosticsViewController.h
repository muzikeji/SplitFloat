//
//  SFDiagnosticsViewController.h
//  自检页：显示场景/图层探测结果和最近日志，手机上直接看、直接截图。
//

#import <UIKit/UIKit.h>

@interface SFDiagnosticsViewController : UIViewController

@property (nonatomic, copy) NSString *bundleIdentifier;
@property (nonatomic, copy) void (^onDismiss)(void);

@end
