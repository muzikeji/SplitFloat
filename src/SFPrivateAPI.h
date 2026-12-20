//
//  SFPrivateAPI.h
//  FrontBoard / SpringBoard / LaunchServices 私有接口的最小声明。
//
//  说明：iOS 16/17 的头文件不在公开 SDK 里，这里只声明插件真正用到的部分，
//  全部调用点都做了 respondsToSelector / @try 保护，所以某个符号在新系统上改名
//  只会让「某一个功能」失效并打日志，不会带崩 SpringBoard。
//

#ifndef SFPrivateAPI_h
#define SFPrivateAPI_h

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>

#pragma mark - LaunchServices

@interface LSApplicationProxy : NSObject
+ (instancetype)applicationProxyForIdentifier:(NSString *)identifier;
@property (nonatomic, copy, readonly) NSString *localizedName;
@property (nonatomic, copy, readonly) NSString *bundleIdentifier;
@property (nonatomic, copy, readonly) NSString *applicationType;
@property (nonatomic, copy, readonly) NSString *teamID;
@property (nonatomic, readonly) NSArray *appTags;
- (NSData *)iconDataForVariant:(id)variant;
@end

@interface LSApplicationWorkspace : NSObject
+ (instancetype)defaultWorkspace;
- (NSArray *)allInstalledApplications;
- (NSArray *)allApplications;
@end

#pragma mark - SpringBoard

@interface SBApplicationController : NSObject
+ (instancetype)sharedInstance;
- (id)applicationWithBundleIdentifier:(NSString *)bundleIdentifier;
@end

// SpringBoardServices 里以「挂起态」拉起 App 的经典接口：
// 第二个参数 suspended = true 表示后台挂起启动，不会把前台 App 顶掉。
extern int SBSLaunchApplicationWithIdentifier(CFStringRef displayIdentifier, Boolean suspended);
extern int SBSLaunchApplicationWithIdentifierAndLaunchOptions(CFStringRef displayIdentifier,
                                                              CFDictionaryRef launchOptions,
                                                              Boolean suspended);

#pragma mark - FrontBoard（场景）

@interface FBSSceneIdentity : NSObject
+ (instancetype)identityForIdentifier:(NSString *)identifier;
@property (nonatomic, copy, readonly) NSString *identifier;
@end

@interface FBSSceneClientIdentity : NSObject
+ (instancetype)localIdentity;
@end

@interface FBSMutableSceneDefinition : NSObject
@property (nonatomic, strong) FBSSceneIdentity *identity;
@property (nonatomic, strong) FBSSceneClientIdentity *clientIdentity;
@property (nonatomic, strong) id specification;
@end

@interface FBSApplicationSceneSpecification : NSObject
@end

@interface FBSSceneSettings : NSObject
@property (nonatomic) CGRect frame;
@property (nonatomic) UIInterfaceOrientation interfaceOrientation;
@property (nonatomic, getter=isForeground) BOOL foreground;
@end

@interface FBSMutableSceneSettings : FBSSceneSettings
@end

@interface FBScene : NSObject
@property (nonatomic, copy, readonly) NSString *identifier;
@property (nonatomic, strong, readonly) id specification;
@property (nonatomic, strong, readonly) id uiPresentationManager;
- (void)activate;
- (void)invalidate;
- (void)updateSettingsWithBlock:(void (^)(FBSMutableSceneSettings *settings))block;
@end

@interface FBSceneManager : NSObject
+ (instancetype)sharedInstance;
- (FBScene *)createSceneWithDefinition:(id)definition;
@end

#endif /* SFPrivateAPI_h */
