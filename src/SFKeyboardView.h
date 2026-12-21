//
//  SFKeyboardView.h
//  选择器自带的迷你键盘。
//
//  为什么不用系统键盘：悬浮面板跑在 SpringBoard 的 window 上，App 在前台时
//  SpringBoard 的 scene 不是前台 scene，系统键盘（属于前台 scene）根本不会为它弹出，
//  所以搜索框点上去是「没键盘」。这里改成完全自绘的按键，点一下就一定有用。
//

#import <UIKit/UIKit.h>

@interface SFKeyboardView : UIView

@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) void (^onTextChanged)(NSString *text);
@property (nonatomic, copy) void (^onDone)(void);

+ (CGFloat)preferredHeight;   // 固定高度，交给面板排版

@end
