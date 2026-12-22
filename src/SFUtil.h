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
CGFloat SFTopInset(void);

#ifdef __cplusplus
}
#endif
