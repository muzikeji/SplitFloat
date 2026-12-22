#import "SFTheme.h"

UIColor *SFThemeColor(NSString *hex, UIColor *fallback) {
    if (![hex isKindOfClass:[NSString class]] || hex.length < 7) return fallback;
    unsigned int value = 0;
    NSScanner *scanner = [NSScanner scannerWithString:[hex stringByReplacingOccurrencesOfString:@"#" withString:@""]];
    if (![scanner scanHexInt:&value]) return fallback;
    return [UIColor colorWithRed:((value >> 16) & 0xFF) / 255.0
                           green:((value >> 8) & 0xFF) / 255.0
                            blue:(value & 0xFF) / 255.0
                           alpha:1.0];
}

UIColor *SFAccentPink(void)   { static UIColor *c; static dispatch_once_t o; dispatch_once(&o, ^{ c = SFThemeColor(@"#FF5C8A", [UIColor systemPinkColor]); }); return c; }
UIColor *SFAccentOrange(void) { static UIColor *c; static dispatch_once_t o; dispatch_once(&o, ^{ c = SFThemeColor(@"#FF9F0A", [UIColor systemOrangeColor]); }); return c; }
UIColor *SFAccentBlue(void)   { static UIColor *c; static dispatch_once_t o; dispatch_once(&o, ^{ c = SFThemeColor(@"#3C9DFF", [UIColor systemBlueColor]); }); return c; }
UIColor *SFAccentTeal(void)   { static UIColor *c; static dispatch_once_t o; dispatch_once(&o, ^{ c = SFThemeColor(@"#22C3B4", [UIColor systemTealColor]); }); return c; }
UIColor *SFAccentPurple(void) { static UIColor *c; static dispatch_once_t o; dispatch_once(&o, ^{ c = SFThemeColor(@"#AF8CFF", [UIColor systemPurpleColor]); }); return c; }
UIColor *SFAccentGray(void)   { static UIColor *c; static dispatch_once_t o; dispatch_once(&o, ^{ c = SFThemeColor(@"#8E8E93", [UIColor systemGrayColor]); }); return c; }
UIColor *SFAccentRed(void)    { static UIColor *c; static dispatch_once_t o; dispatch_once(&o, ^{ c = SFThemeColor(@"#FF453A", [UIColor systemRedColor]); }); return c; }

UIImage *SFThemeIcon(NSString *name, UIColor *color, CGFloat point, UIFontWeight weight) {
    if (name.length == 0) return nil;
    UIImageConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:point weight:weight];
    UIImage *image = [UIImage systemImageNamed:name withConfiguration:config];
    if (!image) image = [UIImage systemImageNamed:name];
    return [image imageWithTintColor:color renderingMode:UIImageRenderingModeAlwaysOriginal];
}

UIView *SFThemeIconBadge(NSString *name, UIColor *color, UIImageView **outIcon) {
    UIView *badge = [[UIView alloc] initWithFrame:CGRectMake(0, 0, SF_ICON_SIZE, SF_ICON_SIZE)];
    badge.backgroundColor = [color colorWithAlphaComponent:0.14];
    badge.layer.cornerRadius = 9.0;
    badge.layer.cornerCurve = kCACornerCurveContinuous;
    badge.userInteractionEnabled = NO;

    UIImageView *icon = [[UIImageView alloc] initWithImage:SFThemeIcon(name, color, 15.0, UIFontWeightSemibold)];
    icon.contentMode = UIViewContentModeScaleAspectFit;
    icon.frame = badge.bounds;
    icon.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [badge addSubview:icon];
    if (outIcon) *outIcon = icon;
    return badge;
}

static const NSInteger kSFCardTag = 0x5F5C;
static const NSInteger kSFSeparatorTag = 0x5F5D;

UIView *SFThemeCardInCell(UITableViewCell *cell) {
    UIView *card = [cell.contentView viewWithTag:kSFCardTag];
    if (card) return card;
    card = [[UIView alloc] initWithFrame:cell.bounds];
    card.tag = kSFCardTag;
    card.userInteractionEnabled = NO;
    card.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    card.layer.cornerRadius = 14.0;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    [cell.contentView insertSubview:card atIndex:0];

    UIView *separator = [[UIView alloc] initWithFrame:CGRectZero];
    separator.tag = kSFSeparatorTag;
    separator.backgroundColor = [UIColor separatorColor];
    [card addSubview:separator];
    return card;
}

void SFThemeLayoutCard(UITableViewCell *cell, UIView *card, UIColor *accent) {
    UITableView *table = [cell.superview isKindOfClass:[UITableView class]] ? (UITableView *)cell.superview : nil;
    NSIndexPath *ip = table ? [table indexPathForCell:cell] : nil;
    NSInteger rows = ip ? [table numberOfRowsInSection:ip.section] : 1;
    NSInteger row = ip ? ip.row : 1;

    // 分组第 0 行是空分组格，第 1 行是分区标题行（透明），卡片从第 2 行开始
    BOOL isTop = (row <= 2);
    BOOL isBottom = (row >= rows - 1);

    CGFloat width = cell.bounds.size.width - SF_CARD_INSET * 2;
    if (width < 1) width = cell.bounds.size.width;
    card.frame = CGRectMake(SF_CARD_INSET, isTop ? 0.0 : -1.0,
                            width, cell.bounds.size.height + (isTop ? 0.0 : 1.0));
    card.layer.cornerRadius = 14.0;
    if (isTop && isBottom) {
        card.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner |
                                   kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    } else if (isTop) {
        card.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    } else if (isBottom) {
        card.layer.maskedCorners = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    } else {
        card.layer.maskedCorners = 0;
    }
    (void)accent;

    UIView *separator = [card viewWithTag:kSFSeparatorTag];
    separator.hidden = isBottom;
    separator.frame = CGRectMake(SF_CARD_INNER + SF_ICON_SIZE + SF_ICON_TEXT_GAP,
                                 card.bounds.size.height - 0.5,
                                 MAX(0, card.bounds.size.width - SF_CARD_INNER * 2 - SF_ICON_SIZE - SF_ICON_TEXT_GAP),
                                 0.5);
}
