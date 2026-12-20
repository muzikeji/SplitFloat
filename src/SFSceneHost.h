//
//  SFSceneHost.h
//  把一个第三方 App 的界面以「独立 FBScene」的形式托管到我们自己创建的容器视图里。
//
//  为什么不是简单的 addSubview：App 的 UI 在它自己的进程里渲染，SpringBoard 只能通过
//  FrontBoard 的场景（FBScene）+ 场景呈现器（UIScenePresenter）拿到一个远程视图。
//  每建一个新场景，App 端 UIKit 就会新开一个 UIWindowScene，这也是「同一个 App 开多个
//  小窗」能成立的原因。
//

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

typedef void (^SFSceneStartCompletion)(BOOL ok, NSString *message);

@interface SFSceneHost : NSObject

@property (nonatomic, copy, readonly) NSString *bundleIdentifier;
@property (nonatomic, strong, readonly) UIView *presentationView;

- (instancetype)initWithBundleIdentifier:(NSString *)bundleIdentifier;

// 异步：先尝试以挂起态拉起 App，再建场景并呈现
- (void)startWithFrame:(CGRect)frame completion:(SFSceneStartCompletion)completion;

- (void)updateFrame:(CGRect)frame;
- (void)stop;

@end
