include $(THEOS)/makefiles/common.mk

TWEAK_NAME = OKPatches
BROTLI := ../../vendor/brotli/c
OKPatches_FILES = Tweak.x Emoji.x Brotli.c $(wildcard $(BROTLI)/common/*.c) $(wildcard $(BROTLI)/dec/*.c)
OKPatches_CFLAGS = -fobjc-arc -fvisibility=hidden -I$(BROTLI)/include
OKPatches_LIBRARIES = compression z

include $(THEOS_MAKE_PATH)/tweak.mk
