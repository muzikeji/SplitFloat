TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = MuziSplitCam

MuziSplitCam_FILES = MuziSplitCam.xm
MuziSplitCam_CFLAGS = -fobjc-arc -Wall
MuziSplitCam_FRAMEWORKS = UIKit Foundation AVFoundation CoreFoundation

include $(THEOS_MAKE_PATH)/tweak.mk
