#import "SFSceneRegistry.h"
#import "SFPrivateAPI.h"
#import "SFConfig.h"
#import "SFDiagnostics.h"

// 图层容器可能给的是数组、集合、字典或自定义容器；一律归一化成数组
static NSArray *SFAsLayerArray(id object) {
    if (!object) return nil;
    if ([object isKindOfClass:[NSArray class]]) return object;
    if ([object isKindOfClass:[NSSet class]]) return [(NSSet *)object allObjects];
    if ([object isKindOfClass:[NSOrderedSet class]]) return [(NSOrderedSet *)object array];
    if ([object isKindOfClass:[NSDictionary class]]) return [(NSDictionary *)object allValues];
    if ([object respondsToSelector:@selector(allObjects)]) {
        id values = ((id (*)(id, SEL))objc_msgSend)(object, @selector(allObjects));
        NSArray *array = SFAsLayerArray(values);
        if (array) return array;
    }
    if ([object respondsToSelector:@selector(count)]) {
        @try {
            NSMutableArray *array = [NSMutableArray array];
            for (id item in object) [array addObject:item];
            return array.count ? array : nil;
        } @catch (NSException *e) {
        }
    }
    return nil;
}

static NSMutableDictionary<NSString *, id> *SFForegroundAssertions(void) {
    static NSMutableDictionary *dict;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ dict = [NSMutableDictionary dictionary]; });
    return dict;
}

static NSMutableDictionary<NSString *, id> *SFAssertions(void) {
    static NSMutableDictionary *dict;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ dict = [NSMutableDictionary dictionary]; });
    return dict;
}

static NSMutableSet<NSString *> *SFManagedIDs(void) {
    static NSMutableSet *set;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ set = [NSMutableSet set]; });
    return set;
}

static BOOL SFHooksInstalledFlag = NO;

static NSMutableDictionary<NSString *, dispatch_source_t> *SFKeepAliveTimers(void) {
    static NSMutableDictionary *dict;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ dict = [NSMutableDictionary dictionary]; });
    return dict;
}

@interface SFSceneRegistry ()
+ (void)acquireProcessAssertionNow:(NSString *)bundleIdentifier retries:(NSInteger)retries;
+ (void)pushSettings:(id)settings toScene:(id)scene;
@end

@implementation SFSceneRegistry

#pragma mark - 找 sceneManager

+ (id)sceneManager {
    Class workspaceCls = NSClassFromString(@"SBMainWorkspace");
    @try {
        if (workspaceCls && [workspaceCls respondsToSelector:@selector(sharedInstance)]) {
            id workspace = ((id (*)(id, SEL))objc_msgSend)(workspaceCls, @selector(sharedInstance));
            if (workspace && [workspace respondsToSelector:@selector(sceneManager)]) {
                id manager = ((id (*)(id, SEL))objc_msgSend)(workspace, @selector(sceneManager));
                if (manager) return manager;
            }
        }
    } @catch (NSException *e) {
        SFLog(@"取 SB 的 sceneManager 失败: %@", e.reason);
    }

    Class fbManagerCls = NSClassFromString(@"FBSceneManager");
    if (fbManagerCls && [fbManagerCls respondsToSelector:@selector(sharedInstance)]) {
        return ((id (*)(id, SEL))objc_msgSend)(fbManagerCls, @selector(sharedInstance));
    }
    return nil;
}

+ (id)findSceneInDictionary:(id)dict identifier:(NSString *)bundleIdentifier {
    if (![dict isKindOfClass:[NSDictionary class]] || [(NSDictionary *)dict count] == 0) return nil;

    NSDictionary *scenes = (NSDictionary *)dict;
    id exact = scenes[bundleIdentifier];
    if (exact) return exact;

    for (NSString *key in scenes.allKeys) {
        if (![key isKindOfClass:[NSString class]]) continue;
        if ([key containsString:bundleIdentifier]) return scenes[key];
    }
    return nil;
}

+ (id)sceneFromHandle:(id)handle {
    if (!handle) return nil;
    if ([handle respondsToSelector:@selector(scene)]) {
        return ((id (*)(id, SEL))objc_msgSend)(handle, @selector(scene));
    }
    return nil;
}

+ (id)sceneForBundleIdentifier:(NSString *)bundleIdentifier {
    if (bundleIdentifier.length == 0) return nil;

    id manager = [self sceneManager];
    if (!manager) return nil;

    @try {
        // 1. manager 自己身上的场景字典
        for (NSString *ivarName in @[@"_scenesByID", @"_scenes"]) {
            id scene = [self findSceneInDictionary:SFGetIvar(manager, ivarName.UTF8String)
                                        identifier:bundleIdentifier];
            if (scene) return scene;
        }

        // 2. iOS 15/16：场景挂在 manager 的 _workspace 上
        id workspace = SFGetIvar(manager, "_workspace");
        if (workspace) {
            for (NSString *ivarName in @[@"_allScenesByID", @"_scenesByIdentifier", @"_scenesByID"]) {
                id scene = [self findSceneInDictionary:SFGetIvar(workspace, ivarName.UTF8String)
                                            identifier:bundleIdentifier];
                if (scene) return scene;
            }
        }

        // 3. 场景句柄映射表
        for (NSString *ivarName in @[@"_persistentMapSceneIdentityToSceneHandle",
                                     @"_transientMapSceneIdentityToSceneHandle"]) {
            id map = SFGetIvar(manager, ivarName.UTF8String);
            if ([map respondsToSelector:@selector(allValues)]) {
                for (id handle in [map allValues]) {
                    NSString *sceneIdentifier = nil;
                    if ([handle respondsToSelector:@selector(sceneIdentifier)]) {
                        sceneIdentifier = ((id (*)(id, SEL))objc_msgSend)(handle, @selector(sceneIdentifier));
                    }
                    if (sceneIdentifier.length && [sceneIdentifier containsString:bundleIdentifier]) {
                        id scene = [self sceneFromHandle:handle];
                        if (scene) return scene;
                    }
                }
            }
        }

        // 4. allScenes 一把梭
        if ([manager respondsToSelector:@selector(allScenes)]) {
            id all = ((id (*)(id, SEL))objc_msgSend)(manager, @selector(allScenes));
            for (id scene in all) {
                if (![scene respondsToSelector:@selector(identifier)]) continue;
                NSString *identifier = ((id (*)(id, SEL))objc_msgSend)(scene, @selector(identifier));
                if ([identifier isKindOfClass:[NSString class]] &&
                    [identifier containsString:bundleIdentifier]) {
                    return scene;
                }
            }
        }

        // 5. 深度扫 ivar，兜底
        unsigned int count = 0;
        Ivar *ivars = class_copyIvarList([manager class], &count);
        for (unsigned int i = 0; i < count; i++) {
            const char *type = ivar_getTypeEncoding(ivars[i]);
            if (!type || type[0] != '@') continue;
            id value = SFGetIvar(manager, ivar_getName(ivars[i]));
            if (![value isKindOfClass:[NSDictionary class]]) continue;

            NSDictionary *dict = (NSDictionary *)value;
            for (NSString *key in dict) {
                if (![key isKindOfClass:[NSString class]]) continue;
                if (![key containsString:bundleIdentifier]) continue;
                id candidate = dict[key];
                if ([candidate respondsToSelector:@selector(layerManager)] ||
                    [candidate respondsToSelector:@selector(identifier)]) {
                    free(ivars);
                    return candidate;
                }
                id scene = [self sceneFromHandle:candidate];
                if (scene) {
                    free(ivars);
                    return scene;
                }
            }
        }
        if (ivars) free(ivars);
    } @catch (NSException *e) {
        SFLog(@"查找 %@ 的 scene 异常: %@", bundleIdentifier, e.reason);
    }

    return nil;
}

+ (BOOL)hasSceneForBundleIdentifier:(NSString *)bundleIdentifier {
    return [self sceneForBundleIdentifier:bundleIdentifier] != nil;
}

#pragma mark - 前台状态

+ (void)setScene:(id)scene foreground:(BOOL)foreground {
    if (!scene) return;

    @try {
        if ([scene respondsToSelector:@selector(settings)]) {
            id settings = ((id (*)(id, SEL))objc_msgSend)(scene, @selector(settings));
            if ([settings respondsToSelector:@selector(mutableCopy)]) {
                id mutable = ((id (*)(id, SEL))objc_msgSend)(settings, @selector(mutableCopy));
                if ([mutable respondsToSelector:@selector(setForeground:)]) {
                    ((void (*)(id, SEL, BOOL))objc_msgSend)(mutable, @selector(setForeground:), foreground);
                    if ([scene respondsToSelector:@selector(updateSettings:withTransitionContext:)]) {
                        ((void (*)(id, SEL, id, id))objc_msgSend)(scene,
                                                                  @selector(updateSettings:withTransitionContext:),
                                                                  mutable, nil);
                        return;
                    }
                }
            }
        }

        // 老系统：直接改 _mutableSettings 的 ivar
        id mutable = SFGetIvar(scene, "_mutableSettings");
        if (mutable) {
            SFSetIvarBool(mutable, "_foreground", foreground);
            if ([scene respondsToSelector:@selector(updateSettings:withTransitionContext:)]) {
                ((void (*)(id, SEL, id, id))objc_msgSend)(scene,
                                                          @selector(updateSettings:withTransitionContext:),
                                                          mutable, nil);
            }
        }
    } @catch (NSException *e) {
        SFLog(@"设置 scene 前台态失败: %@", e.reason);
    }
}

#pragma mark - 前台广播 / 相机

static void SFCamHelperHeartbeat(CFNotificationCenterRef center, void *observer,
                                 CFNotificationName name, const void *object,
                                 CFDictionaryRef userInfo) {
    NSString *bundle = userInfo ? (__bridge NSString *)CFDictionaryGetValue(userInfo, CFSTR("bundle")) : nil;
    NSString *what = userInfo ? (__bridge NSString *)CFDictionaryGetValue(userInfo, CFSTR("what")) : nil;
    SFFileLog(@"[相机助手] %@ %@", bundle ?: @"?", what ?: @"在线");

    // 小窗里相机被系统拦死：这个窗口再留着也只是黑屏，直接把 App 切回原生全屏，
    // 用户至少能正常扫码（不这样做的话他只能看着一块黑的预览框）。
    if (bundle.length && [what containsString:@"相机需要全屏"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            id manager = ((id (*)(id, SEL))objc_msgSend)((id)NSClassFromString(@"SFWindowManager"),
                                                         @selector(sharedInstance));
            SEL sel = NSSelectorFromString(@"expandToNativeForBundleIdentifier:");
            if (manager && [manager respondsToSelector:sel]) {
                ((void (*)(id, SEL, id))objc_msgSend)(manager, sel, bundle);
            }
        });
    }
}

// App 是被小窗冷启动的时候，「托管=1」的通知早就发过了，新进程等于没听见。
// 所以 App 内助手起来后先喊一声 hello，这里立刻补一条托管状态回去。
static void SFCamHelperHello(CFNotificationCenterRef center, void *observer,
                             CFNotificationName name, const void *object,
                             CFDictionaryRef userInfo) {
    NSString *bundle = userInfo ? (__bridge NSString *)CFDictionaryGetValue(userInfo, CFSTR("bundle")) : nil;
    if (![bundle isKindOfClass:[NSString class]] || bundle.length == 0) return;
    BOOL managed = [SFManagedIDs() containsObject:bundle];
    SFFileLog(@"[相机助手] %@ 来报到（当前托管=%d）", bundle, managed ? 1 : 0);
    if (managed) [SFSceneRegistry broadcastHostedState:bundle hosted:YES];
}

+ (void)installCameraHelperHeartbeat {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        NULL, SFCamHelperHeartbeat,
                                        CFSTR("com.muzikeji.splitfloat.camalive"),
                                        NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        NULL, SFCamHelperHello,
                                        CFSTR("com.muzikeji.splitfloat.camhello"),
                                        NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
        SFFileLog(@"[相机助手] 已开始监听 App 内助手心跳");
    });
}

// 告诉 App 内的相机辅助 dylib：「你现在被装在小窗里」，让它把 applicationState 报成 Active。
// 相机是唯一被 iOS 硬性绑定在前台状态上的能力，光有画面渲染不够。
+ (void)broadcastHostedState:(NSString *)bundleIdentifier hosted:(BOOL)hosted {
    if (bundleIdentifier.length == 0) return;
    static CFStringRef note = CFSTR("com.muzikeji.splitfloat.hosted");
    NSDictionary *info = @{ @"bundle": bundleIdentifier, @"hosted": (hosted ? @"1" : @"0") };
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         note, NULL,
                                         (__bridge CFDictionaryRef)info, true);
}

+ (void)wakeCameraForBundleIdentifier:(NSString *)bundleIdentifier {
    if (bundleIdentifier.length == 0) return;
    id scene = [self sceneForBundleIdentifier:bundleIdentifier];
    if (!scene) return;

    @try {
        id settings = nil;
        if ([scene respondsToSelector:@selector(settings)]) {
            settings = ((id (*)(id, SEL))objc_msgSend)(scene, @selector(settings));
        }
        if (!settings || ![settings respondsToSelector:@selector(mutableCopy)]) {
            settings = SFGetIvar(scene, "_mutableSettings");
            if (settings) {
                SFSetIvarBool(settings, "_foreground", YES);
                [self pushSettings:settings toScene:scene];
            }
            return;
        }

        id mutable = ((id (*)(id, SEL))objc_msgSend)(settings, @selector(mutableCopy));
        if ([mutable respondsToSelector:@selector(setForeground:)]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(mutable, @selector(setForeground:), YES);
        }
        if ([mutable respondsToSelector:@selector(setDeactivationReasons:)]) {
            ((void (*)(id, SEL, unsigned long long))objc_msgSend)(
                mutable, @selector(setDeactivationReasons:), (unsigned long long)0);
        }
        [self pushSettings:mutable toScene:scene];
        SFFileLog(@"%@ 相机前台态已重推", bundleIdentifier);
    } @catch (NSException *e) {
        SFFileLog(@"%@ 相机前台态重推异常: %@", bundleIdentifier, e.reason);
    }
}

// iOS 16 上 updateSettings 有两个变体，带 completion 的那个更稳，优先用
+ (void)pushSettings:(id)settings toScene:(id)scene {
    if (!settings || !scene) return;
    @try {
        SEL withCompletion = NSSelectorFromString(@"updateSettings:withTransitionContext:completion:");
        if ([scene respondsToSelector:withCompletion]) {
            ((void (*)(id, SEL, id, id, id))objc_msgSend)(scene, withCompletion,
                                                          settings, nil, nil);
            return;
        }
        SEL plain = NSSelectorFromString(@"updateSettings:withTransitionContext:");
        if ([scene respondsToSelector:plain]) {
            ((void (*)(id, SEL, id, id))objc_msgSend)(scene, plain, settings, nil);
        }
    } @catch (NSException *e) {
        SFFileLog(@"推送场景设置异常: %@", e.reason);
    }
}

+ (void)startKeepAliveForBundleIdentifier:(NSString *)bundleIdentifier {
    if (bundleIdentifier.length == 0) return;
    [self stopKeepAliveForBundleIdentifier:bundleIdentifier];

    // 每秒把 scene 顶回前台，否则 App 退到后台后图层会被系统收走，小窗就黑了
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
                                                    dispatch_get_main_queue());
    dispatch_source_set_timer(timer, dispatch_walltime(NULL, 0),
                              1.0 * NSEC_PER_SEC, 0.1 * NSEC_PER_SEC);
    __block NSUInteger tick = 0;
    dispatch_source_set_event_handler(timer, ^{
        id scene = [SFSceneRegistry sceneForBundleIdentifier:bundleIdentifier];
        if (scene) [SFSceneRegistry setScene:scene foreground:YES];
        // 每 2 秒补发一次：App 是在我们广播之后才加载 dylib 的话，靠这次追上
        if (++tick % 2 == 0) {
            [SFSceneRegistry broadcastHostedState:bundleIdentifier hosted:YES];
        }
    });
    dispatch_resume(timer);
    SFKeepAliveTimers()[bundleIdentifier] = timer;
    SFLog(@"%@ 开始保活", bundleIdentifier);
}

+ (void)stopKeepAliveForBundleIdentifier:(NSString *)bundleIdentifier {
    if (bundleIdentifier.length == 0) return;
    dispatch_source_t timer = SFKeepAliveTimers()[bundleIdentifier];
    if (!timer) return;
    dispatch_source_cancel(timer);
    [SFKeepAliveTimers() removeObjectForKey:bundleIdentifier];
    SFLog(@"%@ 停止保活", bundleIdentifier);
}

#pragma mark - 启动

+ (BOOL)launchInBackground:(NSString *)bundleIdentifier {
    if (bundleIdentifier.length == 0) return NO;
    @try {
        int ret = SBSLaunchApplicationWithIdentifier((__bridge CFStringRef)bundleIdentifier, true);
        SFLog(@"挂起态启动 %@ -> %d", bundleIdentifier, ret);
        return ret == 0;
    } @catch (NSException *e) {
        SFLog(@"挂起态启动异常: %@", e.reason);
        return NO;
    }
}

+ (void)launchInForeground:(NSString *)bundleIdentifier {
    if (bundleIdentifier.length == 0) return;
    @try {
        id springBoard = [UIApplication sharedApplication];
        SEL selector = NSSelectorFromString(@"launchApplicationWithIdentifier:suspended:");
        if ([springBoard respondsToSelector:selector]) {
            ((void (*)(id, SEL, id, BOOL))objc_msgSend)(springBoard, selector, bundleIdentifier, NO);
            SFLog(@"前台启动 %@（SpringBoard）", bundleIdentifier);
        } else {
            SBSLaunchApplicationWithIdentifier((__bridge CFStringRef)bundleIdentifier, false);
            SFLog(@"前台启动 %@（SpringBoardServices）", bundleIdentifier);
        }
    } @catch (NSException *e) {
        SFLog(@"前台启动异常: %@", e.reason);
    }
}

// 预热：进程先起来（挂起态），等用户真的点「悬浮启动」时场景已经在，挂载几乎立等可取
+ (BOOL)prewarmBundleIdentifier:(NSString *)bundleIdentifier {
    if (bundleIdentifier.length == 0) return NO;

    static NSMutableDictionary<NSString *, NSNumber *> *recent;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        recent = [NSMutableDictionary dictionary];
    });

    if ([self isRunning:bundleIdentifier]) {
        // 已经在跑，不用重复拉
        return NO;
    }

    NSTimeInterval now = CACurrentMediaTime();
    NSNumber *last = recent[bundleIdentifier];
    if (last && (now - last.doubleValue) < 6.0) return NO;
    recent[bundleIdentifier] = @(now);

    // 关键：拉起是同步 XPC，必须后台执行，否则菜单会「卡半天才弹出来」
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [self launchInBackground:bundleIdentifier];
    });
    [self acquireProcessAssertionForBundleIdentifier:bundleIdentifier];
    SFLog(@"预热 %@（菜单弹出就先在后台拉起）", bundleIdentifier);

    // 只是预热，用户没点的话 30 秒后把断言放掉，别白占资源
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(30.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if ([SFManagedIDs() containsObject:bundleIdentifier]) return;
        [self releaseProcessAssertionForBundleIdentifier:bundleIdentifier];
    });
    return YES;
}

#pragma mark - 保活管理

+ (void)beginManagingBundleIdentifier:(NSString *)bundleIdentifier {
    if (bundleIdentifier.length == 0) return;
    [SFManagedIDs() addObject:bundleIdentifier];
    SFLog(@"开始保活 %@（共 %lu 个）", bundleIdentifier, (unsigned long)SFManagedIDs().count);
    [self startKeepAliveForBundleIdentifier:bundleIdentifier];
    [self acquireProcessAssertionForBundleIdentifier:bundleIdentifier];
    [self broadcastHostedState:bundleIdentifier hosted:YES];

    // 立即把场景推回前台态，触发它重新建立渲染图层
    id scene = [self sceneForBundleIdentifier:bundleIdentifier];
    if (scene) [self setScene:scene foreground:YES];
}

+ (void)endManagingBundleIdentifier:(NSString *)bundleIdentifier {
    if (bundleIdentifier.length == 0) return;
    [SFManagedIDs() removeObject:bundleIdentifier];
    [self stopKeepAliveForBundleIdentifier:bundleIdentifier];
    [self releaseProcessAssertionForBundleIdentifier:bundleIdentifier];
    [self broadcastHostedState:bundleIdentifier hosted:NO];
    SFLog(@"结束保活 %@", bundleIdentifier);
}

+ (NSArray<NSString *> *)managedBundleIdentifiers {
    return SFManagedIDs().allObjects;
}

+ (NSString *)identifierForScene:(id)scene {
    if (!scene) return nil;
    @try {
        id identifier = SFGetIvar(scene, "_identifier");
        if ([identifier isKindOfClass:[NSString class]] && [identifier length]) return identifier;
        if ([scene respondsToSelector:@selector(identifier)]) {
            id value = ((id (*)(id, SEL))objc_msgSend)(scene, @selector(identifier));
            if ([value isKindOfClass:[NSString class]]) return value;
        }
    } @catch (NSException *e) {
        // 忽略
    }
    return nil;
}

+ (BOOL)shouldKeepSceneForeground:(id)scene {
    NSString *identifier = [self identifierForScene:scene];
    if (identifier.length == 0) return NO;
    for (NSString *bundleIdentifier in SFManagedIDs()) {
        if ([identifier containsString:bundleIdentifier]) return YES;
    }
    return NO;
}

+ (BOOL)shouldKeepSceneForegroundForBundleIdentifier:(NSString *)bundleIdentifier {
    if (bundleIdentifier.length == 0) return NO;
    return [SFManagedIDs() containsObject:bundleIdentifier];
}

+ (BOOL)shouldBlockDeactivationForSettings:(id)settings {
    if (SFManagedIDs().count == 0) return NO;

    NSString *identifier = nil;
    @try {
        for (NSString *name in @[@"_identifier", @"_sceneIdentifier", @"_bundleIdentifier"]) {
            id value = SFGetIvar(settings, [name UTF8String]);
            if ([value isKindOfClass:[NSString class]] && [value length]) {
                identifier = value;
                break;
            }
        }
    } @catch (NSException *e) {
        // 忽略
    }

    if (identifier.length == 0) {
        // 拿不到标识时按上游做法保守拦截，否则保活会失效
        return YES;
    }
    for (NSString *bundleIdentifier in SFManagedIDs()) {
        if ([identifier containsString:bundleIdentifier]) return YES;
    }
    return NO;
}

+ (void)markHooksInstalled {
    SFHooksInstalledFlag = YES;
}

+ (BOOL)hooksInstalled {
    return SFHooksInstalledFlag;
}

// 一个 scene 的图层可能挂在不同位置，按命中顺序全试一遍。
// iOS 16 上 layerManager 为 nil 的情况很常见，这时图层其实是空的，需要换路径。
+ (NSArray *)layersForScene:(id)scene {
    if (!scene) return @[];

    @try {
        // 1. layerManager.layers（可能是 NSSet / NSArray / 字典）
        id manager = nil;
        if ([scene respondsToSelector:@selector(layerManager)]) {
            manager = ((id (*)(id, SEL))objc_msgSend)(scene, @selector(layerManager));
        }
        if (!manager) manager = SFGetIvar(scene, "_layerManager");

        if (manager) {
            for (NSString *sel in @[@"layers", @"_layers", @"allLayers", @"_layerMap"]) {
                SEL selector = NSSelectorFromString(sel);
                if (![manager respondsToSelector:selector]) continue;
                id raw = ((id (*)(id, SEL))objc_msgSend)(manager, selector);
                NSArray *array = SFAsLayerArray(raw);
                if (array.count > 0) return array;
            }

            // 直接翻 ivar，绕过封装
            unsigned int count = 0;
            Ivar *ivars = class_copyIvarList([manager class], &count);
            for (unsigned int i = 0; i < count; i++) {
                const char *type = ivar_getTypeEncoding(ivars[i]);
                if (!type || type[0] != '@') continue;
                id value = SFGetIvar(manager, ivar_getName(ivars[i]));
                NSArray *array = SFAsLayerArray(value);
                if (array.count > 0) {
                    free(ivars);
                    return array;
                }
            }
            if (ivars) free(ivars);
        }

        // 2. scene 自己身上的图层容器
        for (NSString *name in @[@"_layers", @"_layerManagerLayers", @"_sceneLayers"]) {
            NSArray *array = SFAsLayerArray(SFGetIvar(scene, name.UTF8String));
            if (array.count > 0) return array;
        }

        // 3. scene.uiPresentationManager 里的呈现图层
        id presentation = SFGetIvar(scene, "_uiPresentationManager");
        if (presentation) {
            for (NSString *sel in @[@"layers", @"_layers", @"presentationLayers"]) {
                SEL selector = NSSelectorFromString(sel);
                if (![presentation respondsToSelector:selector]) continue;
                NSArray *array = SFAsLayerArray(((id (*)(id, SEL))objc_msgSend)(presentation, selector));
                if (array.count > 0) return array;
            }
        }
    } @catch (NSException *e) {
        SFLog(@"取图层异常: %@", e.reason);
    }

    return @[];
}

// 给诊断用：把 layerManager 上 layers 的原始类型打出来，确认它到底是不是空
+ (NSString *)layerStorageDescriptionForScene:(id)scene {
    @try {
        id manager = SFGetIvar(scene, "_layerManager");
        if (!manager && [scene respondsToSelector:@selector(layerManager)]) {
            manager = ((id (*)(id, SEL))objc_msgSend)(scene, @selector(layerManager));
        }
        if (!manager) return @"(没有 layerManager)";
        NSMutableArray *parts = [NSMutableArray array];
        for (NSString *sel in @[@"layers", @"_layers", @"allLayers", @"_layerMap"]) {
            SEL selector = NSSelectorFromString(sel);
            if (![manager respondsToSelector:selector]) continue;
            id raw = ((id (*)(id, SEL))objc_msgSend)(manager, selector);
            [parts addObject:[NSString stringWithFormat:@"%@=%@(%@)", sel,
                              raw ? NSStringFromClass([raw class]) : @"nil",
                              [raw respondsToSelector:@selector(count)] ? @([(id)raw count]) : @"?"]];
        }
        return [parts componentsJoinedByString:@" "];
    } @catch (NSException *e) {
        return [NSString stringWithFormat:@"异常 %@", e.reason];
    }
}

// App 进程是否在跑。只有跑着的 App 才有可宿主的 scene，
// 没跑的不去拉起它（拉起会把用户当前界面顶掉）。
+ (BOOL)isRunning:(NSString *)bundleIdentifier {
    if (bundleIdentifier.length == 0) return NO;
    Class controllerCls = NSClassFromString(@"SBApplicationController");
    if (!controllerCls) return NO;
    @try {
        id controller = ((id (*)(id, SEL))objc_msgSend)(controllerCls, @selector(sharedInstance));
        SEL selector = NSSelectorFromString(@"applicationWithBundleIdentifier:");
        if (![controller respondsToSelector:selector]) return NO;
        id app = ((id (*)(id, SEL, id))objc_msgSend)(controller, selector, bundleIdentifier);
        if (!app) return NO;

        if ([app respondsToSelector:@selector(processState)]) {
            id state = ((id (*)(id, SEL))objc_msgSend)(app, @selector(processState));
            if (state && [state respondsToSelector:@selector(isRunning)]) {
                return ((BOOL (*)(id, SEL))objc_msgSend)(state, @selector(isRunning));
            }
        }
        // 退而求其次：有非零 pid 就当在跑
        if ([app respondsToSelector:@selector(pid)]) {
            return ((int (*)(id, SEL))objc_msgSend)(app, @selector(pid)) > 0;
        }
    } @catch (NSException *e) {
        SFLog(@"查询 %@ 运行状态异常: %@", bundleIdentifier, e.reason);
    }
    return NO;
}

// 把 App 切回原生全屏显示（小窗的「放大」就是这个语义）
+ (void)openNatively:(NSString *)bundleIdentifier {
    if (bundleIdentifier.length == 0) return;
    @try {
        SBSLaunchApplicationWithIdentifier((__bridge CFStringRef)bundleIdentifier, false);
        SFLog(@"切回原生显示 %@", bundleIdentifier);
        return;
    } @catch (NSException *e) {
        SFLog(@"原生启动异常: %@", e.reason);
    }

    @try {
        Class workspaceCls = NSClassFromString(@"LSApplicationWorkspace");
        if (workspaceCls) {
            id workspace = ((id (*)(id, SEL))objc_msgSend)(workspaceCls, @selector(defaultWorkspace));
            SEL selector = NSSelectorFromString(@"openApplicationWithBundleID:");
            if ([workspace respondsToSelector:selector]) {
                ((BOOL (*)(id, SEL, id))objc_msgSend)(workspace, selector, bundleIdentifier);
            }
        }
    } @catch (NSException *e) {
        SFLog(@"LS 打开异常: %@", e.reason);
    }
}

+ (int)pidForBundleIdentifier:(NSString *)bundleIdentifier {
    Class controllerCls = NSClassFromString(@"SBApplicationController");
    if (!controllerCls) return 0;

    @try {
        id controller = ((id (*)(id, SEL))objc_msgSend)(controllerCls, @selector(sharedInstance));
        SEL selector = NSSelectorFromString(@"applicationWithBundleIdentifier:");
        if (![controller respondsToSelector:selector]) return 0;

        id app = ((id (*)(id, SEL, id))objc_msgSend)(controller, selector, bundleIdentifier);
        if (!app) return 0;

        if ([app respondsToSelector:@selector(pid)]) {
            return ((int (*)(id, SEL))objc_msgSend)(app, @selector(pid));
        }
        id state = [app respondsToSelector:@selector(processState)]
            ? ((id (*)(id, SEL))objc_msgSend)(app, @selector(processState)) : nil;
        if (state && [state respondsToSelector:@selector(pid)]) {
            return ((int (*)(id, SEL))objc_msgSend)(state, @selector(pid));
        }
    } @catch (NSException *e) {
        SFLog(@"取 pid 异常: %@", e.reason);
    }
    return 0;
}

#pragma mark - 进程断言

static dispatch_queue_t SFAssertionQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("com.muzikeji.splitfloat.assertion", DISPATCH_QUEUE_SERIAL);
    });
    return queue;
}

// 对外接口一律丢后台：acquireWithError: 是同步 XPC，放主线程会把 SpringBoard 卡住
// （表现就是菜单弹不出来、小窗点了半天才动）
+ (void)acquireProcessAssertionForBundleIdentifier:(NSString *)bundleIdentifier {
    if (bundleIdentifier.length == 0) return;
    dispatch_async(SFAssertionQueue(), ^{
        [self acquireProcessAssertionNow:bundleIdentifier retries:3];
    });
}

+ (void)acquireProcessAssertionNow:(NSString *)bundleIdentifier retries:(NSInteger)retries {
    int pid = [self pidForBundleIdentifier:bundleIdentifier];
    if (pid <= 0) {
        // 刚拉起的 App 还没 pid，等 0.25s 再试（以前在主线程每 3 轮试一次，很卡）
        if (retries > 0) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                           SFAssertionQueue(), ^{
                [self acquireProcessAssertionNow:bundleIdentifier retries:retries - 1];
            });
        } else {
            SFLog(@"%@ 没有 pid，跳过断言", bundleIdentifier);
        }
        return;
    }
    if (SFAssertions()[bundleIdentifier]) return;

    @try {
        Class targetCls = NSClassFromString(@"RBSTarget");
        Class attributeCls = NSClassFromString(@"RBSLegacyAttribute");
        Class assertionCls = NSClassFromString(@"RBSAssertion");
        if (!targetCls || !attributeCls || !assertionCls) return;

        id target = ((id (*)(id, SEL, int))objc_msgSend)(targetCls, @selector(targetWithPid:), pid);
        NSUInteger flags = SFBKSProcessAssertionPreventTaskSuspend |
                           SFBKSProcessAssertionPreventTaskThrottleDown |
                           SFBKSProcessAssertionWantsForegroundResourcePriority |
                           SFBKSProcessAssertionPreventThrottleDownUI;
        id attribute = ((id (*)(id, SEL, NSUInteger, NSUInteger))objc_msgSend)(
            attributeCls, @selector(attributeWithReason:flags:),
            (NSUInteger)SFBKSProcessAssertionReasonBackgroundUI, flags);

        id assertion = ((id (*)(id, SEL, id, id, id))objc_msgSend)(
            [assertionCls alloc],
            @selector(initWithExplanation:target:attributes:),
            @"SplitFloat 保持小窗 App 存活", target, @[attribute]);

        NSError *error = nil;
        BOOL ok = ((BOOL (*)(id, SEL, NSError **))objc_msgSend)(assertion,
                                                               @selector(acquireWithError:),
                                                               &error);
        if (ok) {
            @synchronized(SFAssertions()) { SFAssertions()[bundleIdentifier] = assertion; }
            SFFileLog(@"%@ pid=%d 已拿到进程断言", bundleIdentifier, pid);
        } else {
            SFFileLog(@"%@ 进程断言失败: %@", bundleIdentifier, error);
        }

        // 相机看的是 RunningBoard 的前台态，不是 UI。顺手挂一条 frontboard Foreground 断言，
        // 拿不到也无害（会被系统直接拒掉），拿得到相机就能起。
        @try {
            Class domainCls = NSClassFromString(@"RBSDomainAttribute");
            if (domainCls && assertionCls && targetCls) {
                id domain = ((id (*)(id, SEL, id, id))objc_msgSend)(
                    [domainCls alloc], @selector(initWithDomain:name:),
                    @"com.apple.frontboard", @"Foreground");
                if (domain) {
                    id fg = ((id (*)(id, SEL, id, id, id))objc_msgSend)(
                        [assertionCls alloc], @selector(initWithExplanation:target:attributes:),
                        @"MuziSplit 相机前台", target, @[domain]);
                    NSError *fgError = nil;
                    BOOL fgOK = ((BOOL (*)(id, SEL, NSError **))objc_msgSend)(
                        fg, @selector(acquireWithError:), &fgError);
                    SFFileLog(@"%@ 前台断言 -> %d %@", bundleIdentifier, fgOK,
                           fgOK ? @"" : (fgError.localizedDescription ?: @""));
                    if (fgOK) {
                        @synchronized(SFForegroundAssertions()) {
                            SFForegroundAssertions()[bundleIdentifier] = fg;
                        }
                    }
                }
            }
        } @catch (NSException *e) {
            SFFileLog(@"前台断言异常: %@", e.reason);
        }

        // 有些系统上进程已经被挂起，补一刀 SIGCONT
        kill(pid, SIGCONT);
    } @catch (NSException *e) {
        SFLog(@"进程断言异常: %@", e.reason);
    }
}

+ (void)releaseProcessAssertionForBundleIdentifier:(NSString *)bundleIdentifier {
    NSString *hostedKey = [bundleIdentifier copy];
    id assertion = nil;
    @synchronized(SFAssertions()) { assertion = SFAssertions()[bundleIdentifier]; }
    if (!assertion) return;
    @try {
        if ([assertion respondsToSelector:@selector(invalidate)]) {
            ((void (*)(id, SEL))objc_msgSend)(assertion, @selector(invalidate));
        }
    } @catch (NSException *e) {
        SFLog(@"释放断言异常: %@", e.reason);
    }
    @synchronized(SFAssertions()) { [SFAssertions() removeObjectForKey:bundleIdentifier]; }

    id fgAssertion = nil;
    @synchronized(SFForegroundAssertions()) {
        fgAssertion = SFForegroundAssertions()[hostedKey];
        [SFForegroundAssertions() removeObjectForKey:hostedKey];
    }
    if (fgAssertion && [fgAssertion respondsToSelector:@selector(invalidate)]) {
        ((void (*)(id, SEL))objc_msgSend)(fgAssertion, @selector(invalidate));
    }
}

#pragma mark - 回桌面

+ (void)goHomeIfPossible {
    @try {
        Class switcherCls = NSClassFromString(@"SBMainSwitcherViewController");
        Class layoutCls = NSClassFromString(@"SBAppLayout");
        if (!switcherCls || !layoutCls) return;

        id switcher = ((id (*)(id, SEL))objc_msgSend)(switcherCls, @selector(sharedInstance));
        SEL dismissSelector = @selector(_dismissSwitcherNoninteractivelyToAppLayout:dismissFloatingSwitcher:animated:);
        if (![switcher respondsToSelector:dismissSelector]) return;

        id homeLayout = ((id (*)(id, SEL))objc_msgSend)(layoutCls, @selector(homeScreenAppLayout));
        if (!homeLayout) return;

        ((void (*)(id, SEL, id, BOOL, BOOL))objc_msgSend)(switcher, dismissSelector,
                                                          homeLayout, NO, NO);
        SFLog(@"已切回桌面");
    } @catch (NSException *e) {
        SFLog(@"回桌面失败: %@", e.reason);
    }
}


+ (void)terminateBundleIdentifier:(NSString *)bundleIdentifier {
    int pid = [self pidForBundleIdentifier:bundleIdentifier];
    if (pid <= 0) return;
    kill(pid, SIGKILL);
    SFLog(@"已结束 %@ (pid=%d)", bundleIdentifier, pid);
}

@end
