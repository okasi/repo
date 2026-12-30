// Web dashboard: what the pane, okctl, SpringBoard and the server agree on.
#pragma once
#import <Foundation/Foundation.h>
#import <CommonCrypto/CommonCrypto.h>
#include <fcntl.h>
#include <stdlib.h>
#include <unistd.h>

#define OK_DASH_PORT 8484
#define OK_DASH_MIN_PASSWORD 8
// Its notify state is how many are watching the screen or using it.
#define OK_NOTIFY_VIEWERS "com.okasi.okasikit/screen-viewers"

// There while the dashboard has iOS's application accessibility turned on; who finds it turns that off.
#define OK_DASH_AX_PATH "/var/jb/var/mobile/Library/OkasiKit/dash-accessibility"

static inline NSString *OKDashHex(const uint8_t *b, size_t n) {
    NSMutableString *s = [NSMutableString stringWithCapacity:n * 2];
    for (size_t i = 0; i < n; i++) [s appendFormat:@"%02x", b[i]];
    return s;
}

// What OKDashHash gives. Apps can read everything OkasiKit keeps under /var/jb, but not this folder; the setting
// `dashPassword` only says that there is one, with a new value each time it changes.
#define OK_DASH_PASSWORD_PATH "/var/mobile/Library/Preferences/com.okasi.okasikit.dash"
static inline NSString *OKPasswordRead(const char *path) {
    return [NSString stringWithContentsOfFile:@(path) encoding:NSUTF8StringEncoding error:nil] ?: @"";
}
static inline NSString *OKDashStored(void) { return OKPasswordRead(OK_DASH_PASSWORD_PATH); }
// Returns the new value for the setting, nil if it couldn't be saved. No hash: no password.
static inline NSString *OKPasswordStore(const char *path, NSString *hash) {
    if (!hash.length) { unlink(path); return @""; }
    const char *tmp = [@(path) stringByAppendingString:@".new"].fileSystemRepresentation;
    unlink(tmp);
    int fd = open(tmp, O_WRONLY | O_CREAT | O_EXCL, 0600);
    if (fd < 0) return nil;
    size_t n = strlen(hash.UTF8String);
    BOOL ok = write(fd, hash.UTF8String, n) == (ssize_t)n && (getuid() != 0 || fchown(fd, 501, 501) == 0);
    close(fd);
    if (!ok || rename(tmp, path) != 0) { unlink(tmp); return nil; }
    return NSUUID.UUID.UUIDString;
}
static inline NSString *OKDashStore(NSString *hash) { return OKPasswordStore(OK_DASH_PASSWORD_PATH, hash); }

// Only this is stored, never the password: "<salt>$<PBKDF2-SHA256>".
static inline NSString *OKDashHash(NSString *password, NSString *salt) {
    if (!salt) { uint8_t r[16]; arc4random_buf(r, sizeof r); salt = OKDashHex(r, sizeof r); }
    NSData *p = [password dataUsingEncoding:NSUTF8StringEncoding], *s = [salt dataUsingEncoding:NSUTF8StringEncoding];
    uint8_t out[32];
    if (CCKeyDerivationPBKDF(kCCPBKDF2, p.bytes, p.length, s.bytes, s.length, kCCPRFHmacAlgSHA256, 200000, out, sizeof out) != kCCSuccess) return nil;
    return [NSString stringWithFormat:@"%@$%@", salt, OKDashHex(out, sizeof out)];
}

static inline BOOL OKDashCheck(NSString *password, NSString *stored) {
    NSArray *parts = [stored isKindOfClass:NSString.class] ? [stored componentsSeparatedByString:@"$"] : @[];
    if (parts.count != 2 || ![parts[1] length]) return NO;
    const char *a = OKDashHash(password, parts[0]).UTF8String, *b = stored.UTF8String;
    if (!a || strlen(a) != strlen(b)) return NO;
    unsigned char d = 0;   // the same time wherever they differ
    for (size_t i = 0; b[i]; i++) d |= (unsigned char)(a[i] ^ b[i]);
    return d == 0;
}
