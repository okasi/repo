include $(THEOS)/makefiles/common.mk

TOOL_NAME = okasikit-emoji
okasikit-emoji_FILES = main.m
okasikit-emoji_CFLAGS = -fobjc-arc
okasikit-emoji_FRAMEWORKS = Foundation CoreGraphics CoreText ImageIO
okasikit-emoji_LIBRARIES = z compression
okasikit-emoji_CODESIGN_FLAGS = -Sentitlements.plist -Icom.okasi.okasikit.emoji
okasikit-emoji_INSTALL_PATH = /usr/libexec

include $(THEOS_MAKE_PATH)/tool.mk
