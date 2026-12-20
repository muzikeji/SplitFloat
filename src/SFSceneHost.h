//
//  SFSceneHost.h
//  把某个 App 正在运行的场景（FBScene）的图层，挂成一个可放进小窗的普通视图。
//
//  关键点：不要新建 FBScene —— 新建出来的 scene 没有任何进程渲染，只能得到黑屏。
//  正确做法是拿 App 自己的 scene，用 _UISceneLayerHostContainerView 逐层生成宿主视图；
//  键盘、相机预览这类外部图层要单独放到一个高层级窗口里。
//

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

typedef void (^SFSceneStartCompletion)(BOOL ok, NSString *message);

@interface SFSceneHost : NSObject

@property (nonatomic, copy, readonly) NSString *bundleIdentifier;
@property (nonatomic, strong, readonly) UIView *contentView;   // 屏幕尺寸的内容容器，由小窗负责缩放
@property (nonatomic, strong, readonly) id scene;
@property (nonatomic, readonly) BOOL running;
// 图层数量变化（陆续渲染出来时通知上层更新提示）
@property (nonatomic, copy) void (^onLayersUpdated)(NSUInteger count);

- (instancetype)initWithBundleIdentifier:(NSString *)bundleIdentifier;

- (void)startWithCompletion:(SFSceneStartCompletion)completion;
- (void)rebuildLayersIfNeeded;
- (void)stop;

@end
