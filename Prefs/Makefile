include $(THEOS)/makefiles/common.mk

OK_VERSION := $(shell sed -n 's/^Version: //p' ../control)

BUNDLE_NAME = OkasiKitPrefs
OkasiKitPrefs_FILES = OKUI.m OKHeroView.m OKRootListController.m
OkasiKitPrefs_FRAMEWORKS = UIKit QuartzCore CoreGraphics
OkasiKitPrefs_PRIVATE_FRAMEWORKS = Preferences
OkasiKitPrefs_INSTALL_PATH = /Library/PreferenceBundles
OkasiKitPrefs_CFLAGS = -fobjc-arc -DOK_VERSION='"$(OK_VERSION)"'

include $(THEOS_MAKE_PATH)/bundle.mk
