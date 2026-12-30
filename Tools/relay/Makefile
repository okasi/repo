include $(THEOS)/makefiles/common.mk

TOOL_NAME = okasikit-relay
okasikit-relay_FILES = main.m
okasikit-relay_CFLAGS = -fobjc-arc
okasikit-relay_FRAMEWORKS = Foundation Network IOKit
okasikit-relay_CODESIGN_FLAGS = -Sentitlements.plist -Icom.okasi.okasikit.relay
okasikit-relay_INSTALL_PATH = /usr/libexec

include $(THEOS_MAKE_PATH)/tool.mk
