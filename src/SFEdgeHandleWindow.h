//
//  SFEdgeHandleWindow.h
//  屏幕右缘那颗很细的小把手：在任意 App 里点一下就能唤出 App 选择器。
//  它自己也是一个独立的高层级窗口，所以不会被前台 App 盖住。
//

#import <UIKit/UIKit.h>

@interface SFEdgeHandleWindow : UIWindow
- (void)ensureAttachedToScene;
- (BOOL)isVisibleOnScreen;

+ (instancetype)sharedHandle;
- (void)install;
- (void)uninstall;
- (void)applyPreferences;

@end
