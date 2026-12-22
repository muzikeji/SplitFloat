//
//  SFTheme.h
//  MuziSplit 设置页视觉：圆角卡片、彩色图标徽章、分区标题、渐变 Hero
//
//  参考「季伯触影」那套模块化风格：彩色 Hero 卡 + 白底圆角分组卡 +
//  每个分区标题带彩色图标 + 开关/滑杆同一套配色。
//

#import <UIKit/UIKit.h>

#define SF_CARD_INSET 16.0   // 卡片左右留白
#define SF_CARD_INNER 14.0   // 卡片内边距
#define SF_ICON_SIZE  28.0   // 图标徽章边长
#define SF_ICON_TEXT_GAP 12.0

UIColor *SFThemeColor(NSString *hex, UIColor *fallback);

// 分区主色
UIColor *SFAccentPink(void);
UIColor *SFAccentOrange(void);
UIColor *SFAccentBlue(void);
UIColor *SFAccentTeal(void);
UIColor *SFAccentPurple(void);
UIColor *SFAccentGray(void);
UIColor *SFAccentRed(void);

// SF Symbol → 指定颜色、字重的图标
UIImage *SFThemeIcon(NSString *name, UIColor *color, CGFloat point, UIFontWeight weight);

// 圆角彩色底 + 居中图标，返回徽章视图（iconView 通过 outIcon 带出）
UIView *SFThemeIconBadge(NSString *name, UIColor *color, UIImageView **outIcon);

// 卡片容器（懒建，挂在 contentView 最底层，带一条分隔线）
UIView *SFThemeCardInCell(UITableViewCell *cell);

// 卡片排版：分组第 0 行是标题，卡片从第 1 行开始，首行上圆角、末行下圆角
void SFThemeLayoutCard(UITableViewCell *cell, UIView *card, UIColor *accent);
