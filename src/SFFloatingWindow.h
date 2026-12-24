//
//  SFFloatingWindow.h
//  小窗本体：一张圆角卡片，里面直接放目标 App 的实时画面。
//  没有标题栏按钮：顶部细条拖动移动 / 轻点放大到原生全屏 / 右上角轻点缩成图标 /
//  底部上划关闭（双指长按同样能关）；右下角拖动等比例缩放，点卡片任意位置置顶。
//

#import <UIKit/UIKit.h>
#import "SFAppInfo.h"

@interface SFFloatingWindow : UIWindow

@property (nonatomic, strong, readonly) SFAppInfo *appInfo;
@property (nonatomic, copy) void (^onClose)(SFFloatingWindow *window);
/// 「放大」交给 App 原生全屏显示，由 manager 负责关窗 + 切 App
@property (nonatomic, copy) void (^onOpenNative)(SFFloatingWindow *window);
/// 缩成角落小图标
@property (nonatomic, copy) void (^onMinimize)(SFFloatingWindow *window);
/// 用户点了这张卡（想把它提到最上层），由 manager 统一重排 z 序
@property (nonatomic, copy) void (^onRequestRaise)(SFFloatingWindow *window);
@property (nonatomic) CGFloat levelOffset;   // 由 manager 分配，保证新开的小窗压住旧的
@property (nonatomic, readonly) BOOL minimized;  // 已缩成角落图标（此时不该吃触摸）
@property (nonatomic, readonly) CGSize cardLogicalSize;  // 卡片内容尺寸（未受方向旋转影响）
/// 屏幕坐标 → 卡片逻辑坐标（横屏时卡片被转过 90°，方向判定要在这个坐标系里做）
- (CGPoint)logicalPointForScreenPoint:(CGPoint)point;

- (instancetype)initWithAppInfo:(SFAppInfo *)appInfo;

- (void)present;        // 建场景并淡入
- (void)reload;         // 场景挂了时重来一次
- (void)bringToFront;
- (void)dismiss;

/// 底部上划：由 SFWindowManager 的全局触摸路由驱动（卡片里的 App 画面会吞掉自己的手指，
/// 挂在卡片上的手势收不到，所以统一从 UIApplication sendEvent: 走）
- (void)swipeUpdateWithOffset:(CGFloat)offset;   // 跟手位移（负值=往上）
- (void)swipeRestoreAnimated;                     // 弹回原位
- (void)swipeFinishWithOffset:(CGFloat)offset velocity:(CGFloat)velocity;
- (void)swipeCloseFromCurrentOffset;              // 直接从当前位置飞出去并关闭

/// 屏幕方向变化（进/出横屏）后按新方向重排卡片与 App 画面
- (void)relayoutForScreenRotation;

- (void)hideForMinimize;
- (void)showFromMinimize;

@end
