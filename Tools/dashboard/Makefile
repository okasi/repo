include $(THEOS)/makefiles/common.mk

TOOL_NAME = okasikit-dashboard
okasikit-dashboard_FILES = main.m screen.m
okasikit-dashboard_CFLAGS = -fobjc-arc
okasikit-dashboard_FRAMEWORKS = Foundation CoreGraphics ImageIO IOSurface
okasikit-dashboard_CODESIGN_FLAGS = -Sentitlements.plist -Icom.okasi.okasikit.dashboard
okasikit-dashboard_INSTALL_PATH = /usr/libexec

include $(THEOS_MAKE_PATH)/tool.mk
