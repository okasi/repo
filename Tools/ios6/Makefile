include $(THEOS)/makefiles/common.mk

TOOL_NAME = okasikit-ios6
okasikit-ios6_FILES = main.m
okasikit-ios6_CFLAGS = -fobjc-arc
okasikit-ios6_FRAMEWORKS = Foundation CoreGraphics ImageIO
okasikit-ios6_LIBRARIES = z
okasikit-ios6_CODESIGN_FLAGS = -Sentitlements.plist -Icom.okasi.okasikit.ios6
okasikit-ios6_INSTALL_PATH = /usr/libexec

include $(THEOS_MAKE_PATH)/tool.mk
