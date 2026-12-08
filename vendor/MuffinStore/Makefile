# Vendored from mineek/MuffinStore (GPL-3.0), built as part of OkasiKit.
# Changes: bundle identifier com.okasi.okasikit.muffinstore, installed as a
# jailbreak app instead of an .ipa.
include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = MuffinStore

MuffinStore_FILES = $(wildcard *.m)
MuffinStore_FRAMEWORKS = UIKit CoreGraphics CoreServices SystemConfiguration
MuffinStore_PRIVATE_FRAMEWORKS = Preferences StoreKitUI
MuffinStore_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-unused-variable
MuffinStore_CODESIGN_FLAGS = -Sentitlements.plist

include $(THEOS_MAKE_PATH)/application.mk
