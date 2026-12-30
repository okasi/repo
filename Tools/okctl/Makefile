include $(THEOS)/makefiles/common.mk

TOOL_NAME = okctl
okctl_FILES = main.m compat.m starts.m dns.m history.m net.m devices.m ../hotspot/clients.m
okctl_CFLAGS = -fobjc-arc -I../../.deps/xnu   # net/route.h (scripts/fetch-deps.sh)
okctl_FRAMEWORKS = Foundation MobileCoreServices IOKit SystemConfiguration Security
okctl_LIBRARIES = sqlite3 z
okctl_PRIVATE_FRAMEWORKS = MobileContainerManager
okctl_CODESIGN_FLAGS = -Sentitlements.plist -Icom.okasi.okctl
okctl_INSTALL_PATH = /usr/libexec

include $(THEOS_MAKE_PATH)/tool.mk
