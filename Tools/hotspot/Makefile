# Builds the native parts of ios-hotspot-vpn-keepalive (vendored, MIT).
# Needs the XNU headers from scripts/fetch-deps.sh.
include $(THEOS)/makefiles/common.mk

HS = ../../vendor/hotspot-vpn-keepalive/phone
XNU := $(abspath ../../.deps/xnu)

TOOL_NAME = pftun misctl hsguard hsdevices

pftun_FILES = $(HS)/pftun/pftun.c
pftun_CFLAGS = -I$(XNU) -DPRIVATE -D__APPLE_API_PRIVATE -Wno-everything
pftun_INSTALL_PATH = /usr/local/bin

misctl_FILES = $(HS)/tools/misctl.c
misctl_CFLAGS = -Wno-everything
misctl_CODESIGN_FLAGS = -S$(HS)/tools/misctl.xml
misctl_INSTALL_PATH = /usr/local/bin

hsguard_FILES = hsguard.c
hsguard_CFLAGS = -Wno-everything
hsguard_FRAMEWORKS = CoreFoundation SystemConfiguration IOKit
hsguard_CODESIGN_FLAGS = -Shsguard.xml
hsguard_INSTALL_PATH = /usr/local/bin

hsdevices_FILES = hsdevices.m clients.m
hsdevices_CFLAGS = -fobjc-arc -I$(XNU) -DPRIVATE -D__APPLE_API_PRIVATE -Wno-macro-redefined -Wno-typedef-redefinition
hsdevices_FRAMEWORKS = Foundation SystemConfiguration
hsdevices_CODESIGN_FLAGS = -Shsdevices.xml
hsdevices_INSTALL_PATH = /usr/local/bin

include $(THEOS_MAKE_PATH)/tool.mk
