include $(THEOS)/makefiles/common.mk

TOOL_NAME = okctl
okctl_FILES = main.m compat.m
okctl_CFLAGS = -fobjc-arc -I../../.deps/xnu   # net/route.h (scripts/fetch-deps.sh)
okctl_FRAMEWORKS = Foundation MobileCoreServices IOKit SystemConfiguration
okctl_PRIVATE_FRAMEWORKS = MobileContainerManager
okctl_CODESIGN_FLAGS = -Sentitlements.plist -Icom.okasi.okctl
okctl_INSTALL_PATH = /usr/libexec

include $(THEOS_MAKE_PATH)/tool.mk
