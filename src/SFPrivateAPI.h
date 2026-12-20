//
//  SFPrivateAPI.h
//  FrontBoard / SpringBoard / LaunchServices / RunningBoard 私有接口的最小声明。
//
//  说明：所有调用点都做了 respondsToSelector / @try 保护，某个符号在新系统上改名
//  只会让对应功能失效并打日志，不会带崩 SpringBoard。
//

#ifndef SFPrivateAPI_h
#define SFPrivateAPI_h

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <mach/mach.h>

#pragma mark - ivar 直读（私有版本里很多字段只有 ivar，没有 getter）

static inline id SFGetIvar(id obj, const char *name) {
    if (!obj || !name) return nil;
    Ivar ivar = class_getInstanceVariable([obj class], name);
    if (!ivar) return nil;
    void *base = (__bridge void *)obj;
    return (__bridge id)(*(void **)((char *)base + ivar_getOffset(ivar)));
}

static inline void SFSetIvarBool(id obj, const char *name, BOOL value) {
    if (!obj || !name) return;
    Ivar ivar = class_getInstanceVariable([obj class], name);
    if (!ivar) return;
    void *base = (__bridge void *)obj;
    *(BOOL *)((char *)base + ivar_getOffset(ivar)) = value;
}

#pragma mark - LaunchServices

@interface LSApplicationProxy : NSObject
+ (instancetype)applicationProxyForIdentifier:(NSString *)identifier;
@property (nonatomic, copy, readonly) NSString *localizedName;
@property (nonatomic, copy, readonly) NSString *bundleIdentifier;
@property (nonatomic, copy, readonly) NSString *applicationType;
@property (nonatomic, readonly) NSArray *appTags;
- (NSData *)iconDataForVariant:(id)variant;
@end

@interface LSApplicationWorkspace : NSObject
+ (instancetype)defaultWorkspace;
- (NSArray *)allInstalledApplications;
- (NSArray *)allApplications;
@end

#pragma mark - SpringBoard

@interface SBApplication : NSObject
@property (nonatomic, copy, readonly) NSString *bundleIdentifier;
@property (nonatomic, copy, readonly) NSString *displayName;
@property (nonatomic, readonly) int pid;
- (id)processState;
@end

@interface SBApplicationController : NSObject
+ (instancetype)sharedInstance;
- (SBApplication *)applicationWithBundleIdentifier:(NSString *)bundleIdentifier;
@end

// 挂起态拉起 App（第二个参数 YES = 后台挂起，不会把前台 App 顶掉）
extern int SBSLaunchApplicationWithIdentifier(CFStringRef displayIdentifier, Boolean suspended);

@interface SBMainWorkspace : NSObject
+ (instancetype)sharedInstance;
- (id)sceneManager;
@end

@interface SBSceneManager : NSObject
- (NSSet *)allScenes;
+ (id)existingSceneHandleForSceneIdentity:(id)identity;
@end

@interface SBSceneIdentityProvider : NSObject
+ (id)identityForIdentifier:(NSString *)identifier;
@end

@interface SBAppLayout : NSObject
+ (id)homeScreenAppLayout;
@end

@interface SBMainSwitcherViewController : UIViewController
+ (instancetype)sharedInstance;
- (BOOL)_dismissSwitcherNoninteractivelyToAppLayout:(id)layout
                            dismissFloatingSwitcher:(BOOL)dismiss
                                          animated:(BOOL)animated;
@end

#pragma mark - FrontBoard 场景

@interface FBScene : NSObject
@property (nonatomic, copy, readonly) NSString *identifier;
@property (nonatomic, strong, readonly) id layerManager;
@property (nonatomic, strong, readonly) id settings;
- (id)mutableSettings;
- (void)updateSettings:(id)settings withTransitionContext:(id)context;
- (void)updateSettings:(id)settings withTransitionContext:(id)context completion:(id)completion;
@end

@interface FBSceneLayerManager : NSObject
- (NSArray *)layers;
@end

@interface FBSceneManager : NSObject
+ (instancetype)sharedInstance;
@end

@interface FBSMutableSceneSettings : NSObject
@property (nonatomic, getter=isForeground) BOOL foreground;
@end

#pragma mark - UIKit 私有：把场景图层挂成普通视图

@interface _UISceneLayerHostContainerView : UIView
- (instancetype)initWithScene:(id)scene;
- (instancetype)initWithScene:(id)scene debugDescription:(id)description;
- (id)_createHostViewForLayer:(id)layer;
- (id)scene;
@end

@interface UIView (SFSceneLayerHosting)
- (id)_createHostViewForLayer:(id)layer;
@end

#pragma mark - RunningBoard：防止 App 在后台被挂起

enum {
    SFBKSProcessAssertionPreventTaskSuspend            = (1 << 0),
    SFBKSProcessAssertionPreventTaskThrottleDown       = (1 << 1),
    SFBKSProcessAssertionWantsForegroundResourcePriority = (1 << 3),
    SFBKSProcessAssertionPreventThrottleDownUI         = (1 << 5),
};
enum {
    SFBKSProcessAssertionReasonBackgroundUI = 7,
};

@interface RBSTarget : NSObject
+ (instancetype)targetWithPid:(int)pid;
@end

@interface RBSLegacyAttribute : NSObject
+ (instancetype)attributeWithReason:(NSUInteger)reason flags:(NSUInteger)flags;
@end

@interface RBSAssertion : NSObject
- (instancetype)initWithExplanation:(NSString *)explanation
                             target:(RBSTarget *)target
                         attributes:(NSArray *)attributes;
- (BOOL)acquireWithError:(NSError **)error;
- (void)invalidate;
@end

#endif /* SFPrivateAPI_h */
