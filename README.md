<p align="center"><img src="docs/wordmark.png" width="420" alt="&gt;okasi_kit"></p>

**OkasiKit** is one rootless jailbreak package with one Settings pane: exploit protection, Personal Hotspot keep-alive and VPN sharing, Tailscale, newer-iOS App Store apps, per-app containers, icon themes, battery control and more. iOS 15–18, Dopamine and palera1n, `arm64` and `arm64e`, GPL-3.0.

[Install](#install) · [Compatibility](#compatibility) · [Features in detail](#features-in-detail) · [`okctl`](#okctl) · [Building](#building)

An **OkasiKit** icon on the Home Screen opens the pane directly (long-press → Remove App → Remove from Home Screen to hide it; it stays in the App Library).

| Area | What it does | Based on |
| --- | --- | --- |
| Security | WebKit / iMessage exploit mitigation | Vendored, see [License](#license) |
| Personal Hotspot | Keeps the hotspot and phone awake, keeps locked iPhone/iPad clients connected, shares the phone's VPN with hotspot clients; per device: data use, speed and data limits, blocking, VPN | [ios-hotspot-vpn-keepalive](https://github.com/maliv2/ios-hotspot-vpn-keepalive) (vendored) |
| Remote Access | Runs Tailscale on the phone, logged in from the pane; devices on the hotspot become reachable from the tailnet | [Tailscale](https://github.com/tailscale/tailscale) 1.106.7 (BSD-3-Clause, built from source) |
| Software Update | Hides the update badge on Settings, stops the OTA update daemons | — |
| Performance | Optionally stops background diagnostics and indexing services, Siri completely, and the services of features you don't use; opens apps that aren't in memory faster; adds Close All to the app switcher; stops the Apple Watch service that restarts all day without the Watch app | service list from [iOS-Performance-Tweaks](https://github.com/flylarb/iOS-Performance-Tweaks) |
| Newer-iOS apps | Download any version of an app from its App Store page, report a newer iOS on purchases, let apps that need a newer iOS install and start (iOS 16) | own implementation, ideas from [MuffinStore](https://github.com/mineek/MuffinStore) and [appstoretroller](https://github.com/mineek/appstoretroller) |
| Containers | Several separate copies of an app's data, each with its own Home Screen icon; each can be locked, temporary, look like another iPhone, or have its own VPN or proxy | inspired by Crane (independent implementation) |
| Keep Running | Chosen apps never suspend, even with the phone locked | own implementation of the idea behind Immortalizer |
| Animations | Faster SpringBoard and in-app animations, skip the unlock icon fly-in, calm editing jiggle, old-TV lock animation, iOS 26-style button pop-outs, and iOS 6's Home Screen, status bar, popups, animations, keyboard and sounds | own implementations of the ideas behind Speedster, TVLock and PopOutButtons |
| Themes | Anemone / SnowBoard icon themes (IconBundles) on the Home Screen, dock, folders, App Library and app switcher, applied live; one theme at a time. **iOS 6** is built in | own Anemone-compatible engine (Anemone itself is closed source and rootful-only) |
| Notifications | Banners and Lock Screen notifications tinted with their app's icon colour | own implementation of the idea behind Velvet |
| Lock Screen | The iOS 6 Lock Screen with slide to unlock, or skip the Lock Screen: waking goes straight to the Home Screen (passcode still required when set) | own implementation |
| Control Center | Wi-Fi / Bluetooth buttons turn the radio fully off instead of "until tomorrow" | own implementation of the idea behind RealCC |
| Web dashboard | Battery history, hotspot devices, Private DNS, settings, logs and, if you allow it, the live screen in a web browser, over Tailscale; with Remote Control also touching, typing and an AI assistant | `okasikit-dashboard`, a small server in this repo |
| Private Relay sharing | Other devices browse through the phone's iCloud Private Relay, with SOCKS5 or as an HTTP proxy | `okasikit-relay`, a small proxy in this repo |
| Private DNS | Encrypted DNS for the whole phone with ad, tracker and malware blocking: AdGuard, Control D, Cloudflare Security, CleanBrowsing, AliDNS or your own | iOS's own DNS settings, set by `okctl` |
| Battery | History of level, temperature, power and capacity; pause charging at a chosen level; never let iOS pause charging (wired or Qi); MagSafe charging ring on any charger; turn off the charging chime | own implementations of the ideas behind ChargeLimiter and MagSafe Enabler |
| Clean Up | Clear app caches, crash logs, downloaded packages and old temporary files | own implementation of the idea behind iCleaner |
| Security Fixes | Fixes for iOS bugs Apple hasn't patched for this iOS: Brotli decoding in every app, TLS certificate check, backups opening iMessage attachments, font drawing, XSLT in web pages, notification text kept after it is gone | [Brotli](https://github.com/google/brotli) 1.2.1 (MIT, vendored); the last two follow the ideas of iCrazeiOS's BoringSSLCertFix and MobileBackupFix |
| Recommended | Links to Solid Glass and PoomSmart's SFSymbols in Sileo (they can't be bundled) | — |

### Compatibility

| | Status |
| --- | --- |
| iOS 16 (Dopamine 2, rootless) | Tested end to end on an iPhone 8, iOS 16.7.15 |
| iOS 18 (palera1n rootless, A9–A11 iPads) | Every hooked class, selector and type encoding checked against iPadOS 18.7.12 (22H390); not run on a device |
| iOS 15 / 17 rootless | Expected to work, not tested |

Each hook is installed only when its method exists with the expected types, so on an iOS version that changed something, that one feature stays off (and logs `skip …`) instead of crashing the process. iOS 18 notes:

- Settings is SwiftUI on iOS 18. The update badge is removed through SoftwareUpdateServices / CoreFollowUp, which iOS 15–18 share, rather than the old Settings controllers.
- containermanagerd builds container identities differently on iOS 18; OkasiKit uses whichever API is present.

## Install

Add the repo in Sileo or Zebra:

```
https://okasi.github.io/repo/
```

and install **OkasiKit**. It replaces a standalone install of the exploit protection it includes automatically. If you set up ios-hotspot-vpn-keepalive by hand before, OkasiKit takes over its daemons (`com.mali.*` are removed, `com.okasi.okasikit.*` replace them).

Everything is in one pane, **Settings → OkasiKit**: a header showing what's on, then a page per area (Security has the exploit protection and the security fixes). Pages can be opened directly with `prefs:root=OkasiKit&path=<page>`, where the page is `security`, `dns`, `hotspot`, `remote`, `update`, `appstore`, `containers`, `keeprunning`, `animations`, `themes`, `lockscreen`, `notifications`, `controlcenter`, `battery`, `performance`, `cleanup` or `extras`.

![OkasiKit settings](docs/screenshots/root.jpg) ![OkasiKit sections](docs/screenshots/list.jpg)

## Features in detail

### Personal Hotspot

Same behaviour as ios-hotspot-vpn-keepalive (see its README for how it works and its limitations). The switches start and stop the daemons immediately:

- **Keep Hotspot Awake** runs `keepawake`, and `hshold` while the hotspot is on (locked clients must be Wi‑Fi‑sync paired with a computer). On a charger it keeps the phone awake only while you want the hotspot on, also while sharing is being restarted; with the hotspot off the phone sleeps. (Without Keep Sharing On there's no record of what you want, and it stays awake on every charger.)
- While the hotspot is off, the helpers here rest: a new address on an interface, misd's state and the switches wake them, and they look for themselves only every 30 s.
- **Keep Sharing On** (on by default) runs `hsguard`, a small native daemon that watches misd's hotspot state (dynamic store key `com.apple.MobileInternetSharing`) and wifid's discovery state:
  - if sharing stops without the user turning it off (misd/wifid restart, cellular data context change, carrier check), it asks misd to start it again (`_NETRBClientSetGlobalServiceState`), pausing 5 s doubling to 60 s between attempts;
  - while sharing runs it re-arms discovery every 20 s, and at once when discovery goes off or the last client leaves, so wifid's 90 s idle timer never hides the hotspot (also with the screen locked). If wifid takes the access point down anyway, it starts it again (`WiFiManagerClientSetMISState`);
  - misd's service states are 1023 = on, 1022 = off (misd logs `state ON(1023)->OFF(1022)`); versions before 1.6.11 had them swapped, so the guard never re-armed discovery and could switch the hotspot off;
  - with Keep Hotspot Awake on, it also holds sleep assertions while sharing runs.
  
  Turning the hotspot off in Settings (Allow Others to Join) or Control Center is recorded by hooks in Settings and SpringBoard (`Tweaks/OKSystem/Hotspot.x`) and respected; if something else keeps switching it off right after each restart (3 times in 10 minutes) the guard leaves it off. `hsguard status` prints the current state.
- **Share VPN with Hotspot** runs `pftun`, which routes hotspot clients through the phone's VPN app (any NEPacketTunnel VPN). While the rules are in place clients' IPv6 (other than link-local and multicast) is refused on the hotspot bridge, so it can't leave through cellular around the VPN. Turning it off removes the pf rules at once.
- **Device Controls** (off by default) lists the devices on the hotspot with what each one uses. Tap one to:
  - see its speed now and its data use today and this month (kept for 90 days after it was last here);
  - turn its **Internet** off;
  - set a download and an upload **speed limit**;
  - set a **data limit** per day or month. When it's used up, the device has no internet until the next day or month, and an alert asks if you want to allow more;
  - choose whether it uses the phone's **VPN**: like the others, always or never;
  - give it a name.
- **Ask About New Devices** keeps a device that wasn't here before off the internet until you allow it in the alert, on its page or with `okctl hotspot allow`. Devices that are on the hotspot when you first turn on Device Controls aren't asked about.

  `hsdevices`, a small native daemon, does this with rules in the kernel's packet filter (pf) and its traffic shaper (dummynet), apart from the ones iOS and `pftun` make, and removes them when it's turned off. Good to know:
  - A device is recognised by its Wi-Fi (MAC) address. One that changes its private address shows up as a new device, without the limits you set.
  - A blocked device stays joined to the hotspot. It can't reach the internet, open connections to the phone, or use its DNS and proxy, which would be a way around. iOS has no way to throw a single device off.
  - The addresses are looked up every 2 seconds, so a device that joins or takes another address can get through for that long.
  - A device with several addresses gets the rules for all of them, IPv6 included. A blocked device can still reach the phone itself over link-local IPv6 (`fe80::`), but no farther.
  - Devices that use the VPN get no IPv6, which the VPN wouldn't carry. The others keep it.
  - Traffic between devices on the hotspot isn't counted or limited.
- **SOCKS/HTTP Proxy** additionally runs `socksd` on port 1080 (only useful without VPN sharing). It doesn't connect to the phone's own ports.

Logs: `/var/jb/var/log/hsguard.log`, `hsdevices.log`, `keepawake.log`, `hshold.log`, `pftun.log`.

### Private DNS

Choose a resolver and every app's lookups go to it encrypted, on Wi-Fi and cellular, without a VPN:

| Choice | Blocks | Address |
|---|---|---|
| Automatic | – | the network's own DNS (off) |
| AdGuard DNS | ads, trackers | `https://dns.adguard-dns.com/dns-query` |
| Control D | ads, trackers, malware | `https://freedns.controld.com/p2` |
| Cloudflare Security | malware, phishing | `https://security.cloudflare-dns.com/dns-query` |
| CleanBrowsing Security | malware, phishing | `tls://security-filter-dns.cleanbrowsing.org` |
| AliDNS | – | `https://dns.alidns.com/dns-query` |
| Custom | up to the resolver | an `https://` address (DNS over HTTPS) or a host name (DNS over TLS), e.g. NextDNS |

- It is iOS's own encrypted DNS setting, the one DNS profiles and apps use (**Settings → General → VPN & Device Management → DNS**, listed there as OkasiKit). `okctl dns` saves it through NetworkExtension's `NEConfigurationManager`, as Settings does. iOS keeps it across reboots, also without the jailbreak. If you choose something else there, OkasiKit's setting goes back to Automatic.
- Another app's DNS setting that was on is turned off, and back on when you go back to Automatic or remove OkasiKit.
- The page shows whether names resolve and whether an ad address (`doubleclick.net`) is blocked, looked up the way apps do. iOS doesn't fall back to the network's DNS, so on a network that blocks encrypted DNS nothing loads until you choose Automatic.
- DNS can't block ads served from the same address as the content (YouTube, for example). A connected VPN with its own DNS is used instead.
- iOS speaks DNS over HTTPS and TLS, not QUIC.

### Remote Access

**Tailscale** runs `tailscaled` (`com.okasi.okasikit.tailscaled`), which okctl starts and supervises. Setup happens on the phone: turn it on, tap **Log In…**, and the pane opens Tailscale's login page in Safari. The page then shows the status, the phone's name and Tailscale address, and whether the hotspot network is shared.

- **Name:** the phone joins the tailnet under its own name (Settings → General → About → Name), made into a DNS label (`Okasi's iPhone 8` → `okasis-iphone-8`). okctl checks every 30 s and follows renames.
- **Share Hotspot Network** (on by default) advertises the hotspot's subnet (`bridge100`'s network, normally `172.20.10.0/28`) as a subnet route. Approve it once in the admin console (the pane links there); after that every device on the hotspot is reachable from the tailnet at its `172.20.10.x` address, on any TCP/UDP port. Linux peers need `tailscale up --accept-routes`.
- **Devices on Hotspot** lists what's connected to the hotspot: a name, an icon for what kind of device it is, and its address. Tap one for everything that was found out about it, with Open Web Page (if it has one) and Copy Address. okctl reads the kernel's ARP table for `bridge100` (a device that left stays listed until its entry expires, about 20 minutes). The name comes from bootpd's leases (`/var/db/dhcpd_leases`, the name the device sent with its DHCP request) if there is one.
- **Identifying devices.** Many gadgets send no name, so okctl runs `/var/jb/usr/libexec/okasikit-identify <ip> <mac>` (Python) for each new device, then again when its address changes or after 15 minutes. It asks the device itself, in parallel and within about 10 seconds: Bonjour (unicast mDNS queries for its services and TXT records), NetBIOS, SSDP/UPnP (the device description XML), a scan of common ports, and the title, `Server` header and TLS certificate of any web page. It also looks up the maker of the MAC address and notes private (randomised) addresses. From that it picks a name, a kind (printer, camera, TV, speaker, smart-home, router, computer, cash register, …) and an SF Symbol. Results are kept per MAC address in `hotspot-devices.plist` and forgotten after 30 days. The MAC maker list (`/var/jb/usr/share/okasikit/oui.txt`) is built from Wireshark's `manuf` file, which comes from the IEEE registries, by `scripts/build-oui.sh`.
- **Userspace networking.** `tailscaled` runs with `--tun=userspace-networking`: it connects to hotspot devices with ordinary sockets from the phone (source `172.20.10.1`), so there is no utun and no kernel forwarding, and Share VPN with Hotspot keeps working (its pf rule only catches traffic leaving the hotspot subnet). Connections to the phone's own Tailscale address go to the phone's local ports, e.g. `ssh mobile@<name>`.
- **Memory.** launchd gives `/var/jb` daemons a 6 MB memory limit, so the daemon is started through `okctl exec 200 …`, which raises its own limit and execs `tailscaled`; `GOMEMLIMIT=120MiB` keeps Go's heap well below that.
- **The build.** Tailscale has no iOS command-line build. `scripts/build-tailscale.sh` builds the macOS one from source (CGO off), marks the Mach-O as iOS (`vtool`), points CoreFoundation and Security at their iOS paths and signs it. Because of that, the admin console lists the phone as macOS.
- **Logs.** Uploading logs to Tailscale is off (`--no-logs-no-support`). `/var/jb/var/log/tailscaled.log` is moved to `.old` at 2 MB. okctl logs only login and state changes.
- **Turning it off** stops the daemon; the phone stays in the tailnet as offline. **Log Out** removes it. Removing OkasiKit stops the daemon but leaves the login in `/var/jb/var/lib/tailscale`, so a reinstall reconnects.
- **Web Dashboard** (off by default) serves a page at `http://<Tailscale address>:8484` with battery state and history, hotspot devices (with Device Controls on, also their data use, and Block and Allow), Private DNS, Clean Up and Respring, the switches of the pane, okctl's and the daemons' logs, and recent crashes. The pane lists the addresses that work now; tap one to share it with another device. Over a USB cable it's `http://127.0.0.1:8484` while `iproxy 8484:8484` runs on the computer.
  - It asks for a password you choose on the phone (at least 8 characters). Only a salted PBKDF2 hash is stored, outside `/var/jb` where sandboxed apps can't read it. After five wrong passwords, logging in from that address is locked for 30 s, then longer each time, up to 15 minutes. Changing the password logs every browser out.
  - The server (`com.okasi.okasikit.dashboard`, started by okctl) gives up root before it listens, and by default listens on `127.0.0.1` only, where `tailscaled` delivers connections from the tailnet; Tailscale encrypts them. **Also on Local Network** opens it to Wi-Fi and the hotspot too, over plain HTTP. It never answers on cellular.
  - The dashboard's own settings, and turning off Containers, can only be changed on the phone.
  - It answers only when opened by the phone's address or its Tailscale or local name, so another web page can't reach it through a name of its own.
  - **Screen Viewing** (a separate switch, off by default) shows the screen live at 60 frames a second, as video from the iPhone's own H.264 encoder, to at most two browsers. Nothing is sent while nothing on the screen changes, and on a slow connection the picture gets coarser before it gets slower. A browser that can't play it gets pictures instead, about 15 a second. A red dot at the top of the screen is there for as long as someone watches. What iOS hides from screenshots stays hidden, so password fields and their keyboard look empty.
  - **Remote Control** (a separate switch, off by default, only on the phone; includes Screen Viewing) lets the browser use the phone. Whoever is logged in can then do what you can do holding it.
    - On the live screen: click to tap, hold for a long press, drag, scroll with the wheel, and type with the keyboard while the picture has the focus (paste works too). Letters that need a dead key go through the box below it. Swipes from the edges work: from the bottom for Control Center on phones with a Home button, from the top for notifications. Buttons: Home, Apps (the app switcher), Lock and Delete. Volume isn't there.
    - **What's on the screen** lists the elements accessibility knows (what each is, its name and value), marks them on the picture and taps them. It's the reading order VoiceOver uses, not a nested tree: iOS gives apps' elements that way. Apps that draw everything themselves, like most games, say little or nothing.
    - **AI assistant** offers the same to an assistant in the browser through [WebMCP](https://developer.chrome.com/docs/ai/webmcp): `iphone_read_screen`, `iphone_tap`, `iphone_scroll`, `iphone_drag`, `iphone_type`, `iphone_press_key`, `iphone_press_button`, `iphone_list_apps`, `iphone_open_app`. You turn it on in the page, each time it's opened, and the page lists what the assistant did. Needs Chrome 149 or later with `chrome://flags/#enable-webmcp-testing`, and a page opened as `http://127.0.0.1:8484`, which browsers count as secure: over USB (`iproxy 8484:8484`) or an SSH tunnel (`ssh -L 8484:127.0.0.1:8484 mobile@<phone>`). Tapping, typing and keys are marked as consequential, and the screen's text as untrusted, for the browser to act on; what someone else wrote on the screen can still try to mislead an assistant.
    - For scripts, with the login cookie and an `Origin` header: `GET /api/elements`, `GET /api/apps`, and `POST /api/act` with `{"do":"tap","n":12}`, `{"do":"tap","x":0.5,"y":0.3}`, `{"do":"swipe","x":…,"y":…,"x2":…,"y2":…,"seconds":0.3}`, `{"do":"type","text":"…"}`, `{"do":"key","key":"return"}`, `{"do":"button","button":"home"}` or `{"do":"open","app":"com.apple.Preferences"}`. Positions are 0 to 1 of the screen held upright.
    - Apps answer accessibility only while iOS's setting for that is on, which makes them do more work. The dashboard turns it on at the first reading and back off a minute after the last, when Remote Control is turned off, and after a crash. The red dot also shows while the phone is used, and for that minute. What was typed is never logged.
- **Share Private Relay** (off by default) lets other devices browse through this phone's iCloud Private Relay. It needs iCloud+ with Private Relay turned on. One port, 8485, takes SOCKS5 and HTTP (what the proxy settings of iPhones, Macs, Windows and Android use), with a password you choose and any user name. **How to Connect** in the pane, and the Private Relay card of the web dashboard, have the steps for each kind of device with this phone's address filled in:

  ```sh
  curl -x socks5h://me:PASSWORD@<phone>:8485 https://example.com        # Tailscale, or the same network
  iproxy 8485:8485 & curl -x socks5h://me:PASSWORD@127.0.0.1:8485 …     # over USB
  ```

  - iOS decides per connection, and only Safari's encrypted ones get the relay. The proxy (`okasikit-relay`, started by okctl, runs as mobile) opens each connection in Safari's name through iOS's own networking. It doesn't touch the relay's tokens or protocol.
  - Before it connects, it asks iOS which way the connection would go. Without a relay in it, the connection isn't made, so a website never gets the phone's own address. Addresses on the phone and in private networks are refused too. When Private Relay is off or not available, nothing works, and the pane says so.
  - By default it listens on `127.0.0.1` only, where Tailscale and USB deliver. **Also on Local Network** opens it to Wi-Fi and the hotspot; the password then travels unencrypted. It never answers on cellular. The password is kept like the dashboard's, and five wrong ones lock an address out in the same way. The dashboard has the switches too; choosing the password there takes the dashboard's password again.
  - Pages without encryption (`http://`) get one request per connection, without the proxy's password in it. Chunked uploads to them aren't taken.
  - TCP only: no UDP, so no QUIC. All connections mostly share one exit address, which iOS and Apple choose.
  - Apple's [iCloud terms](https://www.apple.com/legal/internet-services/icloud/en/terms.html) don't allow automated access such as scripts and web crawlers, Apple limits how much one account uses the relay, and it is tied to your Apple Account. Heavy use or scraping can cost you access.
  - While something is transferred, the phone doesn't go to sleep. `/var/jb/var/log/relay.log` has state changes and lockouts, never which sites were opened.
- `tailscale` (the CLI) is in `/var/jb/usr/local/bin`; `okctl tailscale` prints what the pane shows.

### Software Update

- **Hide Update Badge** removes the badge on the Settings icon and the update badge/banner inside Settings. This hides *every* badge on the Settings icon.
- **Block OTA Updates** stops `softwareupdateservicesd`, `softwareupdated` and `OTATaskingAgent` with a non-persistent `launchctl unload`. A reboot (or turning it off) restores them, and OkasiKit stops them again when you re-jailbreak.

### Performance

**Faster App Starts** (on by default): a phone with little memory throws iOS's and the app's code out again between uses, and iOS then reads it back in thousands of small pieces, one after another, while the app waits. The first few times you open an app, `okctl` notes which pieces were read. After that it asks for all of them at once, the moment you tap the icon. An app that is already open isn't affected, nor is one that iOS starts in the background.

- Measured on an iPhone 8 (2 GB), as the time until the app had done 0.6 s of processor work, with other apps opened in between: Duolingo 1.42 to 0.93 s, Gmail 1.09 to 0.82 s, Claude 0.84 to 0.63 s, Amazon 0.91 to 0.80 s, Settings 1.07 to 0.96 s. An app whose code is still in memory starts as fast as before.
- The lists are in `/var/jb/var/mobile/Library/OkasiKit/starts` (10 to 40 KB per app). They hold positions in files, nothing about you. An update of the app or of iOS starts the learning over, and turning the switch off deletes them.

**Trim Background Services** stops the services listed in the pane (hang reporting, analytics, sysdiagnose helper, usage tracking, TV watch list, Spotlight indexing, photo analysis, Siri suggestions, on-device learning). Each one can be left running individually. Nothing is deleted and nothing is disabled persistently. The original script uses `launchctl unload -w`, which keeps services disabled even without the jailbreak; OkasiKit doesn't.

**Turn Off Siri Completely** (off by default, independent of trimming) turns off iOS's own Siri and Dictation settings, hides the keyboard's microphone and stops Siri's eight services, most of which keep running when Siri is only turned off in iOS: `assistantd`, `assistant_service`, `assistant_cdmd`, `corespeechd`, `siriinferenced`, `siriknowledged`, `sirittsd` and `speechmodeltrainingd`.

- Dictation and "Hey Siri" stop working, and so can speech recognition in apps that use Apple's. Apps that recognise speech themselves aren't affected.
- Shortcuts and its automations (`siriactionsd`) and iOS's other speech, such as VoiceOver, Speak Screen and spoken directions (`voiced`), aren't touched. Siri Suggestions is a separate switch under Trimmed Services.
- Turning it off, or uninstalling, starts the services again and puts the settings back as they were. After a reboot the services run until you re-jailbreak; the settings stay off.

**Stop What You Don't Use** has a switch per feature, all off by default and independent of trimming. A switch stops that feature's services (`OKFeatureServices` in `Shared/OKPrefs.h` lists them) the same non-persistent way. Wallet includes Apple Pay. Without the Find My network the iPhone can't be found while it's offline and AirTags don't update; Find My itself isn't touched. Screen Time isn't offered, since it may be somebody else's limit.

**Clock Ticks Every Second** (off by default): iOS moves the Clock icon's seconds hand ten times a second, and `backboardd` redraws the whole screen each time. On the iPhone 8 this brought `backboardd` from about 12.5% of a core to 7% on the page with that icon. The timer behind the hand rests between seconds too.

**Without the Watch app**, `nanotimekitcompaniond` quits as soon as it starts and is started again every 10 seconds or so for as long as the iPhone is on. okctl stops it by itself while the Watch app isn't installed, and starts it again when it is.

**Close All in App Switcher** adds a button to the app switcher that closes every app the way swiping it away does, then shows how many closed and how much memory that freed. The app that is playing sound and the Keep Running apps stay. Closed apps start from scratch next time, so it helps when something heavy needs the memory, not as a habit.

PreferenceLoader's filter is always narrowed to the Settings app by name, because its original one has every app search all its frameworks at start (about 0.1 s of CPU time each). Uninstalling OkasiKit puts the original back.

### Newer-iOS apps

1. **Versions.** Open an app's page in the App Store and tap the clock at the top right. It lists every known version with its date and size; tap one to download it, and the App Store shows the progress as usual. *Newest Version* asks Apple for what it offers the iOS version you set below. *Newest That Can Open Here* (iOS 16 and older) asks as iOS 18.7, for apps whose newest version needs iOS 26 (see below). *Enter ID* takes a version number that isn't listed. The list comes from `apis.bilin.eu.org`, which only learns the app's number; the download itself is an ordinary App Store one, so it works for free apps and ones you bought. An installed app keeps its data.
2. **Spoof For** sets which downloads tell Apple this phone runs the iOS version you set (default 27.2), so Apple offers builds that need that iOS. *Versions List Only* is the default. *All Purchases* covers the App Store's own Get and Update buttons too, which can bring builds that don't run here. The App Store then no longer says "Requires iOS …" about apps that iOS version can run, except those that need iOS 26 on iOS 16, since they can't open.
3. **Allow Newer-iOS Apps** makes installd accept apps whose `MinimumOSVersion` is newer than this iOS.
4. **Add Missing iOS Features** (iOS 16 only, on by default) lets such an app start when it needs iOS 17 and 18 features OkasiKit provides. iOS normally stops the app at launch because system functions it was built with are missing. OkasiKit starts it paused with `OKCompat16.dylib`, points the missing functions at that library in the running app's memory, and lets it continue. The app on disk isn't changed. Its background refresh, widgets and other extensions are handled the same way; iOS can't start those paused, so `okctl` pauses them in the first milliseconds. If it is ever too late, that start fails as it would without OkasiKit, and iOS tries again.
5. **Report Newer iOS Inside Those Apps** (on by default) makes `UIDevice.systemVersion` / `NSProcessInfo` report iOS 18.7.13, the last iOS 18, so apps that need a newer iOS don't refuse to start or ask for an update; an app that needs a later one is told its minimum version. Apps that run on this iOS anyway see the real version. Swift `#available` answers yes up to the app's minimum version when **Add Missing iOS Features** runs the app, since OkasiKit then provides what those versions added.

Web pages inside those apps get the same help: JavaScript that iOS 16's WebKit lacks (such as `RegExp.escape` and `Promise.withResolvers`), and menus that open from a CSS container show where they should.

`okctl compat` lists the installed apps and extensions that need a newer iOS and whether OkasiKit covers what they're missing (`-v` names each missing function). This applies to every installed app, widget and extension whose minimum iOS is newer than the phone's, however iOS starts it; there is no list of apps. How well an app then runs depends on what it uses. The library covers what BankID, Gemini, YouTube, Claude, ChatGPT, Grok, Brave, Edge, LinkedIn, Duolingo, Avanza, Meta AI and the iOS 18 versions of Netflix, Copilot and Outlook need to start, with their own frameworks and their Home Screen widgets. Control Center widgets and the like exist only from iOS 18 on and don't load. Calendar and Reminders access is refused in apps that only ask for it the iOS 17 way. SwiftData is new and little tested. StoreKit's ready-made shop views, vectorized charts and most of what's new in iOS 26 aren't there yet. App Store builds that need iOS 26 can't start at all: their copy protection is in a form iOS 16 can't read, so pick *Newest That Can Open Here* in the App Store's Versions list. Apps that need more still close, at launch or when they reach the part that needs it. Graphics code (Metal shaders) built for a newer iOS is rewritten in memory into the form iOS 16 reads. SwiftUI color shaders are drawn; layer and distortion shaders leave the view as it is. Some replacements are approximate: animation completion is timed from the animation's duration, zoom transitions are ordinary ones, and flashing scroll indicators do nothing.

### Containers

Long-press an App Store app → **Containers**:

- **New Container…** adds another icon for the app to the Home Screen, with its own empty data. It can be moved, put in folders and renamed (long-press it → **Rename**).
- Each icon opens the app with its own data. The app's own icon always opens **Default**, its original data, which is never moved or changed.
- One container of an app is open at a time: opening another icon closes the app and starts it with that data. Notifications, links and the app switcher open whichever was used last. Switching with `okctl`, and turning Containers off, closes the app too.
- Deleting a container's icon, or **Delete…** in the menu, erases that container's data.
- **Open Default** / **Open "…"** open one from the menu.

Each container has its own page (long-press its icon → **Lock, VPN and More**, or **Settings → OkasiKit → Containers**). Lock and the connection work for Default too, also in apps without other containers.

- **Lock**: Touch ID, Face ID or the passcode is asked for every time the app is opened or comes back to the screen, however it was opened. A cover hides the app until then, in the app switcher too. Notifications still show what the app puts in them. Turning it on closes the app if it's open. Turning it off, or Containers altogether, asks as well.
- **Temporary** (or **Add Temporary** when making one): everything in the container is erased when its app closes: swiped away, another container opened, or ended by iOS to free memory. The app goes back to Default then.
- **Own Identity** (on for new containers): the app gets another vendor identifier, advertising identifier, device name and iPhone model (one with the same screen that runs this iOS), its own keychain items and its own files in its app groups. They stay the same for as long as the container's data does; a temporary container gets new ones every time. Containers made before this existed keep sharing the keychain until it's turned on, which signs them out.
- **Connection**: a SOCKS5 or HTTP proxy, or a WireGuard VPN (from the clipboard or a file), for this container only. Everything the app sends goes through it, DNS lookups included, and if it stops working the app has no internet instead of using yours. **Check Connection** shows the address and country others then see. Opened from its Home Screen icon, an app waits until its connection's rules are in force. IPv6 is only used with a WireGuard configuration that has it, and UDP not at all with an HTTP proxy.

What this can't hide: Apple's DeviceCheck and App Attest, which are answered by Apple about the phone itself; anything that follows from the account you log in with; how the screen, storage and iOS version look; and, without a VPN or proxy, your IP address. The app's notifications arrive over Apple's connection, not the container's. Extensions (share sheets, widgets, keyboards) have one data container for all containers of the app. Use it for keeping things apart, not to get around a ban.

The icons are web clips that belong to the app (`UIWebClip.applicationBundleIdentifier`, as Shortcuts' icons are), so iOS opens the app from them like from its own icon. The switch runs before the app opens, and `containermanagerd` confirms it per app; without that the app isn't opened, so it can't show another container's data.

How it works: each extra container is a real MobileContainerManager data container (`com.okasi.okasikit.container.<id>`; a temporary one gets a new one each time). A hook in `containermanagerd` answers every lookup of the app's data container with the active one, and updates the kernel sandbox's container mapping, so the app (its `HOME` is resolved through that lookup at startup), the sandbox and cfprefsd all agree on the path. (`launchctl procinfo` still shows the original path in the job's environment; the running app uses the active one.) installd still sees the original container, so updates and uninstalls behave normally.

The rest is done in three places. `OKIdentity`, loaded in the app, answers the identifier and model calls, marks a container's keychain items (a prefix and a creator code the app never sees) and gives it a folder of its own in each app group (`Library/OkasiKit/<id>`). In other containers of that app, requests that name no service leave marked items alone, so an app that clears "all" passwords on its first start doesn't sign the others out. `okctl net` makes kernel network rules (NECP) for the app's and its extensions' executables that allow only the container's tunnel interface, or nothing while there is none; `okasikit-tunnel` is that interface, and carries the traffic on to the proxy or WireGuard server. Proxy logins and keys are kept in `/var/jb/var/lib/okasikit/net`, readable by root only.

When an app is uninstalled, okctl deletes its extra containers and their icons. An offloaded app keeps them. Uninstalling OkasiKit removes the icons, leaves extra containers on disk, and every app goes back to its Default container; installing it again brings the icons back.

### Keep Running

Long-press an App Store app → **Keep Running**. When you leave a kept app or lock the phone, FrontBoard's "go to background" scene update is dropped, so the app's scene stays foreground and RunningBoard keeps it `running-active` instead of suspending it (checked on iOS 16.7: a kept Calculator stayed active, an unkept one was `running-suspended` 15 s after leaving it). Opening the app again, or closing it in the app switcher, works as usual. The Keep Running page lists kept apps with a switch each. Kept apps use more battery.

### Animations

- **Speed** (1×, 1.5×, 2×, 2.5×) scales the values stored in SpringBoard's animation settings (spring response and stiffness, curve durations), which drive opening and closing apps, the app switcher, folders and unlocking, and speeds up SpringBoard's fixed-length fades. It applies immediately, without a respring. Measured on an iPhone 8: going home takes 0.55 s at 2× instead of 1.05 s. Unlocking (the cover sheet's tension/friction spring and the icon fly-in spring in `CSCoverSheetTransitionsSettings` / `CSCoverSheetFlyInSettings`) is scaled the same way (0.65 s at 1×). 2.5× is the fastest option; a saved 3× from an older version becomes 2.5×.
- **Speed Up Apps Too** (on by default) applies the same speed inside apps: short one-off animations such as opening a page in Settings, sheets and fades (a Settings page push goes from 0.35 s to 0.14 s at 2.5×). Animations on a paused layer, which is how swipe-back follows your finger, and long or repeating ones keep their own timing.
- **Skip Icon Fly-In on Unlock** and **Calm Icons While Editing** (no jiggle in edit mode).
- **Stop Tilt Movement** (`animNoTilt`, off by default): icons, page dots and wallpaper on the Home and Lock Screen stay still when you tilt the iPhone. It uses the pause iOS has for Low Power Mode, so the motion sensor isn't read for it either; apps keep their own tilt effects.
- **TV Lock Animation** squashes the screen into a glowing line, then a dot, then darkness, before the screen turns off from the side button or auto-lock. The lock sound plays as the animation starts. It is skipped with Reduce Motion, and keeps its own pace whatever the Animation Speed.
- **Button Pop-Outs** push a black, iOS 26-style bulge out of the screen edge (with smooth fillets, springing back on release) next to the volume buttons, the ringer switch and the side button while you press them, staying out for as long as a button is held. On 4.7" iPhones (iPhone 6–8, SE 2/3) the positions come from Apple's dimensional drawing and line up with the buttons; on other sizes they are estimated per screen size (home-button and X-style phones). iPads aren't supported.
- **Preview TV Lock** / **Preview Pop-Outs** play the effects without locking or pressing anything.
- **iOS 6 Popups** (off by default) bring back iOS 6's square volume and ringer popup in the middle of the screen, and its blue Low Battery alert at 20% and 10%. Sizes, fonts, timing and wording (34 languages) were read from iOS 6.1.3's own SpringBoard and UIKit, so the popup stays 1.5 s (3 s for a Bluetooth headset in a call) and fades for 1 s, volume has 16 blocks and no title unless headphones are plugged in, and the ringer switch shows the bell with the ringer's level. Everything is drawn in code (`ClassicHUDArt.m`), compared pixel by pixel with the original artwork, and scaled to the screen width. iOS still decides when a popup is due and plays its sound or vibration. The alert only has iOS 6's **Dismiss** button, so no Low Power Mode shortcut; if the phone is locked it waits until you unlock. **Gradual Waves** (off by default, not in iOS 6, which only has a speaker with all waves lit and one with none) lights one, two or three waves at 1–5, 6–10 and 11–16 blocks. **Preview** buttons show each popup without changing the volume.
- **iOS 6 Animations** (off by default): when you unlock or leave an app, the icons fly in from all sides and the dock slides up; when you open an app they fly out, while the app grows from the middle of the screen. Distances, times and curves come from iOS 6.1.3's SpringBoard (each icon moves 212 points, on a 320 point wide screen, straight out from the middle of the page in 0.4 s), and Animation Speed applies to them. It takes the place of Skip Icon Fly-In on Unlock, and Reduce Motion turns it off. Swiping up to go home on phones without a Home button, the app switcher, and apps opened from a notification or Spotlight keep iOS's own animation. Views are never moved themselves, only animated on top, so an interrupted animation leaves nothing out of place.
- **iOS 6 Home Screen** (off by default): the glass dock with a reflection under each icon and the names shown, folder icons with the dark linen tray and red glossy badges (both only while the iOS 6 icon theme is on; an open folder looks as iOS draws it), bold names with a shadow, the shadow around icons, small page dots with the search glass in front, the darker top and bottom of the wallpaper (the bottom about half as dark as in iOS 6), and the round X in edit mode. Sizes and places were read from iOS 6.1.3's own SpringBoard. The icons themselves are the iOS 6 theme's (Themes); each works without the other. Turns on and off without a respring.
- **iOS 6 Status Bar** (off by default, iPhones with a Home button): iOS 6's own symbols and clock, with its order, spacing and rules for what goes first when there isn't enough room. Over the wallpaper it is see-through black, in apps black; it turns green during a call, blue while something like a hotspot is in use and red while recording. What iOS 6 didn't have is drawn in the same style: the way back to the last app and 5G as text. iOS's camera and microphone dot stays.
  - The images of both are Apple's, so they aren't part of OkasiKit: `okasikit-ios6` (run by okctl) reads just them, 3 MB, out of the same iOS 6.1.3 update as the icons, and checks each piece against its SHA-256.
- **iOS 6 Keyboard** (off by default): the grey-blue keyboard with raised keys in every app that uses iOS's own keyboard, with the grey special keys, blue Done, Search and Go, blue Caps Lock, the letter popups, the keyboard list (hold the emoji or globe key) and the number pads. Drawn in code (`ClassicKeysArt.c`). In Dark Mode it stays light, as iOS 6 had no other. The row of suggestions, which iOS 6 didn't have, keeps today's look. Keyboards from the App Store aren't changed.
- **Keyboard Haptics** (off by default, iOS 16 and later): a light tap for every key, softer and deeper for space, firmer and crisper for Return. It switches on iOS's own low-power typing engine, so nothing is felt twice and the tap comes as fast as iOS's own; only space and Return get patterns of their own (`KeyHaptics.x`). Works also when iOS's Haptic switch (Sounds & Haptics → Keyboard Feedback) is off, and that switch keeps showing its own state. Open apps pick it up the next time their keyboard opens. System Haptics, silent mode and dictation are still respected as iOS does.
- **iOS 27 Emoji** (off by default): every emoji of iOS 27.3.1 (Emoji 17; iOS 16.7 has Emoji 15), 289 new ones, and Apple's new drawing of 29 older ones. They show in all apps, web pages and notifications, and the emoji keyboard lists them in iOS 27's order, finds them in its search, and offers a skin tone for each person in 👯 and 🤼. VoiceOver knows their names.
  - The artwork is Apple's, so it isn't part of OkasiKit: `okasikit-emoji` (run by okctl) reads just the emoji font and lists, 140 MB, out of the iOS 27.3.1 update on Apple's server, and checks each file against its SHA-256. That takes about half a minute on a fast connection, and 150 MB of storage. No system file is changed: each process is given these files instead of iOS's (`Tweaks/OKPatches/Emoji.x`).
  - Names and search words come for the languages iOS and your keyboards are set to, and English; when you add a language, okctl gets that one too (about 2 MB). As in iOS, the search uses the keyboard's language.
  - iOS 27 shows people facing right by mirroring a picture, which iOS 16 can't, so `okasikit-emoji` draws those pictures into the font.
  - Apps show the emoji the next time they're opened, SpringBoard after a respring. Turning it off works the same way, and frees the storage when okctl next starts (after a restart of the phone).
  - The new emoji aren't suggested above the keyboard while you type a word: iOS 27 keeps those words in a format iOS 16 can't read.
- **iOS 6 Sounds** (off by default): lock and unlock, keyboard clicks, the charging chime, and Tri-tone for new messages (in place of iOS's own current Tri-tone, so only where a tone is set to it). They are Apple's, so they aren't part of OkasiKit: `okasikit-ios6` reads just the five files, about 110 KB, out of the iOS 6.1.3 update on Apple's server and checks them against their SHA-256. iOS 6 made Tri-tone and the charging chime louder than iOS does now, so those two are lowered to today's level; nothing gets louder than you're used to. `mediaserverd`, which plays the sounds, opens these files instead of iOS's; no system file is changed. It restarts when you turn this on or off, so music stops for a moment. The silent switch, Lock Sound and Keyboard Clicks settings still decide what is heard.

### Themes

Anemone itself is closed source and was never released for rootless jailbreaks, so OkasiKit includes its own engine that reads the same theme format. Themes live in `/var/jb/Library/Themes/<Name>.theme`; for each app, `IconBundles/<bundle id>-large.png` (or `<bundle id>.png`, with or without `@2x`/`@3x`) replaces its icon. Icons are cut to the theme's icon shape (or the system one) unless the theme's `Info.plist` sets `IB-MaskIcons` to false.

Besides app icons, OkasiKit reads these parts of a theme:

- `Bundles/com.apple.mobileicons.framework/AppIconMask@Nx~iphone.png`: the icon shape, used for every icon (also apps the theme has no icon for), the way Anemone's icon masks work;
- the Calendar icon: `IconBundles/com.apple.mobilecal-large.png` as the background, with the weekday and date drawn in `CalendarIconDaySettings` / `CalendarIconDateSettings` colours from `Info.plist`;
- the Clock icon: `ClockIconBackgroundSquare-large.png` as the face, with the system hands recoloured to match `Bundles/com.apple.mobiletimer/ClockIcon*Hand` (those images are sized for the Clock app's big face, not the icon). The still image SpringBoard uses outside the Home Screen (App Library, folders, app switcher, app launch and close) is drawn from the same face with the current time;
- `Bundles/<bundle id>/<image>`: any app's images loaded by name, which is how Settings' row icons are themed (`com.apple.preferences-ui-framework`, mapped from each row's identifier), plus app icons that apps draw themselves (Settings' app rows, share sheets).

OkasiKit installs **Solid Glass 27** from iVintageLover's repo on its own, once, a few seconds after OkasiKit itself is installed (`/var/jb/usr/libexec/okasikit-themes`, started by okctl; log in `/var/jb/var/mobile/Library/OkasiKit/themes-install.log`). It adds that repo to Sileo and keeps only the Light variant, through a dpkg `path-exclude` rule for the Dark and Clear themes. If you remove Solid Glass later, it stays removed.

Pick a theme from the **Icon Theme** list (a checkmark shows the one in use; only one theme can be used at a time), or **Original Icons** for Apple's own. Solid Glass's "Light" variant is listed as **Default (iOS 27)**. Its Clock icon face is drawn in code to the same design, so it stays sharp at every size and loses the stray highlight the artwork has over the 1–2 o'clock ticks. SpringBoard swaps the icons in place, without a respring: it drops its icon caches and reloads every icon (checked on iOS 16.7 with Solid Glass Dark, Clear Light, 194 and 59 icons). Installing or updating a theme package is picked up the next time a setting changes.

With a dark theme (its name contains "Dark", or `OKDarkIcons` is true in its Info.plist), the white icons the theme itself ships (Gmail and the other Google apps, Office, ChatGPT, …) get a dark version in the theme's style: the plain white background becomes the theme's graphite plate and the logo keeps its colours (black parts are lightened). Every other theme icon is drawn as the theme made it, and apps the theme doesn't cover keep their own icons. This applies on the Home Screen, in folders and in Settings' app list.

**iOS 6** is always in the list. Its icons are Apple's, so they aren't part of OkasiKit: the first time you choose it, `okasikit-ios6` (run by okctl) reads just the icons, 1 MB, out of the iOS 6.1.3 update that Apple's server still offers, checks each piece against a SHA-256 hash (the server has no HTTPS for that file) and makes a theme of them, `/var/jb/Library/Themes/OkasiKit iOS 6.theme`. The theme you had stays in use until then, and if the download fails. Uninstalling OkasiKit removes it.

- 27 apps get their iOS 6 icon, pixel for pixel on a 2x screen: Phone, Mail, Safari, Music, Messages, Calendar, Photos, Camera, FaceTime, Maps, Clock, Weather, Notes, Reminders, Stocks, Game Center, App Store, iTunes Store, Contacts, Calculator, Compass, Voice Memos, Settings and Books (scaled down from a larger one), plus the successors of Videos (TV), Passbook (Wallet) and Newsstand (News). So do the rows in Settings that existed then.
- Every other icon gets iOS 6's shape, gloss and shadow, from the same layers iOS 6 used. As in iOS 6, an app that says its icon already has gloss (`UIPrerenderedIcon`) is left without.
- Calendar shows the weekday and date with the fonts, sizes and positions read from iOS 6.1.3's SpringBoard and compared with a screenshot of an iPhone 5. Clock tells the time and its red hand moves once a second, which iOS 6's couldn't: it was a picture showing 10:15. The hands are taken out of that picture and drawn again, each on its own (`Shared/OKClassicClock.h`). Where iOS shows a still icon (folders, the App Library, the app switcher) it's Apple's picture. Weather shows 23° or 73°, depending on your temperature unit.
- Folders, badges and names stay as they are today, unless **iOS 6 Home Screen** (Animations) is on too.

OkasiKit `Provides: com.anemonetheming.anemone`, so theme packages that depend on Anemone install from Sileo.

Not themed yet: Spotlight and notification banner icons, `UIImages/` (status bar glyphs), and folder backgrounds. Clock hand colours follow a theme change after a respring; everything else changes live.

### Notifications

**Tint With App Colour** lays a tint of the app icon's main colour (the heaviest saturated hue, or its average for monochrome icons) over banners and Lock Screen notifications, with an adjustable strength and an optional coloured outline. On iOS 18, where notifications no longer hold their icon image, the colour comes from the app's Home Screen icon.

### Lock Screen

**iOS 6 Lock Screen** (off by default) brings back the glossy clock bar at the top and "slide to unlock" at the bottom, over your own wallpaper; notifications and the music player show between them, and can be seen through the glass when scrolled behind it. Notification Centre, which iOS shows on the same screen, keeps iOS's own look. Slide the knob all the way to unlock, with iOS 6's unlock sound (`Resources/unlock.caf`, from Spring, without the 25 ms of silence it started with; it follows Settings → Sounds → Lock Sound and the silent switch). With a passcode set, and Touch ID or Face ID not yet recognised, sliding asks for the passcode, so it's never a way around it; pressing Home works as before. Tap the camera to open Camera, or drag it up: the whole Lock Screen lifts with your finger, and falls back if you let go early. The screen doesn't dim or sleep while a finger holds the knob or the camera. While it's on, iOS's own clock, Lock Screen widgets, padlock, torch and camera buttons, page dots and "Press home to open" are hidden. To save battery, the light runs through "slide to unlock" twice when the screen wakes, at 30 frames a second, and then once every few seconds; iOS 6's never stopped, which doubled the work of a lit Lock Screen. It switches on and off without a respring. The bars are drawn in code (`ClassicLockView.m`), sized like iOS 6's and scaled to the screen width; the layout and slider behaviour follow [Spring](https://getspring.dev/)'s iOS 6 replica. `ClassicLock.x` adds them to the Lock Screen's main page, which iOS already hides for the passcode and charging screens. Hooks checked against iOS 16.7.16's own frameworks, and the slider in the Simulator. On an iPhone 8 (iOS 16.7.15) the bars, sliding, the camera button and staying awake are checked; the sound isn't.

**iOS 6 Charging Battery** (off by default) shows iOS 6's big glossy battery with its reflection on the Lock Screen while the phone charges, with or without the iOS 6 Lock Screen. As in iOS 6, the wallpaper is hidden and the background black for as long as the battery shows. It fills in 16 steps, is red up to 20%, and hides while there are notifications. "67% Charged" below it follows Settings → Battery → Battery Percentage, as in iOS 6. iOS's own charging screen, including the MagSafe ring, isn't shown while this is on.

With **Hold Home for Flashlight** on (off by default, phones with a Home button), holding Home on the Lock Screen lights the flashlight after a third of a second and it goes out when you let go. That press neither opens Siri nor unlocks. A shorter press works as usual, except that Touch ID's unlock, which iOS does while the button is still going down, waits until the button is up. If the flashlight is already on from Control Center, or Camera is open, holding Home does what it always did. The screen stays on meanwhile. The code is in `HomeTorch.x`. Checked on an iPhone 8 (iOS 16.7.15) with simulated button presses; not with a real finger on Touch ID.

With **Skip Lock Screen** on, pressing the side or Home button goes straight to the Home Screen (or the app that was open) instead of stopping at the Lock Screen. It only skips while iOS counts the phone as unlocked: with no passcode, or within the "Require Passcode" grace period. When a passcode is needed, the Lock Screen and Touch ID / passcode work as usual.

### Control Center

With **Wi-Fi Turns Fully Off** / **Bluetooth Turns Fully Off**, tapping a lit Wi-Fi or Bluetooth button in Control Center turns the radio off completely (as the Settings switch does) instead of disconnecting until tomorrow, and iOS's one-time "Disconnecting … Until Tomorrow" explanation is skipped. iOS 18 moved these buttons out of the Connectivity module, so this is iOS 15–17 only for now; the pane says so on iOS 18.

### Battery

**Battery History** charts level, temperature, power (into or out of the battery) and, under All, maximum capacity, over 24 hours, 7 days, 30 days or everything, with charger time shaded. Touch a chart to read all of them at that time. Below are totals for the period (used, charged, time on battery, average use per hour, hottest), battery health, and the last 15 charges. `okctl` adds a 16-byte record to `/var/jb/var/mobile/Library/OkasiKit/battery-history.bin` when the level or the charger changes, and every five minutes otherwise while the phone is awake; it keeps the newest 150,000 (over a year, about 2.4 MB). A new history starts with the week or so of readings in iOS's own power log (`PLBatteryAgent_EventBackward_Battery` in `CurrentPowerlog.PLSQL` and its archives, read from copies), which doesn't say whether a charger was wireless. Nothing leaves the phone. **Record Battery History** (on by default) off deletes it. `okctl history` prints it as CSV.

**Limit Charging** pauses charging at the chosen level (50–100%, in steps of 5) and resumes 5% below it (up to 7% on a worn battery). `okctl` sets `PredictiveChargingInhibit` on the battery service, the same switch Optimised Battery Charging uses, so the phone keeps running from the charger. It reacts to every battery event and rechecks once a minute; some batteries take up to two minutes to react. After it stops, the level still rises by 0 to 4%, more on a worn battery, and a phone on a charger would stay there for hours. So `okctl` watches the level for 45 minutes after each charge (at least 10, if unplugged sooner) and stops that much earlier the next time (`Shared/OKChargeLimit.h`, starting from 2%). What it learned, and whether charging is paused, is kept in `/var/jb/var/mobile/Library/OkasiKit/limit.plist`, so that a restart doesn't top the battery up. Charging is always allowed below 5%, and turning the option off (or uninstalling) allows it again. The page shows level, status, temperature and cycle count.

**Never Pause Charging** (on by default) turns off iOS's Optimized Battery Charging and Clean Energy Charging through PowerUI's `PowerUISmartChargeClient` (`disableSmartCharging:` / `disableCEC:`, the calls the Settings app makes), so charging never waits at 80%, on a cable or a wireless (Qi) pad. `okctl` remembers which ones it turned off (`/var/jb/var/mobile/Library/OkasiKit/nopause.plist`) and turns those back on when the option is switched off or OkasiKit is removed; it re-checks on every plug-in in case they were switched back on in Settings. If the phone is on power, below 100%, not held by Limit Charging and still not charging, `okctl` re-sends "charging allowed" to the battery and calls `temporarilyEnableCharging:`, at most every two minutes (logged with the battery's `NotChargingReason`). The MagSafe Battery Pack limit and the battery's own heat protection are left alone: a phone that gets too hot on a wireless pad still pauses until it cools. Limit Charging wins when both are on. The Status row shows whether power comes from a cable or a wireless pad, and its wattage.

**Wireless Charging Speed** charges more slowly on a wireless pad so the phone stays cooler and doesn't reach the battery's heat cut-off: Full, High (720 mA, 2.8 W), Medium (460 mA, 1.8 W) or Low (230 mA, 0.9 W). The current is what goes into the battery; the watts are that current at the battery's nominal 3.85 V. iOS's only charge-rate control is `AppleChargeRateLimitIndex` on the battery service, which `thermalmonitord` raises as the phone warms (0 full speed to 7 slowest, from the `ChargeLimitTable` in `/System/Library/ThermalMonitor/<board>-Info.plist`). Each index step caps the battery's charge-current target at another 10% of its design capacity: on an iPhone 8 (1810 mAh) index 7 gave 181 mA, 6 gave 362 mA and 5 gave 543 mA. The per-step currents live in the SMC firmware, and the charger's input limit (`ChargerConfiguration`) is read-only. So `okctl` holds the chosen current on average. Every 20 s it adds up the difference between the battery's measured current (`InstantAmperage`) and the target, and sits on the step just below the target while ahead or the step just above it while behind, at least 20 s per step. That means 181/362 mA for Low, 362/543 for Medium and 543/724 for High on an iPhone 8. It never goes faster than `thermalmonitord` asks. A value on the battery that differs from the one `okctl` wrote is taken as `thermalmonitord`'s and is the fastest allowed, and it's handed back when the setting is Full, on a cable, when unplugged, or on removal. State is kept in `/var/jb/var/mobile/Library/OkasiKit/rate.plist` across restarts. The heat cut-off itself is left alone on purpose. The Battery page's Charging Power row shows the power going into the battery (voltage × current).

**Charging Animation** shows the MagSafe charging ring from iPhone 12 and later (splash, bolt, battery level filling the ring, "xx % Charged") when power connects: Off, Wireless (only on a Qi pad) or All Chargers (default). SpringBoard draws that view when `CSPowerChangeObserver` reports a wireless internal charger and `CSLockScreenChargingSettings.wirelessChargingAnimationType` is 1, so `-update` reports one for the chargers the setting covers. On iPhones without MagSafe the ring sizes come out as 0 (they're defined per screen), so the ring, splash and bolt get iPhone 12 mini-like sizes, scaled to the screen width. Checked on an iPhone 8 on iOS 16.7.

**Charging Sound** off skips SpringBoard's `-[SBUIController playChargingChimeIfAppropriate]`, so plugging in is silent; the screen still wakes. Accessory chimes (MagSafe cases and the like) are separate and unchanged.

**Low Power When Idle** (off by default) turns Low Power Mode on after 5 minutes without input while the screen is on, or 30 seconds after the phone locks, and off again on the next touch, button press or unlock. SpringBoard does it with no hooks: an `AWAttentionAwarenessClient` (the AttentionAwareness service behind auto-lock) with a 300 s attention-lost timeout for touches, buttons, keyboard, pointer, game controllers and Touch ID, `com.apple.springboard.lockstate` for locking, and `_PMLowPowerMode` (source `OkasiKit`) to switch. It only turns off what it turned on: if Low Power Mode is already on, by hand or from iOS's 20% prompt, it's left alone, and if it's turned off by hand (or by iOS at 80% on the charger) it stays off until the next idle period. Which state is OkasiKit's is kept in `/var/jb/var/mobile/Library/OkasiKit/lowpower.plist` across resprings; switching the option off or removing OkasiKit turns it back off.

### Clean Up

**Clean Now** removes, as selected: app and extension `Library/Caches` and `tmp` contents, crash logs, downloaded `.deb` files in apt's cache, and system temporary files older than an hour. Anything modified in the last 10 minutes is skipped. Run from the pane or with `okctl clean`.

### Exploit Protection

The **Security** page has two levels. Level 1 (the default) protects Apple's apps and the well-known browsers, mail and messaging apps. Level 2 adds blocked attachment previews in messaging and mail apps, stricter rules for mail and browsers, and **the JavaScript JIT turned off** in them. The JIT is what most browser exploits use (CVE-2025-43529, the JavaScriptCore bug in the notes under `notes/cve-audit/`, needs it), but without it web pages run several times slower (a 30-million-step loop in Safari took 3.7 s instead of 0.15 s on an iPhone 8) and WebAssembly doesn't exist. So it is only part of Level 2, never of Level 1, and a switch for it per app (Select Apps…) or for all apps (Level 2 Settings, Global Rules) is there for fine tuning. It takes effect for an app after it's closed and opened again. WebKit starts every web process from a message that can carry `disable-jit`; the tweak adds it to that message in the app's own process (hooking `xpc_dictionary_set_string` only in apps where a rule turns the JIT off). Changing the pool's configuration the way the original tweak did does nothing: `-[WKProcessPool _configuration]` returns a copy. Updating from a version before 1.6.15 clears the old JIT rules once on Level 1, since they were saved as on but never worked.

### Security Fixes

Apple fixed these in iOS 27.2.1 / 27.3.1 and in the newest iOS 18 and iPadOS 17 updates, but not in iOS 16.7.16, the last iOS 16 update. Each has its own switch on the **Security** page (all on by default). They take effect in apps opened after you change a switch. The tweak checks what it hooks before hooking it, so another iOS version turns a fix off instead of breaking an app.

- **Fix Brotli Decoding** (CVE-2026-111497, reported as exploited): a crafted Brotli response, which web servers use to compress pages, corrupts an app's memory. Every app that uses Foundation decodes Brotli with Google's fixed decoder (1.2.1, built into `OKPatches.dylib`) instead of iOS's: `compression_decode_buffer` and the `compression_stream_*` calls that Safari, apps, system services and CFNetwork use, and the App Store's own copy in JetEngine. Apps that bundle their own Brotli are not covered.
- **Fix TLS Certificate Check** (CVE-2026-114015): when a server's certificates are handed to Security, one it can't read was skipped, so a network attacker could sign the handshake with their own key while a legitimate certificate was judged. A chain with any unreadable certificate is now refused, as Apple's fix does.
- **Fix Backup Processing** (CVE-2026-145459, reported as exploited): `backupd` and `BackupAgent2` no longer open files in iMessage attachment folders as SQLite databases. Apple's own advisory for iOS 18.7.13 doesn't list this bug, so iOS 16 may not be affected; the change doesn't hurt either way.
- **Fix Font Drawing** (CVE-2026-86950, reported as exploited): CoreGraphics turns the outline of a character into whole numbers without a limit, so a crafted font or PDF makes it draw outside its bitmap. A character with a point more than 65,536 pixels from its origin is drawn as an empty one; every real font is far inside that. This iOS already refuses shapes above about 70,000 pixels, so the bug itself could not be triggered here.
- **Don't Keep Notification Text** (CVE-2026-28950): iOS keeps the title and text of every notification in a log for its suggestions, for about a month after the notification is gone. New entries are written without the text, and `duetexpertd`, which owns the log, blanks the old ones when it starts and when you turn the switch on. Which app, when and the thread name stay. Whether this log is the one Apple fixed isn't known; it is where the text stays.
- **Turn Off XSLT in Web Pages** (CVE-2026-125350, CVE-2026-43703, CVE-2026-43706 and CVE-2025-7424): libxslt, which WebKit uses to style XML with XSLT, has memory bugs a web page can reach. WebKit gets no stylesheet, so a page that depends on XSLT (a few old sites and feeds) shows without it. Other programs that use libxslt are not changed. Takes effect in a web process started after the switch.

Not covered: the other 775 or so CVEs Apple fixed since then, which sit in WebKit, the kernel, drivers and closed system code with no public fix to port. `notes/cve-audit/` lists them all and says what each needs and what was checked on the phone. `scripts/check-brotli.sh` compares the Brotli decoder with Apple's own on a Mac.

### iOS version differences

Every SpringBoard feature checks that the classes and methods it uses exist (with the expected types) before hooking, and records what it could hook in `/var/jb/var/mobile/Library/OkasiKit/features.plist`. Anything missing is greyed out in the pane with a note, instead of crashing SpringBoard.

### `okctl`

A root helper daemon (`com.okasi.okasikit.okctl`) applies settings. It also works over SSH:

```
okctl status
okctl set <key> <value>        # same as flipping a switch in the pane, e.g. okctl set perfEnabled true
okctl containers list
okctl containers new com.example.app "Work"
okctl containers switch com.example.app <id>|default
okctl containers delete com.example.app <id>
okctl containers lock com.example.app <id>|default on|off        # also: temporary, identity
okctl containers net com.example.app <id>|default <file>|off      # a proxy's address (socks5://user:password@host:port) or a WireGuard configuration
okctl containers check com.example.app <id>|default               # the address and country others see
okctl clean                    # Clean Up now
okctl compat [-v]              # installed apps that need a newer iOS, and what OkasiKit covers
okctl battery                  # battery readings and the charge-limit state
okctl history                  # battery history as CSV, e.g. okctl history > battery.csv
okctl dns                      # Private DNS: checks that names resolve and ads are blocked
okctl hotspot list             # Device Controls: the hotspot's devices, their data use and limits
okctl hotspot block|allow <device>              # a device: its MAC address, its address on the hotspot, or its name
okctl hotspot speed <device> <down> <up>        # Mbit/s, 0 for no limit
okctl hotspot data <device> <GB> day|month      # or: data <device> off
okctl hotspot vpn <device> on|off|auto
okctl hotspot name <device> [name]
okctl tailscale                # Remote Access state (what the pane shows)
```

(`/var/jb/usr/libexec/okctl`, run as root. Close the app before switching from the command line.)

Keys: `hotspotKeepAwake`, `hotspotGuard`, `hotspotVPN`, `hotspotProxy`, `hotspotDevices`, `hotspotAskNew`, `tailscaleEnabled`, `tailscaleShareHotspot`, `dashEnabled`, `dashPassword` (give the password; its hash is stored), `dashScreen`, `dashControl`, `dashLAN`, `relayEnabled`, `relayPassword` (like `dashPassword`), `relayLAN`, `dnsProvider` (`system`, `adguard`, `controld`, `cloudflare`, `cleanbrowsing`, `alidns`, `custom`), `dnsCustom`, `hideOTABadge`, `blockOTA`, `perfEnabled`, `perf.<launchd label>`, `siriOff`, `fasterStarts`, `closeAll`, `clockTick`, `stop.<feature>` (`watch`, `home`, `games`, `news`, `fitness`, `wallet`, `printing`, `carplay`, `findnetwork`, `predictions`, `ads`, `reports`), `storeSpoofMode` (0 off, 1 Versions list, 2 all), `storeSpoofVersion`, `allowNewerApps`, `compatMissingAPIs`, `spoofVersionInApps`, `containersEnabled`, `patchBrotli`, `patchCertChain`, `patchBackup`, `patchGlyphs`, `patchXSLT`, `patchNotifText`, `keepAliveEnabled`, `animSpeed` (1, 1.5, 2, 2.5), `animInApps`, `animNoFlyIn`, `animNoJiggle`, `animNoTilt`, `tvLock`, `popOutButtons`, `themingEnabled`, `bannerTint`, `bannerTintStrength` (0.1–0.8), `bannerBorder`, `ccWifiOff`, `ccBluetoothOff`, `classicPopups`, `classicWaves`, `classicAnimations`, `classicHome`, `classicStatusBar`, `classicKeyboard`, `keyHaptics`, `newEmoji`, `classicSounds`, `classicLock`, `classicBattery`, `homeTorch`, `skipLockScreen`, `chargeLimitEnabled`, `chargeLimit` (50–100), `chargeNoPause`, `batteryHistory`, `wirelessCurrent` (0 full, or 230 / 460 / 720 mA), `magsafeAnimation` (0 off, 1 wireless, 2 all chargers), `chargeSound`, `autoLowPower`, `cleanAppCaches`, `cleanLogs`, `cleanAptCache`, `cleanTmp`. Kept apps are the `keepAliveApps` array, and the enabled icon theme is the `themes` array (names, highest priority first).

Settings are stored in `/var/jb/var/mobile/Library/OkasiKit/settings.plist`, written synchronously by the pane and `okctl set`, which every component reads. cfprefsd's own copy is only used to migrate older installs: it is flushed late, and Dopamine keeps it in a different place for different processes.

## Building

macOS with Xcode, [Theos](https://theos.dev) (with `sdks/iPhoneOS16.5.sdk`), and `brew install ldid dpkg make xz go`.

```
THEOS=~/theos scripts/build.sh
```

This builds the vendored exploit protection with its own build system, builds OkasiKit, merges both into `packages/com.okasi.okasikit_<version>_iphoneos-arm64.deb`, copies it to `docs/debs/` and regenerates the repo index (`docs/Packages*`, `docs/Release`). `docs/` is served by GitHub Pages as the Sileo repo.

`scripts/fetch-deps.sh` downloads the XNU headers pftun needs (APSL, not committed). `scripts/build-tailscale.sh` clones Tailscale at a pinned tag into `.deps/` and builds `tailscaled` into `.build/tailscale/` (cached per version). `scripts/build-tunnel.sh` builds `okasikit-tunnel` from `Tools/tunnel` into `.build/tunnel/`; `go test` in that folder tests it on a Mac. `scripts/build-oui.sh` builds the MAC maker list into `.build/oui.txt`; it fetches Wireshark's `manuf` at most once a week, as Wireshark asks.

### Layout

```
Shared/                 settings + container state helpers used by every component; OKHook.h guards hooks; OKLogo.h draws the logo; OKCompat.h is shared by the newer-iOS app support
Tweaks/OKSystem/        SpringBoard (container icons and menu, badge), Settings (badge), appstored and itunesstored (version spoof), installd (min-OS bypass);
                        Extras.x: animations, TV lock, pop-outs, Keep Running, notification tint, Control Center, Lock Screen
                        Themes.x: Anemone-compatible icon themes, and what iOS 6 did to icons
                        ClassicLock.x: iOS 6 Lock Screen (ClassicLockView.m draws it)
                        ClassicHUD.x: iOS 6 volume, ringer and Low Battery popups, charging battery (ClassicHUDView.m lays them out, ClassicHUDArt.m draws them, with the battery's gradients in ClassicBattery.h)
                        ClassicMotion.x: iOS 6's unlock, app opening and closing animations
                        ClassicHome.x: iOS 6's dock, folders, badges, names and page dots
                        ClassicBar.x: iOS 6's status bar, for every app (ClassicBarView.m draws it)
                        Containers.x: container icons, switching, unlocking, emptying temporary ones
                        HomeTorch.x: hold Home for the flashlight
                        Dash.x: the red dot while the dashboard shows or controls the screen
                        Store.x: in the App Store, the Versions list and the "Requires iOS" notice
Tweaks/OKContainers/    containermanagerd hook (container redirect)
Tweaks/OKIdentity/      in App Store apps with containers (loaded by OKPatches): a container's own identity, keychain (Keychain.m) and lock cover (Lock.m)
Tweaks/OKApp/           in-app: animation speed (all apps), container HOME, version reporting; ClassicKeys.x: iOS 6 keyboard (ClassicKeysArt.c draws it); KeyHaptics.x: a tap for every key
Tweaks/OKSounds/        mediaserverd: plays iOS 6's sounds in place of today's
Tweaks/OKPatches/Emoji.x every process that draws text: iOS 27's emoji font, lists, names and keyboard categories
Tweaks/OKExtensions/    extensionkitservice, pkd, dasd: widgets, extensions and background refresh of newer-iOS apps
Tweaks/OKPatches/       every app: fixed Brotli decoding, TLS certificate check, backup fix, font drawing, XSLT, notification text; check.c compares the decoder with Apple's (scripts/check-brotli.sh)
Tools/okctl/            root daemon: hotspot daemons, Tailscale, system services, containers, charge limit, clean up; dns.m: Private DNS; history.m: battery history; net.m: containers' VPNs and proxies; devices.m: okctl hotspot;
                        compat.m starts newer-iOS apps with OKCompat16.dylib
Tools/compat/           builds OKCompat16.dylib: iOS 17/18 API for iOS 16 (syms.txt lists what it exports; build.py checks every symbol is implemented)
Tools/relay/            okasikit-relay: Share Private Relay, a SOCKS5 and HTTP proxy
Tools/dashboard/        okasikit-dashboard: the web dashboard's server (main.m), the live screen (video.m; screen.m for browsers without video), Remote Control (control.m) and page (web/)
Tools/ios6/             okasikit-ios6: gets iOS 6's icons, sounds and Home Screen images from Apple, and makes the theme of the icons
Tools/emoji/            okasikit-emoji: gets iOS 27's emoji from Apple's update and makes them readable for this iOS
Tools/tunnel/           okasikit-tunnel (Go): a container's tunnel interface, and SOCKS5, HTTP and WireGuard behind it
Tools/tailscale/        entitlements for the tailscaled build (scripts/build-tailscale.sh)
Tools/launcher/         the OkasiKit Home Screen icon: opens prefs:root=OkasiKit (openSensitiveURL) whenever it comes to the front
Tools/identify/         okasikit-identify: works out what a hotspot device is (Remote Access)
Tools/hotspot/          builds pftun, misctl and hsguard from the vendored sources; hsdevices.m: Device Controls (clients.m finds who is on the hotspot)
Prefs/                  Settings pane: OKRootListController (list + status), OKHeroView (header with the terminal wordmark), one plist per page
vendor/AntiDarkSword/   exploit protection: upstream 6fe6a2c (GPL-3.0), modified in December 2026: two levels instead of three, the JIT turned off for real and only at Level 2, OkasiKit's header and security fixes in its pane, no info rows, current user agents (default iOS 18.7.13, newest iOS also offered), the rootless paths now really used, so it works in sandboxed apps, WebKit loaded only where a rule applies instead of in every app and service, and changed rules written to the file at once, so an app opened right after a change follows them (the Honeypot is started and stopped by okctl)
vendor/brotli/          upstream v1.2.1 (MIT): the decoder only (c/common, c/dec, c/include), unmodified
vendor/hotspot-vpn-keepalive/  upstream f8283b9 (MIT); pftun-vpnid patched for iOS 16's networkextension.plist layout, pftun to take only some devices' traffic (Device Controls) and to rest without a hotspot, keepawake.py to run hshold and stay awake on a charger only with one, socksd.py to refuse the phone's own addresses
scripts/render-icons.c  renders the pane, repo and app icons from Shared/OKLogo.h (size s<px> = square app icon)
docs/                   Sileo/Cydia repo (GitHub Pages); wordmark.png is the Sileo depiction header
notes/                  how-tos that aren't part of the package (e.g. auto re-signing Dopamine)
```

## License

GPL-3.0 (see `LICENSE`), because it includes AntiDarkSword. Vendored code keeps its own license file: ios-hotspot-vpn-keepalive is MIT. The bundled `tailscaled` is built unmodified from Tailscale's source (BSD-3-Clause). `okasikit-tunnel` is built with wireguard-go (MIT) and gVisor's network stack (Apache-2.0). appstoretroller and iOS-Performance-Tweaks have no license, so no code from them is included; OkasiKit reimplements the same ideas.

Use on your own devices. The hotspot, installd and containermanagerd parts use private APIs and can break with any iOS update.
