//
//  SFFloatingWindow.h
//  小窗本体：一个高 windowLevel 的 UIWindow，内部叠「标题栏 + 场景容器 + 缩放手柄」。
//

#import <UIKit/UIKit.h>
#import "SFAppInfo.h"

@interface SFFloatingWindow : UIWindow

@property (nonatomic, strong, readonly) SFAppInfo *appInfo;
@property (nonatomic, copy) void (^onClose)(SFFloatingWindow *window);
// 「放大」交给 App 原生全屏显示，由 manager 负责关窗 + 切 App
@property (nonatomic, copy) void (^onOpenNative)(SFFloatingWindow *window);
@property (nonatomic) CGFloat levelOffset;   // 由 manager 分配，保证新开的小窗压住旧的

- (instancetype)initWithAppInfo:(SFAppInfo *)appInfo;

- (void)present;       // 建场景并淡入
- (void)reload;        // 场景挂了时重来一次
- (void)bringToFront;
- (void)dismiss;

@end
