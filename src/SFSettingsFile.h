//
//  SFSettingsFile.h
//  设置存储：一份普通 plist。设置面板（Settings.app）写，插件读。
//
//  roothide 下 jbroot 是随机路径（/var/containers/Bundle/Application/.jbroot-XXXX），
//  Settings 进程里用了 jbroot() 展开，SpringBoard 这边不能假定路径一致，
//  所以这里在运行时枚举候选路径，挑最新的那份用。
//

#ifndef SF_SETTINGS_FILE_H
#define SF_SETTINGS_FILE_H

#import <Foundation/Foundation.h>

// 只有设置 bundle（链接了 libroothide）在 roothide 下才展开 jbroot 前缀；
// 插件本体不链接 roothide，避免 dyld 找不到符号导致整个 tweak 不加载。
#ifdef ROOTHIDE_BUILD
#import <roothide.h>
#else
static inline NSString *jbroot(NSString *path) { return path; }
#endif

#define SF_SETTINGS_RELATIVE @"/var/mobile/Library/Preferences/com.muzikeji.splitfloat.prefs.plist"
#define SF_SETTINGS_NOTIFY "com.muzikeji.splitfloat.prefschanged"

/// 所有可能存放设置文件的路径（普通路径 + 每个 .jbroot-* 下的同一路径）
NSArray<NSString *> *SFAllSettingsPaths(void);
/// 实际读取/写入用的路径：已存在且最新的那份；都不存在时用普通路径
NSString *SFResolvedSettingsPath(void);
void SFWriteSettingsToAllPaths(NSDictionary *settings);

#endif
