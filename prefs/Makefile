TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = SplitFloatPrefs

SplitFloatPrefs_FILES = SFRootListController.m SFTheme.m SFModularCell.m \
	../Shield/MuziAuthShield.m ../Shield/DXShieldCrypto.m ../Shield/DXTweakGuard.m \
	../Shield/ed25519/add_scalar.c ../Shield/ed25519/fe.c ../Shield/ed25519/ge.c \
	../Shield/ed25519/key_exchange.c ../Shield/ed25519/keypair.c ../Shield/ed25519/sc.c \
	../Shield/ed25519/seed.c ../Shield/ed25519/sha512.c ../Shield/ed25519/sign.c \
	../Shield/ed25519/verify.c
SplitFloatPrefs_INSTALL_PATH = /Library/PreferenceBundles
SplitFloatPrefs_FRAMEWORKS = UIKit Foundation Security
SplitFloatPrefs_CFLAGS = -fobjc-arc -w -I.. -I../src -I../Shield -I../Shield/ed25519
SplitFloatPrefs_LDFLAGS = -undefined dynamic_lookup

ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
SplitFloatPrefs_LIBRARIES += roothide
SplitFloatPrefs_CFLAGS += -DROOTHIDE_BUILD
endif

include $(THEOS_MAKE_PATH)/bundle.mk
