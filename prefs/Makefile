include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = SplitFloatPrefs

# 纯 plist 设置：不编译二进制，Settings 用系统 PSListController 直接渲染 Root.plist，
# 少一个「bundle 加载失败导致条目消失」的失败点。
SplitFloatPrefs_INSTALL_PATH = /Library/PreferenceBundles

include $(THEOS_MAKE_PATH)/bundle.mk
