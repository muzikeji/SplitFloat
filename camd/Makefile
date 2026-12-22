TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = MuziSplitCamd

MuziSplitCamd_FILES = MuziSplitCamd.m MuziSplitURL.m
MuziSplitCamd_CFLAGS = -fobjc-arc -Wall
MuziSplitCamd_FRAMEWORKS = Foundation CoreFoundation

include $(THEOS_MAKE_PATH)/tweak.mk
