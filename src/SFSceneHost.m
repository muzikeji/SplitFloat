#import "SFSceneHost.h"
#import "SFPrivateAPI.h"
#import "SFConfig.h"

#pragma mark - 私有 API 安全调用小工具

static BOOL SFHas(id obj, NSString *selectorName) {
    return obj && [obj respondsToSelector:NSSelectorFromString(selectorName)];
}

// 只在对象真的实现了这个 setter 时才调用，避免 unrecognized selector
static void SFSetObject(id obj, NSString *selectorName, id value) {
    if (!value || !SFHas(obj, selectorName)) return;
    ((void (*)(id, SEL, id))objc_msgSend)(obj, NSSelectorFromString(selectorName), value);
}

// setter 不存在时再试一次 KVC（有些版本只有 ivar + KVC）
static void SFSetObjectOrKVC(id obj, NSString *selectorName, NSString *key, id value) {
    if (!value) return;
    if (SFHas(obj, selectorName)) {
        ((void (*)(id, SEL, id))objc_msgSend)(obj, NSSelectorFromString(selectorName), value);
        return;
    }
    @try {
        [obj setValue:value forKey:key];
    } @catch (NSException *e) {
        // 版本差异，忽略
    }
}

static void SFSetCGRect(id obj, CGRect rect) {
    if (!SFHas(obj, @"setFrame:")) return;
    ((void (*)(id, SEL, CGRect))objc_msgSend)(obj, NSSelectorFromString(@"setFrame:"), rect);
}

static void SFSetInteger(id obj, NSString *selectorName, long value) {
    if (!SFHas(obj, selectorName)) return;
    ((void (*)(id, SEL, long))objc_msgSend)(obj, NSSelectorFromString(selectorName), value);
}

static id SFCall0(id obj, NSString *selectorName) {
    if (!SFHas(obj, selectorName)) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(obj, NSSelectorFromString(selectorName));
}

#pragma mark - SFSceneHost

@interface SFSceneHost ()
@property (nonatomic, copy, readwrite) NSString *bundleIdentifier;
@property (nonatomic, strong, readwrite) UIView *presentationView;
@property (nonatomic, strong) id scene;
@property (nonatomic, strong) id presenter;
@property (nonatomic) CGRect currentFrame;
@end

@implementation SFSceneHost

- (instancetype)initWithBundleIdentifier:(NSString *)bundleIdentifier {
    self = [super init];
    if (self) {
        _bundleIdentifier = [bundleIdentifier copy];
        _currentFrame = CGRectZero;
    }
    return self;
}

#pragma mark 启动流程

- (void)startWithFrame:(CGRect)frame completion:(SFSceneStartCompletion)completion {
    self.currentFrame = frame;
    SFSceneStartCompletion done = ^(BOOL ok, NSString *message) {
        if (completion) completion(ok, message);
    };

    if (self.bundleIdentifier.length == 0) {
        done(NO, @"没有指定 App");
        return;
    }

    // 1. 冷启动：以挂起态拉起进程，避免把用户当前的 App 顶掉
    [self warmLaunch];

    // 2. 轮询等进程就绪，再建场景
    [self waitForAppReadyAttempt:0 completion:done];
}

- (void)warmLaunch {
    Class ctrlCls = NSClassFromString(@"SBApplicationController");
    id app = nil;
    @try {
        if (ctrlCls) {
            id ctrl = ((id (*)(id, SEL))objc_msgSend)(ctrlCls, @selector(sharedInstance));
            if (SFHas(ctrl, @"applicationWithBundleIdentifier:")) {
                app = ((id (*)(id, SEL, id))objc_msgSend)(ctrl,
                                                          NSSelectorFromString(@"applicationWithBundleIdentifier:"),
                                                          self.bundleIdentifier);
            }
        }
        // 已经在跑就不用管
        if (app && [[app valueForKey:@"pid"] intValue] > 0) return;
    } @catch (NSException *e) {
        // 忽略
    }

    @try {
        int ret = SBSLaunchApplicationWithIdentifier((__bridge CFStringRef)self.bundleIdentifier, true);
        SFLog(@"挂起态启动 %@ -> %d", self.bundleIdentifier, ret);
    } @catch (NSException *e) {
        SFLog(@"挂起态启动异常: %@", e.reason);
    }
}

- (BOOL)isAppRunning {
    Class ctrlCls = NSClassFromString(@"SBApplicationController");
    if (!ctrlCls) return NO;
    @try {
        id ctrl = ((id (*)(id, SEL))objc_msgSend)(ctrlCls, @selector(sharedInstance));
        if (!SFHas(ctrl, @"applicationWithBundleIdentifier:")) return NO;
        id app = ((id (*)(id, SEL, id))objc_msgSend)(ctrl,
                                                     NSSelectorFromString(@"applicationWithBundleIdentifier:"),
                                                     self.bundleIdentifier);
        if (!app) return NO;
        if (SFHas(app, @"isRunning")) {
            return ((BOOL (*)(id, SEL))objc_msgSend)(app, NSSelectorFromString(@"isRunning"));
        }
        NSNumber *pid = [app valueForKey:@"pid"];
        return [pid intValue] > 0;
    } @catch (NSException *e) {
        return NO;
    }
}

- (void)waitForAppReadyAttempt:(NSUInteger)attempt completion:(SFSceneStartCompletion)completion {
    if (attempt > 0 && [self isAppRunning]) {
        [self buildSceneAndPresentWithCompletion:completion];
        return;
    }

    if (attempt >= SFWarmLaunchMaxAttempts) {
        // 进程没起来也硬试一次：建场景本身有时就能把进程拉起来
        SFLog(@"等待 %@ 就绪超时，仍然尝试建场景", self.bundleIdentifier);
        [self buildSceneAndPresentWithCompletion:completion];
        return;
    }

    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self waitForAppReadyAttempt:attempt + 1 completion:completion];
    });
}

#pragma mark 建场景

- (void)buildSceneAndPresentWithCompletion:(SFSceneStartCompletion)completion {
    NSString *error = nil;
    BOOL ok = [self buildScene:&error];
    if (!ok) {
        SFLog(@"建场景失败: %@", error);
        if (completion) completion(NO, error ?: @"场景创建失败");
        return;
    }

    [self updateFrame:self.currentFrame];

    // 给 App 一点时间把首帧画出来
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        BOOL visible = (self.presentationView != nil);
        if (!visible) {
            if (completion) completion(NO, @"App 未返回画面，可能需要先手动启动一次该 App");
            return;
        }
        if (completion) completion(YES, nil);
    });
}

- (BOOL)buildScene:(NSString **)error {
    Class defCls        = NSClassFromString(@"FBSMutableSceneDefinition");
    Class identityCls   = NSClassFromString(@"FBSSceneIdentity");
    Class clientIdCls   = NSClassFromString(@"FBSSceneClientIdentity");
    Class managerCls    = NSClassFromString(@"FBSceneManager");
    Class specCls       = NSClassFromString(@"SBApplicationSceneSpecification")
                          ?: NSClassFromString(@"FBSApplicationSceneSpecification");

    if (!defCls || !identityCls || !managerCls) {
        if (error) *error = @"FrontBoard 私有类不可用";
        return NO;
    }

    @try {
        NSString *sceneIdentifier = [NSString stringWithFormat:@"com.muzikeji.splitfloat.%@.%@",
                                     self.bundleIdentifier,
                                     [[NSUUID UUID] UUIDString]];

        id definition = [[defCls alloc] init];

        id identity = ((id (*)(id, SEL, id))objc_msgSend)(identityCls,
                                                          @selector(identityForIdentifier:),
                                                          sceneIdentifier);
        SFSetObject(definition, @"setIdentity:", identity);

        if (clientIdCls && SFHas(clientIdCls, @"localIdentity")) {
            id clientIdentity = ((id (*)(id, SEL))objc_msgSend)(clientIdCls, @selector(localIdentity));
            SFSetObject(definition, @"setClientIdentity:", clientIdentity);
        }

        id spec = specCls ? [[specCls alloc] init] : nil;
        if (spec) {
            // 各版本字段名不一致，能设的都设一遍；设不上的会被安全忽略
            SFSetObjectOrKVC(spec, @"setBundleIdentifier:", @"bundleIdentifier", self.bundleIdentifier);
            SFSetObjectOrKVC(spec, @"setApplicationIdentifier:", @"applicationIdentifier", self.bundleIdentifier);
            SFSetObjectOrKVC(spec, @"setSceneIdentifier:", @"sceneIdentifier", sceneIdentifier);
            SFSetObject(definition, @"setSpecification:", spec);
        }

        SFSetObjectOrKVC(definition, @"setBundleIdentifier:", @"bundleIdentifier", self.bundleIdentifier);
        SFSetObjectOrKVC(definition, @"setApplicationIdentifier:", @"applicationIdentifier", self.bundleIdentifier);
        SFSetObjectOrKVC(definition, @"setSceneIdentifier:", @"sceneIdentifier", sceneIdentifier);

        id manager = ((id (*)(id, SEL))objc_msgSend)(managerCls, @selector(sharedInstance));
        if (!SFHas(manager, @"createSceneWithDefinition:")) {
            if (error) *error = @"FBSceneManager 不支持 createSceneWithDefinition:";
            return NO;
        }

        id scene = ((id (*)(id, SEL, id))objc_msgSend)(manager,
                                                       @selector(createSceneWithDefinition:),
                                                       definition);
        if (!scene) {
            if (error) *error = @"FBScene 创建返回空";
            return NO;
        }
        self.scene = scene;

        // 场景呈现器：把远程画面包成一个普通 UIView
        id presentationManager = SFCall0(scene, @"uiPresentationManager");
        if (!presentationManager) {
            if (error) *error = @"拿不到 uiPresentationManager";
            return NO;
        }

        id presenter = nil;
        if (SFHas(presentationManager, @"createPresenterWithIdentifier:priority:")) {
            presenter = ((id (*)(id, SEL, id, double))objc_msgSend)(presentationManager,
                                                                    @selector(createPresenterWithIdentifier:priority:),
                                                                    @"splitfloat",
                                                                    1.0);
        } else if (SFHas(presentationManager, @"createPresenterWithIdentifier:")) {
            presenter = ((id (*)(id, SEL, id))objc_msgSend)(presentationManager,
                                                            NSSelectorFromString(@"createPresenterWithIdentifier:"),
                                                            @"splitfloat");
        }
        if (!presenter) {
            if (error) *error = @"场景呈现器创建失败";
            return NO;
        }
        self.presenter = presenter;

        if (SFHas(presenter, @"activate")) {
            ((void (*)(id, SEL))objc_msgSend)(presenter, NSSelectorFromString(@"activate"));
        }

        UIView *view = SFCall0(presenter, @"presentationView");
        if (!view) {
            if (error) *error = @"场景画面为空";
            return NO;
        }

        view.frame = CGRectMake(0, 0, MAX(self.currentFrame.size.width, 1),
                                MAX(self.currentFrame.size.height, 1));
        view.backgroundColor = [UIColor blackColor];
        view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.presentationView = view;

        if (SFHas(scene, @"activate")) {
            ((void (*)(id, SEL))objc_msgSend)(scene, NSSelectorFromString(@"activate"));
        }

        SFLog(@"场景已创建 %@ (scene=%@)", self.bundleIdentifier, sceneIdentifier);
        return YES;
    } @catch (NSException *e) {
        SFLog(@"建场景异常: %@ %@", e.name, e.reason);
        if (error) *error = [NSString stringWithFormat:@"场景异常: %@", e.reason];
        return NO;
    }
}

#pragma mark 尺寸

- (void)updateFrame:(CGRect)frame {
    self.currentFrame = frame;
    if (CGRectIsEmpty(frame)) return;

    self.presentationView.frame = CGRectMake(0, 0, frame.size.width, frame.size.height);

    id scene = self.scene;
    if (!scene) return;

    @try {
        if (SFHas(scene, @"updateSettingsWithBlock:")) {
            void (^block)(id) = ^(id settings) {
                if (!settings) return;
                SFSetCGRect(settings, frame);
                SFSetInteger(settings, @"setInterfaceOrientation:", UIInterfaceOrientationPortrait);
            };
            ((void (*)(id, SEL, id))objc_msgSend)(scene,
                                                  NSSelectorFromString(@"updateSettingsWithBlock:"),
                                                  block);
        }
    } @catch (NSException *e) {
        SFLog(@"更新场景尺寸失败: %@", e.reason);
    }
}

#pragma mark 清理

- (void)stop {
    @try {
        if (self.presenter && SFHas(self.presenter, @"deactivate")) {
            ((void (*)(id, SEL))objc_msgSend)(self.presenter, NSSelectorFromString(@"deactivate"));
        }
        if (self.presenter && SFHas(self.presenter, @"invalidate")) {
            ((void (*)(id, SEL))objc_msgSend)(self.presenter, NSSelectorFromString(@"invalidate"));
        }
        if (self.scene && SFHas(self.scene, @"invalidate")) {
            ((void (*)(id, SEL))objc_msgSend)(self.scene, NSSelectorFromString(@"invalidate"));
        }
    } @catch (NSException *e) {
        SFLog(@"关闭场景异常: %@", e.reason);
    }

    [self.presentationView removeFromSuperview];
    self.presentationView = nil;
    self.presenter = nil;
    self.scene = nil;
}

@end
