# SplitFloat —— iOS 16/17 悬浮窗（小窗）越狱插件
# 目标环境：Dopamine（roothide 版）iOS 15.0 ~ 16.x/17.x
#
# 编译：
#   export THEOS=/opt/theos
#   make package FINALPACKAGE=1
# 安装到设备：
#   export THEOS_DEVICE_IP=<设备局域网 IP>
#   make package install

export ARCHS = arm64 arm64e
export TARGET = iphone:clang:latest:15.0
export THEOS_PACKAGE_SCHEME = roothide

INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = SplitFloat

SplitFloat_FILES = Tweak.xm \
	src/SFUtil.m \
	src/SFPreferences.m \
	src/SFWindowManager.m \
	src/SFFloatingWindow.m \
	src/SFEdgeHandleWindow.m \
	src/SFExternalLayerWindow.m \
	src/SFSceneRegistry.m \
	src/SFSceneHost.m \
	src/SFAppInfo.m \
	src/SFAppListProvider.m \
	src/SFAppPickerViewController.m \
	src/SFSettingsViewController.m \
	src/SFDiagnostics.m \
	src/SFDiagnosticsViewController.m

SplitFloat_CFLAGS = -fobjc-arc -Isrc -Wall
SplitFloat_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore
# 所有私有符号（FBScene、SBSLaunchApplicationWithIdentifier、MSHookMessageEx）都运行时解析，
# 这样不依赖私有 .tbd，也不会因为 SDK 版本缺 framework 而链接失败
SplitFloat_LDFLAGS = -undefined dynamic_lookup

# roothide 下用 libroothide 的 jbroot() 定位设置文件，保证 Settings 面板与 SpringBoard 读写同一份
ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
SplitFloat_LIBRARIES += roothide
SplitFloat_CFLAGS += -DROOTHIDE_BUILD
endif

SUBPROJECTS += prefs

include $(THEOS_MAKE_PATH)/tweak.mk
include $(THEOS_MAKE_PATH)/aggregate.mk

after-install::
	install.exec "killall -9 SpringBoard"
