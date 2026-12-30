// Share Private Relay: what the pane, okctl, hsdevices and the proxy (Tools/relay) agree on.
#pragma once
#import "OKDash.h"

#define OK_RELAY_PORT 8485
#define OK_RELAY_PASSWORD_PATH "/var/mobile/Library/Preferences/com.okasi.okasikit.relay"
// Written by the proxy: "available", whether iOS would send its connections through Private Relay now.
#define OK_RELAY_PATH @"/var/jb/var/mobile/Library/OkasiKit/relay.plist"

// How to connect, for the pane and the dashboard: sections with a title, text, "rows" (label, value) and "code".
// {host} is where the device reaches this iPhone.
static inline NSArray<NSDictionary *> *OKRelayGuide(void) {
    return @[
        @{ @"title": @"Connection Details", @"rows": @[ @[ @"Server", @"{host}" ], @[ @"Port", @"8485" ], @[ @"User Name", @"me" ], @[ @"Password", @"The one you chose" ] ],
           @"text": @"The same port takes SOCKS5 and HTTP. Any user name works. Private Relay has to be on: Settings → your name → iCloud → Private Relay (needs iCloud+)." },
        @{ @"title": @"Reaching This iPhone", @"code": @[ @"brew install libusbmuxd", @"iproxy 8485:8485" ],
           @"text": @"Same Wi-Fi, or this iPhone’s hotspot: turn on Also on Local Network.\n\nTailscale: turn it on on both devices and use this iPhone’s Tailscale address. It works from anywhere, and is encrypted.\n\nUSB cable to a Mac: run these two commands, leave the second one open, and use 127.0.0.1 as the server." },
        @{ @"title": @"iPhone or iPad", @"text": @"Settings → Wi-Fi → ⓘ next to the network → Configure Proxy → Manual. Enter the server and port, turn on Authentication, and enter the user name and password. It counts for this Wi-Fi network only." },
        @{ @"title": @"Mac", @"text": @"System Settings → Wi-Fi → Details… next to the network → Proxies. Turn on both Web proxy (HTTP) and Secure web proxy (HTTPS), and enter the server, port, user name and password for each. Safari, Chrome and most apps follow this." },
        @{ @"title": @"Windows", @"text": @"Settings → Network & internet → Proxy → Manual proxy setup → Set up. Enter the server and port. The browser asks for the user name and password." },
        @{ @"title": @"Android", @"text": @"Settings → Wi-Fi → the network → Edit → Advanced options → Proxy → Manual. Enter the server and port. The browser asks for the user name and password; many other apps don’t use the proxy." },
        @{ @"title": @"Firefox Only", @"text": @"Settings → Network Settings → Manual proxy configuration. Enter the server and port under HTTP Proxy and tick “Also use this proxy for HTTPS”. Leave SOCKS empty: Firefox can’t send a password there." },
        @{ @"title": @"Terminal", @"code": @[ @"curl -x socks5h://me:PASSWORD@{host}:8485 https://example.com", @"export ALL_PROXY=socks5h://me:PASSWORD@{host}:8485" ],
           @"text": @"The first is for one request. The second counts for curl, git and many other tools until you close the window. Use socks5h, not socks5, so names are looked up through the relay too." },
        @{ @"title": @"Check That It Works", @"code": @[ @"https://www.cloudflare.com/cdn-cgi/trace" ],
           @"text": @"Open this address with and without the proxy. The line that starts with ip= should be different." },
        @{ @"title": @"If It Doesn’t Work", @"text": @"“Not Available”: turn on Private Relay in iCloud settings, turn off any VPN on this iPhone, and check that the network or country allows Private Relay.\n\nNo connection at all: both devices have to be on the same network, and guest networks often keep devices apart. Use Tailscale or USB instead.\n\nWrong password: after five wrong ones, that device has to wait 30 seconds, then longer each time." },
        @{ @"title": @"Good to Know", @"text": @"Only web and other TCP traffic goes through. Apps that ignore proxy settings still connect directly.\n\nApple’s terms don’t allow automated access to iCloud services, and the relay is tied to your Apple Account. Heavy use or scraping can cost you access." },
    ];
}
