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

# MuziAuthShield 授权 SDK（Ed25519 验签 + 7 天 token 自动续期 + 多进程共享存储）
SHIELD_FILES = Shield/MuziAuthShield.m Shield/DXShieldCrypto.m Shield/DXTweakGuard.m \
	Shield/ed25519/add_scalar.c Shield/ed25519/fe.c Shield/ed25519/ge.c \
	Shield/ed25519/key_exchange.c Shield/ed25519/keypair.c Shield/ed25519/sc.c \
	Shield/ed25519/seed.c Shield/ed25519/sha512.c Shield/ed25519/sign.c \
	Shield/ed25519/verify.c
SHIELD_CFLAGS = -IShield -IShield/ed25519

SplitFloat_FILES = Tweak.xm \
	src/SFUtil.m \
	src/SFPreferences.m \
	src/SFWindowManager.m \
	src/SFFloatingWindow.m \
	src/SFMinimizedIconWindow.m \
	src/SFEdgeHandleWindow.m \
	src/SFExternalLayerWindow.m \
	src/SFSceneRegistry.m \
	src/SFSceneHost.m \
	src/SFAppInfo.m \
	src/SFAppListProvider.m \
	src/SFAppPickerViewController.m \
	src/SFSettingsViewController.m \
	src/SFDiagnostics.m \
	src/SFDiagnosticsViewController.m \
	$(SHIELD_FILES)

SplitFloat_CFLAGS = -fobjc-arc -Isrc -Wall -w $(SHIELD_CFLAGS) -DSF_SHIELD_OWNER=1
SplitFloat_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore Security SystemConfiguration
# 所有私有符号（FBScene、SBSLaunchApplicationWithIdentifier、MSHookMessageEx）都运行时解析，
# 这样不依赖私有 .tbd，也不会因为 SDK 版本缺 framework 而链接失败
SplitFloat_LDFLAGS = -undefined dynamic_lookup


SUBPROJECTS += prefs cam camd

include $(THEOS_MAKE_PATH)/tweak.mk
include $(THEOS_MAKE_PATH)/aggregate.mk

after-install::
	install.exec "killall -9 SpringBoard"
