//
//  SFExternalLayerWindow.h
//  键盘、相机预览这类「外部图层」不属于 App 的场景容器，得单独放一个全屏穿透窗口里，
//  而且要压在悬浮窗上面，否则小窗里的输入框点了没键盘。
//

#import <UIKit/UIKit.h>

@interface SFExternalLayerWindow : UIWindow

+ (instancetype)sharedInstance;

- (void)addHostView:(UIView *)hostView owner:(NSString *)owner;
- (void)removeAllForOwner:(NSString *)owner;
- (void)removeAllHostViews;

@end
