//
//  SFMinimizedIconWindow.h
//  小窗缩成图标后的那个小圆角图标：点一下还原成小窗。
//

#import <UIKit/UIKit.h>
#import "SFAppInfo.h"

@interface SFMinimizedIconWindow : UIWindow

@property (nonatomic, strong, readonly) SFAppInfo *appInfo;
@property (nonatomic, copy) void (^onTap)(SFMinimizedIconWindow *icon);
// 长按图标：直接关掉这个小窗（比进小窗再划走更快）
@property (nonatomic, copy) void (^onLongPress)(SFMinimizedIconWindow *icon);
@property (nonatomic) NSUInteger slot;      // 第几个（决定纵向位置）
@property (nonatomic) BOOL alignRight;      // 右上角 / 左上角

- (instancetype)initWithAppInfo:(SFAppInfo *)appInfo;
- (void)layoutInSlot;
- (void)present;
- (void)remove;

@end
