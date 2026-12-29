include $(THEOS)/makefiles/common.mk

# Not a tweak that ElleKit loads: OKPatches does, in the apps that have containers.
LIBRARY_NAME = OKIdentity
OKIdentity_FILES = Tweak.x Keychain.m Lock.m
OKIdentity_CFLAGS = -fobjc-arc -fvisibility=hidden
OKIdentity_FRAMEWORKS = Foundation Security
OKIdentity_LIBRARIES = substrate
OKIdentity_INSTALL_PATH = /usr/lib/okasikit

include $(THEOS_MAKE_PATH)/library.mk
