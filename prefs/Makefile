include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = SplitFloatPrefs

SplitFloatPrefs_FILES = SFRootListController.m
SplitFloatPrefs_INSTALL_PATH = /Library/PreferenceBundles
SplitFloatPrefs_FRAMEWORKS = UIKit Foundation
SplitFloatPrefs_CFLAGS = -fobjc-arc -Wall
# Preferences.framework 不在公开 SDK 里，Settings 进程运行时已加载它，
# 用动态查找避免链接期找不到 framework
SplitFloatPrefs_LDFLAGS = -undefined dynamic_lookup

include $(THEOS_MAKE_PATH)/bundle.mk
