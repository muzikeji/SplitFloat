TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = SplitFloatPrefs

SplitFloatPrefs_FILES = SFRootListController.m SFTheme.m SFModularCell.m
SplitFloatPrefs_INSTALL_PATH = /Library/PreferenceBundles
SplitFloatPrefs_FRAMEWORKS = UIKit Foundation
SplitFloatPrefs_CFLAGS = -fobjc-arc -w -I.. -I../src
SplitFloatPrefs_LDFLAGS = -undefined dynamic_lookup

ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
SplitFloatPrefs_LIBRARIES += roothide
SplitFloatPrefs_CFLAGS += -DROOTHIDE_BUILD
endif

include $(THEOS_MAKE_PATH)/bundle.mk
