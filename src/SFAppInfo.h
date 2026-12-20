//
//  SFAppInfo.h
//  一个小窗目标的展示模型（名字 + bundle id + 图标）。
//

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

@interface SFAppInfo : NSObject

@property (nonatomic, copy)   NSString *bundleIdentifier;
@property (nonatomic, copy)   NSString *displayName;
@property (nonatomic, strong) UIImage  *icon;

+ (instancetype)infoWithProxy:(id)proxy;   // LSApplicationProxy
+ (UIImage *)iconForBundleIdentifier:(NSString *)bundleIdentifier;

@end
