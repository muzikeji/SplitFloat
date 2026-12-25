//
//  SFUtil.h
//  几个到处都要用的小工具。
//

#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

// 当前前台的 UIWindowScene（拿不到就返回任意一个）
UIWindowScene *SFActiveWindowScene(void);
// 键盘专用：必须是「前台且 key」的那个场景，否则输入框成了 first responder 键盘也不来
UIWindowScene *SFKeyboardWindowScene(void);
// SpringBoard 的窗口不在 connectedScenes 上，只能走老接口（用运行时调用避开 deprecated 报错）
NSUInteger SFSpringBoardWindowCount(void);

// 一个「不会随小窗移动」的参考视图，拖拽手势用它算位移，否则窗口一动坐标系也跟着动
UIView *SFFixedReferenceView(void);

// 所有 UIWindowScene 里的窗口（UIApplication.windows 在 iOS 15 起被弃用）
NSArray<UIWindow *> *SFAllWindows(void);

CGRect  SFScreenBounds(void);
// 当前物理方向是不是横屏（按设备方向判断，横屏游戏下为 YES）
BOOL    SFDeviceIsLandscape(void);
/// 横屏时把内容转多少度才能让用户「正着看」。0 = 不用转
CGFloat SFContentRotationAngle(void);
/// 前台 App 的界面方向（MUPill 同源取法）
UIInterfaceOrientation SFAppInterfaceOrientation(void);
/// 关闭窗口的系统自动旋转：窗口坐标空间固定，不跟重力转
void    SFDisableWindowAutorotate(UIWindow *window);
/// 记录最后一次有效的设备方向（Unknown 时用它兜底）
void    SFNoteDeviceOrientation(UIDeviceOrientation orientation);
/// 方向判定现场（写日志用）
NSString *SFWindowOrientationDebugInfo(void);
// 逻辑屏幕尺寸：竖屏就是屏幕尺寸，横屏时把宽高换过来。
// 小窗的卡片比例、内容尺寸都以它为准，横屏时才能得到一块正常的横向卡片。
CGSize  SFVirtualScreenSize(void);
CGFloat SFTopInset(void);

#ifdef __cplusplus
}
#endif
