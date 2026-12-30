include $(THEOS)/makefiles/common.mk

TOOL_NAME = okasikit-dashboard
okasikit-dashboard_FILES = main.m screen.m control.m video.m
okasikit-dashboard_CFLAGS = -fobjc-arc
okasikit-dashboard_FRAMEWORKS = Foundation CoreGraphics ImageIO IOSurface IOKit QuartzCore CoreMedia CoreVideo VideoToolbox
okasikit-dashboard_CODESIGN_FLAGS = -Sentitlements.plist -Icom.okasi.okasikit.dashboard
okasikit-dashboard_INSTALL_PATH = /usr/libexec

include $(THEOS_MAKE_PATH)/tool.mk
