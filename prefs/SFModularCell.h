//
//  SFModularCell.h
//  模块化设置单元格：Hero 渐变卡、分区标题、图标行、图标开关、图标滑杆、图标分段
//
//  全部基于 PSTableCell 自己画（不依赖 PSSwitchCell / PSSliderCell 这些私有 cell），
//  取值写值统一走 PSSpecifier 的 get / set target，和 PSListController 完全兼容。
//
//  样式来自 PSSpecifier 的附加键：
//    SFIcon      SF Symbol 名
//    SFAccent    UIColor 主色
//    SFSubtitle  副标题
//    SFValue     右侧值文字
//    SFAction    点击时在 SFRootListController 里执行的方法名
//

#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <Preferences/PSTableCell.h>
#import <UIKit/UIKit.h>

@interface SFHeroCell : PSTableCell
@end

@interface SFHeaderCell : PSTableCell
@end

@interface SFModularCell : PSTableCell
@end

@interface SFModularSwitchCell : PSTableCell
@end

@interface SFModularSliderCell : PSTableCell
@end

@interface SFModularSegmentCell : PSTableCell
@end
