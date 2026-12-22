//
//  SFPreferences.h
//  偏好读取：设置面板写 CFPreferences 域 com.muzikeji.splitfloat，SpringBoard 这边同步读。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

extern NSString *const SFPreferencesDomain;
extern NSString *const SFPreferencesChangedNotification;   // darwin notification 名

@interface SFPreferences : NSObject

+ (CGFloat)floatForKey:(NSString *)key fallback:(CGFloat)fallback;
+ (BOOL)boolForKey:(NSString *)key fallback:(BOOL)fallback;
+ (NSInteger)integerForKey:(NSString *)key fallback:(NSInteger)fallback;
+ (NSString *)stringForKey:(NSString *)key fallback:(NSString *)fallback;
+ (void)setString:(NSString *)value forKey:(NSString *)key;
+ (NSDictionary *)dictionaryForKey:(NSString *)key;
+ (void)setDictionary:(NSDictionary *)value forKey:(NSString *)key;
+ (NSArray *)arrayForKey:(NSString *)key;
+ (void)setArray:(NSArray *)value forKey:(NSString *)key;

+ (void)setBool:(BOOL)value forKey:(NSString *)key;
+ (void)setFloat:(CGFloat)value forKey:(NSString *)key;
+ (void)setInteger:(NSInteger)value forKey:(NSString *)key;
+ (void)removeValueForKey:(NSString *)key;

+ (void)startObservingChanges:(void (^)(void))handler;

@end
