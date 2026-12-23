TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = SplitFloatPrefs

# 只有一个类，全部使用 Preferences 自带 cell（不再编译 SFTheme / SFModularCell）
SplitFloatPrefs_FILES = SFRootListController.m
SplitFloatPrefs_INSTALL_PATH = /Library/PreferenceBundles
SplitFloatPrefs_FRAMEWORKS = UIKit Foundation
SplitFloatPrefs_CFLAGS = -fobjc-arc -w -I.. -I../src
SplitFloatPrefs_LDFLAGS = -undefined dynamic_lookup

ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
# 不再链接 libroothide（改为运行时 dlsym，见 SFRootListController.m）
SplitFloatPrefs_CFLAGS += -DROOTHIDE_BUILD
endif

include $(THEOS_MAKE_PATH)/bundle.mk
