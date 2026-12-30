# OkasiKit - see README.md. Build with scripts/build.sh (it also builds the
# vendored AntiDarkSword and merges it into this package).
TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME = rootless
INSTALL_TARGET_PROCESSES = SpringBoard
export TARGET ARCHS THEOS_PACKAGE_SCHEME

include $(THEOS)/makefiles/common.mk

SUBPROJECTS = Tweaks/OKSystem Tweaks/OKContainers Tweaks/OKApp Tweaks/OKIdentity Tweaks/OKExtensions Tweaks/OKPatches Tweaks/OKSounds Prefs Tools/okctl Tools/dashboard Tools/relay Tools/ios6 Tools/emoji Tools/hotspot Tools/launcher
include $(THEOS_MAKE_PATH)/aggregate.mk

HS := vendor/hotspot-vpn-keepalive/phone
ADS_STAGE := .build/ads-stage
# In the rootless scheme THEOS_STAGING_DIR already ends in /var/jb.
JB := $(THEOS_STAGING_DIR)

before-all::
	$(ECHO_NOTHING)bash scripts/fetch-deps.sh$(ECHO_END)
	$(ECHO_NOTHING)bash scripts/build-tailscale.sh$(ECHO_END)
	$(ECHO_NOTHING)bash scripts/build-tunnel.sh$(ECHO_END)
	$(ECHO_NOTHING)bash scripts/build-oui.sh$(ECHO_END)
	$(ECHO_NOTHING)python3 -I Tools/compat/build.py .build/compat$(ECHO_END)

internal-stage::
	$(ECHO_NOTHING)mkdir -p $(JB)/usr/local/bin$(ECHO_END)
	$(ECHO_NOTHING)for f in hotspot keepawake socksd hshold; do install -m 755 $(HS)/$$f.py $(JB)/usr/local/bin/$$f.py; done$(ECHO_END)
	$(ECHO_NOTHING)install -m 755 $(HS)/pftun/pftun-vpnid $(JB)/usr/local/bin/pftun-vpnid$(ECHO_END)
	$(ECHO_NOTHING)install -m 755 .build/tailscale/tailscaled $(JB)/usr/local/bin/tailscaled$(ECHO_END)
	$(ECHO_NOTHING)ln -sf tailscaled $(JB)/usr/local/bin/tailscale$(ECHO_END)
	$(ECHO_NOTHING)install -d $(JB)/usr/libexec $(JB)/usr/share/okasikit$(ECHO_END)
	$(ECHO_NOTHING)install -m 755 Tools/identify/okasikit-identify $(JB)/usr/libexec/okasikit-identify$(ECHO_END)
	$(ECHO_NOTHING)install -m 755 .build/tunnel/okasikit-tunnel $(JB)/usr/libexec/okasikit-tunnel$(ECHO_END)
	$(ECHO_NOTHING)install -m 644 .build/oui.txt $(JB)/usr/share/okasikit/oui.txt$(ECHO_END)
	$(ECHO_NOTHING)install -m 644 Tweaks/OKSystem/Resources/unlock.caf $(JB)/usr/share/okasikit/unlock.caf$(ECHO_END)
	$(ECHO_NOTHING)install -m 644 Tweaks/OKSystem/Resources/classic.plist $(JB)/usr/share/okasikit/classic.plist$(ECHO_END)
	$(ECHO_NOTHING)install -d $(JB)/usr/share/okasikit/dashboard && install -m 644 Tools/dashboard/web/* $(JB)/usr/share/okasikit/dashboard/$(ECHO_END)
	$(ECHO_NOTHING)install -d $(JB)/usr/lib/okasikit$(ECHO_END)
	$(ECHO_NOTHING)install -m 755 .build/compat/OKCompat16.dylib $(JB)/usr/lib/okasikit/OKCompat16.dylib$(ECHO_END)
	$(ECHO_NOTHING)install -m 644 .build/compat/OKCompat16.syms $(JB)/usr/lib/okasikit/OKCompat16.syms$(ECHO_END)
	$(ECHO_NOTHING)while read f; do install -d $(JB)/usr/lib/okasikit/new/$$(dirname $$f) && ln -sf /var/jb/usr/lib/okasikit/OKCompat16.dylib $(JB)/usr/lib/okasikit/new/$$f; done < .build/compat/newlibs.txt$(ECHO_END)
	$(ECHO_NOTHING)if [ -d $(ADS_STAGE) ]; then rsync -a $(ADS_STAGE)/var/jb/ $(JB)/ \
		&& rm -f $(JB)/Library/PreferenceLoader/Preferences/AntiDarkSword.plist \
		&& cd $(JB)/Library/PreferenceBundles/AntiDarkSwordPrefs.bundle && rm -f *.png; else echo "AntiDarkSword stage missing: run scripts/build.sh" >&2; exit 1; fi$(ECHO_END)
