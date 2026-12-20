//
//  SFSettingsFile.h
//  设置存储：写普通 plist 文件，tweak 与设置面板（Settings.app）共用同一份。
//  在 roothide 下 CFPreferences 的域在 Settings 进程和 SpringBoard 里可能指向不同沙盒，
//  这也是之前「设置里改了但插件不认」的原因；直接落文件双方都能读到。
//

#ifndef SF_SETTINGS_FILE_H
#define SF_SETTINGS_FILE_H

#import <Foundation/Foundation.h>

#if __has_include(<roothide.h>)
#import <roothide.h>
#else
static inline NSString *jbroot(NSString *path) { return path; }
#endif

#define SF_SETTINGS_FILE jbroot(@"/var/mobile/Library/Preferences/com.muzikeji.splitfloat.prefs.plist")
#define SF_SETTINGS_NOTIFY "com.muzikeji.splitfloat.prefschanged"

#endif
