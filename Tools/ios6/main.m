// The "iOS 6" icon theme. The artwork is Apple's, so it isn't in OkasiKit: this gets
// the icons from Apple's own iOS 6.1.3 update, which its server still offers (a zip
// that isn't encrypted). Only the pieces listed below are read, 1 MB of its 910, and
// each must match its hash, because the server has no https for this file.
//
// okctl runs it as root when the theme is first chosen. It makes nothing else and
// changes no setting; it says what went wrong in OK_IOS6_PATH, for the pane.
//
// "okasikit-ios6 sounds" gets iOS 6's sounds from there in the same way (classicSounds),
// and "okasikit-ios6 look" the images of its Home Screen and status bar (classicHome,
// classicStatusBar): 3 MB, most of it for one UIKit file that can only be read from its start.
#import "../../Shared/OKThemes.h"
#import "../../Shared/OKSounds.h"
#import "../../Shared/OKLook.h"
#import <ImageIO/ImageIO.h>
#include <CommonCrypto/CommonDigest.h>
#include <sys/stat.h>
#include <zlib.h>

#define UPDATE @"http://appldnld.apple.com/iOS6.1/091-3360.20130311.BmfR4/com_apple_MobileAsset_SoftwareUpdate/82b056c7a9e455ad4f00d1b5169e5b56ab8c2cc7.zip"

// iOS 6 icons are 114 pixels wide and lie in a 118 × 120 image with their shadow. In the
// middle of 120 × 120, an icon's size today, every pixel stays as it was.
#define SIDE 120
static const CGRect kWhole = { { 1, 0 }, { 118, 120 } }, kBody = { { 3, 5 }, { 114, 114 } };   // from the bottom left

typedef enum {
    OKBig, OKBigF, OKBigC,          // a finished icon (F, C: Weather in Fahrenheit or Celsius)
    OKSmall, OKSmallF, OKSmallC,    // 58 × 58, for a row in Settings
    OKSquare,                       // an icon without its shadow
    OKShelf, OKShelfBorder,         // Newsstand: iOS 6 puts the two together
    OKMask, OKLayer,                // what iOS 6 makes other apps' icons with
    OKRows,                         // Settings' other rows, in one file
    OKSound,                        // a sound, not part of the theme
    OKLook, OKArtwork,              // an image of the Home Screen; UIKit's images, the status bar's among them
} OKKind;

static const struct { unsigned long long at; unsigned packed, size; OKKind kind; const char *name, *sha256; } kPieces[] = {
    { 29894524, 34211, 34674, OKBig, "com.apple.AppStore", "9f619e2b83b6a1cbdf8aaa3589c1f320a926aaae01e25611333a6a3a988bd8f3" },   // AppStore.app/icon@2x.png
    { 30852396, 21145, 21329, OKBig, "com.apple.calculator", "842a2a03df30c618827b00c3393e8c018a1a65a6372b0fc72f68af3f58f28409" },   // Calculator.app/icon@2x.png
    { 31584498, 23132, 23376, OKBig, "com.apple.camera", "3b4b5d83681003a6a1629b4e3d1b405ecdca0b94230976f355419b45eb9b076d" },   // Camera.app/Camera@2x~iphone.png
    { 45507188, 35122, 35209, OKBig, "com.apple.compass", "60014594db8764be1909606d849ab2ad36b56118787c7a21c3129abe12a19ee1" },   // Compass.app/Icon@2x.png
    { 63761311, 39017, 39440, OKBig, "com.apple.MobileAddressBook", "6628b7b2ea098481e9dc80b53728776992575926d6abd8264b38afb9f4a02dec" },   // Contacts~iphone.app/icon@2x.png
    { 65491741, 43923, 43991, OKBig, "com.apple.gamecenter", "1a493299f5f7df03111ffc608f249741d2ca1ea0063f0adf03baa0169ef100a2" },   // Game Center~iphone.app/icon@2x.png
    { 70570539, 27746, 27958, OKBig, "com.apple.Maps", "a540a27c63dc3db24f750dc19800597762e123b537eee9348c7c3465f5812bca" },   // Maps.app/Icon@2x.png
    { 78117128, 20642, 20979, OKBig, "com.apple.mobilecal", "079cad1086f29f869abd01598a3a9d7975309ed4aaa1d3c2cb425e7e53d8c670" },   // MobileCal.app/icon@2x~iphone.png
    { 78861473, 17348, 17432, OKBig, "com.apple.mobilemail", "6590e86e498d3e9b4017ce807210e3c52ce6a771c2f0c94af6f9c39e9bb19a54" },   // MobileMail.app/Icon@2x.png
    { 82771103, 32572, 32890, OKBig, "com.apple.mobilenotes", "4fac976a31ce5830914c71ae062a25ffc2467161114f5f65479d25794c0fadc3" },   // MobileNotes.app/icon@2x.png
    { 85884247, 16492, 16534, OKBig, "com.apple.mobilephone", "b9bad642c288d2b02d7739c44a06f2eecbef8acbb1c60d642e01eabb16bc7879" },   // MobilePhone.app/icon@2x~iphone.png
    { 85845769, 31272, 31974, OKBig, "com.apple.facetime", "635b92778690a65a43b644e7e87f10728509103daff75a9a09725c17c1742bd3" },   // MobilePhone.app/Icon-FaceTime@2x~iphone.png
    { 88127417, 14677, 14696, OKBig, "com.apple.MobileSMS", "db90eb59d70892ebcdf11ba79371422dd7ff8fd77fbf8e095f0a7e7d062d63fb" },   // MobileSMS.app/icon@2x.png
    { 86823306, 24471, 24586, OKBig, "com.apple.mobilesafari", "4205ff6838939ef5cfb3e0320a870d02531e15236397cbf2b94d94a4daaa4463" },   // MobileSafari.app/icon@2x~iphone.png
    { 88035895, 34888, 34979, OKBig, "com.apple.mobileslideshow", "405051b22623d99e6afeb0f59696fa46bcbfa0166c04de7219ba36cdb59d320a" },   // MobileSlideShow.app/Photos@2x~iphone.png
    { 88390083, 33214, 33586, OKBig, "com.apple.MobileStore", "57697ff74c705157cd33eeae8e76c9276247062db2f88bbbbbdfe3c6e521a6f8" },   // MobileStore.app/icon@2x.png
    { 88679239, 15255, 15744, OKBig, "com.apple.mobiletimer", "5fce7fbdd64faa290e6edecac65416c271bf3a1b20f6ce37e27360fcc1c0e1fc" },   // MobileTimer.app/icon@2x~iphone.png
    { 90964138, 22352, 22431, OKBig, "com.apple.Music", "c528f30645badbc87b863b791e6d41cb0d5f74f6934014ed24fdb88c05564a59" },   // Music~iphone.app/icon@2x.png
    { 93583005, 31380, 33196, OKBig, "com.apple.Preferences", "2a437f8b5b82ef125432f53e1b2767c30edac3926a2f3b912834284dbcdac77d" },   // Preferences.app/icon@2x~iphone.png
    { 95921578, 15047, 15882, OKBig, "com.apple.reminders", "f05198549b68cea4b7ef150d150e2be3222ddc839b194af39ecbb7d34648b6a7" },   // Reminders.app/icon@2x.png
    { 99678121, 22292, 22330, OKBig, "com.apple.Passbook", "93ab249cf2866e0b57f5d26efe61f10b6308302f181418027ebc4ac9ecec40f1" },   // Shoebox.app/icon@2x.png
    { 99879065, 14030, 14097, OKBig, "com.apple.stocks", "4f145239e3633791f2af6709cb558a8de8bc393fb90a27f51b4ad7e9ce8cca46" },   // Stocks.app/icon@2x~iphone.png
    { 100165416, 26090, 26411, OKBig, "com.apple.tv", "5829855367b266d0655219bd35c9df999c9135ce12f9a5816e110e179ef2ac37" },   // Videos.app/icon@2x.png
    { 101037039, 11439, 11482, OKBig, "com.apple.VoiceMemos", "a4afeebe41192da7ce1805d4c913c0e32b8829c846566e6415ffa5dcf1fcc786" },   // VoiceMemos.app/icon@2x.png
    { 63750512, 10667, 10718, OKSmall, "Contacts", "83e96fd65e489a8ac2caec622826a0abd7f960583c4c430a372b70c3f6fa873f" },   // Contacts~iphone.app/Icon-Small@2x.png
    { 78110194, 6801, 6864, OKSmall, "Calendar", "3bb21d23e0af63c27ab4cbaa68fda4b8578a2527eb9da5e524b46d50ea9d6cab" },   // MobileCal.app/Icon-Small@2x.png
    { 31576826, 7540, 7604, OKSmall, "Camera", "15e15020e5ac16487872d8b332127541a8138a7abf94611a1930cba56b3fd6e2" },   // Camera.app/Camera-spotlight@2x~iphone.png
    { 91986111, 9306, 9871, OKSmall, "FindMyiPhone", "89795856f79f7d8f0c4cebfd198eae48e2f1ccf74ecf23c3e1b707fd622f3f14" },   // Preferences.app/FindMyiPhone@2x.png
    { 45497074, 9990, 10007, OKSmall, "Compass", "5bdf38a9deccfd0b1fa8e3796636ede7afb23d2877b4286723dfdd221ee6ad84" },   // Compass.app/Icon-Small@2x.png
    { 65480559, 11047, 11042, OKSmall, "GameCenter", "9bd3cd4284508ad5b4c65a5328469124e0c0a2839cdae2ba15cc80c299bc1f97" },   // Game Center~iphone.app/Icon-Small@2x.png
    { 99873304, 5631, 5635, OKSmall, "Stocks", "e16f348cc467240a1391625abca8a52e7727a3788dd86581404d4998c19e76b2" },   // Stocks.app/Icon-Small@2x.png
    { 101032518, 4394, 4389, OKSmall, "VoiceMemos", "86f1e3ee07c2a7a4ca0a6afe387c3b0ed9e3a2b90330ec87858f330f4c581a5c" },   // VoiceMemos.app/Icon-Small@2x.png
    { 99668872, 9125, 9120, OKSmall, "Wallet", "856e1394d9e462932f6b65c382d915f881f800d2353714fa56dd68f91ef68e54" },   // Shoebox.app/Icon-Small@2x.png
    { 101899619, 25003, 25023, OKBigF, "com.apple.weather", "ae20b5a5de01b4f6ad13d950cf51c2a48b9483035105f17668f6fbbaa8627124" },   // Weather.app/icon@2x.png
    { 101858518, 25074, 25098, OKBigC, "com.apple.weather", "9682d43b03e342c221cc9fff324c236c0e9fae6fbceb80885321599187e40ba1" },   // Weather.app/Icon-Celsius@2x.png
    { 101891682, 7813, 7808, OKSmallF, "Weather", "1b1980aa501ed255e2641ac027f18de24f8154aae81304a4aec368586a0f12da" },   // Weather.app/Icon-Small@2x.png
    { 101883730, 7822, 7817, OKSmallC, "Weather", "f8220d26ed02a84dea3cea8e77b1360e7dfc695f78150518a3f006a3922fed54" },   // Weather.app/Icon-Small-Celsius@2x.png
    { 621893759, 6481, 6478, OKSmall, "VPN", "43d81a7685ea6a993c36c29ba888de890b3f2bfe64c0cc1a19a9890abcdfe1b6" },   // VPNPreferences.bundle/icon@2x.png
    { 620435965, 59122, 59545, OKSquare, "com.apple.iBooks", "4bd0e1e5d4a1036039974ac1a78b86f48159913e20dd09a0125deeab2901d7e3" },   // MobileStoreSettings.bundle/ibooks_icon@2x.png
    { 433692793, 31296, 31549, OKShelf, "", "abb9bf8686cfd6b92d9e2ab219f13d009bef13625597ead54fbedd01831d650a" },   // SpringBoard.app/NewsstandIconBackground@2x~iphone.png
    { 433724254, 11558, 11609, OKShelfBorder, "", "be750b797d0bdeb3654eb987452f5bdd1914f7791fa70b5319dcf32558aee608" },   // SpringBoard.app/NewsstandIconBorder@2x~iphone.png
    { 685756112, 939, 1007, OKMask, "AppIconMask", "95f334b418c5bba659036de3c92dadea58b19759f62e7225acedf4425638cce5" },   // MobileIcons.framework/AppIconMask@2x~iphone.png
    { 685757222, 4117, 4268, OKLayer, "AppIconOverlay", "05cd91cbd20c7ceb0cbef1bd2a1ef31209a69b3dc1b32c70b1304d7b8afe6e81" },   // MobileIcons.framework/AppIconOverlay@2x~iphone.png
    { 685761509, 1601, 1661, OKLayer, "AppIconShadow", "4bdf3c26bf15bef2cbdfa7fa83725648e323c32f1d1e078b5dc2221fdbcc2beb" },   // MobileIcons.framework/AppIconShadow@2x~iphone.png
    { 93614522, 164455, 523378, OKRows, "", "4229e2bb04d4eac87793c2d7c5c67ef51909ed787a5b2b2614dd96bbce470643" },   // Preferences.app/iconCache@2x.artwork
    { 306516892, 31781, 70468, OKSound, "lock", "508b2a39e04c9ba9d5eff180a647b38644bf19291de0b8175f33e06837ebfd39" },   // UISounds/lock.caf
    { 313588923, 41317, 83268, OKSound, "unlock", "607e75f4c382fa1649e629f36a6991a8d9a8f5114207d31cb9314164501b097c" },   // UISounds/unlock.caf
    { 313511025, 2100, 4480, OKSound, "Tock", "419233e9df586abf8df254028ff3f80e50659ffe3ca5b955fb0103680fd550ca" },   // UISounds/Tock.caf
    { 305911204, 26284, 46866, OKSound, "beep-beep", "9321b9b832426db5f2544b72d91fc73fcc15b4b240db87a80c3b6a65b0eba2d4" },   // UISounds/beep-beep.caf
    { 312242550, 30836, 38528, OKSound, "sms-received1", "e62c99f80a82467f86e8829c34e2b8e06bcaeb3b56f90210dfbe01a6cc354e8d" },   // UISounds/sms-received1.caf
    { 434683190, 9939, 10465, OKLook, "SBDockBG", "79f23934535fdc8b22ed19f7cce37474c4fdd36f16ea734e2312a95c65aa5d7f" },   // SpringBoard.app/SBDockBG@2x~iphone.png
    { 434693278, 396, 464, OKLook, "SBDockMask", "b02d047e05f28c9269bc2cf6d7da9d54643f2231243f83ecbe4ad072cec91c84" },   // SpringBoard.app/SBDockMask@2x.png
    { 434673605, 3117, 3112, OKLook, "SBBadgeBG", "8f8646885f4d83bf2015f085cc70e1385d825b60dfd1ac8635c633d5f8e12f67" },   // SpringBoard.app/SBBadgeBG@2x.png
    { 434676879, 6157, 6152, OKLook, "SBBadgeExclamation", "180e1c536900244dbb2cc04140a47c5679536fa7681aab9922e6f9fc7bbb8211" },   // SpringBoard.app/SBBadgeExclamation@2x.png
    { 427520001, 23936, 24012, OKLook, "FolderIconBG", "f4064c83985e7925c6f0ed470e0a5c8d075b43a6a7799dadb4801e531c9d7122" },   // SpringBoard.app/FolderIconBG@2x~iphone.png
    { 434699461, 343, 343, OKLook, "SBSearchPageIndicator", "f7c351141b84467126097f977c57997dbe9693d26d2c88f396fec2d3580cc1e7" },   // SpringBoard.app/SBSearchPageIndicator@2x.png
    { 434699971, 354, 354, OKLook, "SBSearchPageIndicatorCurrent", "cea2e391b7f85b44269191eac3aa2a5ee67d222f7e47f36e13da6e3d69136cdf" },   // SpringBoard.app/SBSearchPageIndicatorCurrent@2x.png
    { 427300749, 2410, 2405, OKLook, "closebox", "ddf89621d71c92ffbf4f533191483dd42993fa2dcf3bc45db559177d6020047b" },   // SpringBoard.app/closebox@2x.png
    { 436654008, 2882, 2877, OKLook, "WallpaperGradientTop", "97f6dcef8ffcc2b6ff4f50836f7c1a1883141ac0775d24daae83e871d45f8632" },   // SpringBoard.app/WallpaperGradientPortraitTop@2x~iphone.png
    { 436650542, 3292, 3287, OKLook, "WallpaperGradientBottom", "1846435879f98bef570b659181e4d668389133e018a5c4f5f1467543ce704047" },   // SpringBoard.app/WallpaperGradientPortraitBottom@2x~iphone.png
    { 436658738, 10206, 10296, OKLook, "WallpaperIconShadow", "ec80e04e6e17b52e5cb073414b03a2762a6265ce4d29c7fa0557ea19d0b25a44" },   // SpringBoard.app/WallpaperIconShadow@2x~iphone.png
    { 584066165, 2351104, 19162364, OKArtwork, "", "d51f6d6dbadb1564d95d9fcf60563079d815f9043c87acb84105413ab10bcacc" },   // UIKit.framework/Shared@2x.artwork, its first half
};
#define PIECES (sizeof(kPieces) / sizeof(kPieces[0]))

// The names in OKRows' file, and the rows of today that they are for.
static NSDictionary *OKRowNames(void) {
    return @{ @"Settings-Air": @[ @"AirplaneMode" ], @"WiFi": @[ @"WiFi" ], @"Bluetooth": @[ @"Bluetooth" ], @"Data": @[ @"CellularData" ],
              @"PersonalHotspot": @[ @"PersonalHotspot" ], @"Carrier": @[ @"Carrier", @"CarrierSettings" ], @"notifications_icon": @[ @"NotificationCenter" ],
              @"dnd": @[ @"DND" ], @"Settings": @[ @"General" ], @"Settings-Sound": @[ @"Sounds" ], @"Settings-Display": @[ @"Display" ],
              @"Wallpaper": @[ @"Wallpaper" ], @"Privacy": @[ @"Privacy" ], @"mmc": @[ @"Mail" ], @"Notes": @[ @"Notes" ], @"Reminders": @[ @"Reminders" ],
              @"Phone": @[ @"Phone" ], @"Messages": @[ @"Messages" ], @"FaceTime": @[ @"FaceTime" ], @"Maps": @[ @"Maps" ], @"Safari": @[ @"Safari" ],
              @"AppStore": @[ @"AppStore" ], @"Music": @[ @"Music" ], @"Video": @[ @"TVApp" ], @"Photos": @[ @"Photos" ], @"Newsstand": @[ @"News" ] };
}

#pragma mark - Download

static NSData *OKUnpack(NSData *d, unsigned i) {
    NSMutableData *out = [NSMutableData dataWithLength:kPieces[i].size];
    z_stream z = { .next_in = (Bytef *)d.bytes, .avail_in = (uInt)d.length, .next_out = out.mutableBytes, .avail_out = (uInt)out.length };
    if (inflateInit2(&z, -15) != Z_OK) return nil;
    int r = inflate(&z, Z_FINISH);
    // The artwork is only read as far as it's needed.
    BOOL ok = (r == Z_STREAM_END || (r == Z_BUF_ERROR && kPieces[i].kind == OKArtwork)) && z.total_out == out.length;
    inflateEnd(&z);
    if (!ok) return nil;
    uint8_t h[CC_SHA256_DIGEST_LENGTH];
    char hex[2 * sizeof(h) + 1];
    CC_SHA256(out.bytes, (CC_LONG)out.length, h);
    for (size_t k = 0; k < sizeof(h); k++) snprintf(hex + 2 * k, 3, "%02x", h[k]);
    return strcmp(hex, kPieces[i].sha256) == 0 ? out : nil;
}

// One request for each piece, named by its number.
@interface OKPieces : NSObject <NSURLSessionDataDelegate>
@property (readonly) NSMutableDictionary<NSNumber *, NSData *> *got;
@property (copy) NSString *error;
@property dispatch_group_t group;
@end
@implementation OKPieces {
    NSMutableDictionary<NSNumber *, NSMutableData *> *_parts;
}
- (instancetype)init {
    if ((self = [super init])) { _got = [NSMutableDictionary dictionary]; _parts = [NSMutableDictionary dictionary]; }
    return self;
}
// Nothing else is taken in: a server that ignores the range would send all 910 MB.
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveResponse:(NSHTTPURLResponse *)r completionHandler:(void (^)(NSURLSessionResponseDisposition))done {
    BOOL ok = r.statusCode == 206 && r.expectedContentLength == kPieces[t.taskDescription.intValue].packed;
    if (r.statusCode == 404 || r.statusCode == 403) self.error = @"Apple's server no longer has the iOS 6 files.";
    else if (!ok) self.error = @"This network changes downloads. Try another one, or turn off the VPN.";
    if (ok) _parts[@(t.taskIdentifier)] = [NSMutableData data];
    done(ok ? NSURLSessionResponseAllow : NSURLSessionResponseCancel);
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveData:(NSData *)d { [_parts[@(t.taskIdentifier)] appendData:d]; }
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)e {
    unsigned i = t.taskDescription.intValue;
    NSData *d = _parts[@(t.taskIdentifier)];
    if (!e && d.length == kPieces[i].packed && (d = OKUnpack(d, i))) _got[@(i)] = d;
    else if (!e) self.error = @"The download was damaged. Try again.";
    else if (e.code == NSURLErrorNotConnectedToInternet) self.error = @"There is no internet connection.";
    else if (e.code != NSURLErrorCancelled) self.error = [NSString stringWithFormat:@"Apple's server couldn't be reached. %@", e.localizedDescription];
    [_parts removeObjectForKey:@(t.taskIdentifier)];
    dispatch_group_leave(self.group);
}
@end

// piece number -> its contents, or nil and why.
static NSDictionary<NSNumber *, NSData *> *OKFetch(BOOL (^wanted)(OKKind), NSString **why) {
    NSURLSessionConfiguration *c = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    c.HTTPMaximumConnectionsPerHost = 6;
    c.timeoutIntervalForRequest = 20;
    c.timeoutIntervalForResource = 90;
    c.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    OKPieces *p = [OKPieces new];
    p.group = dispatch_group_create();
    NSURLSession *s = [NSURLSession sessionWithConfiguration:c delegate:p delegateQueue:nil];   // calls it one at a time
    NSMutableIndexSet *want = [NSMutableIndexSet indexSet];
    for (unsigned i = 0; i < PIECES; i++) if (wanted(kPieces[i].kind)) [want addIndex:i];
    for (int turn = 0; turn < 3 && want.count; turn++) {
        if (turn) sleep(2);
        [want enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
            NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:UPDATE]];
            [r setValue:[NSString stringWithFormat:@"bytes=%llu-%llu", kPieces[i].at, kPieces[i].at + kPieces[i].packed - 1] forHTTPHeaderField:@"Range"];
            [r setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
            [r setValue:@"Mozilla/5.0" forHTTPHeaderField:@"User-Agent"];
            NSURLSessionDataTask *t = [s dataTaskWithRequest:r];
            t.taskDescription = [@(i) stringValue];
            dispatch_group_enter(p.group);
            [t resume];
        }];
        dispatch_group_wait(p.group, DISPATCH_TIME_FOREVER);
        for (NSNumber *n in p.got) [want removeIndex:n.unsignedIntegerValue];
    }
    [s invalidateAndCancel];
    if (want.count) { *why = p.error ?: @"The download failed."; return nil; }
    return p.got;
}

#pragma mark - Images

static CGContextRef OKCanvas(size_t side) {
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(NULL, side, side, 8, side * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (c) CGContextSetInterpolationQuality(c, kCGInterpolationHigh);
    return c;
}

static CGImageRef OKDecode(NSData *d) CF_RETURNS_RETAINED {
    CGImageSourceRef s = d ? CGImageSourceCreateWithData((__bridge CFDataRef)d, NULL) : NULL;
    CGImageRef i = s ? CGImageSourceCreateImageAtIndex(s, 0, NULL) : NULL;
    if (s) CFRelease(s);
    return i;
}

// Writes the canvas as a PNG and lets go of it.
static BOOL OKSave(CGContextRef c, NSString *path) {
    if (!c) return NO;
    CGImageRef i = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    if (!i) return NO;
    CGImageDestinationRef d = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], CFSTR("public.png"), 1, NULL);
    BOOL ok = NO;
    if (d) { CGImageDestinationAddImage(d, i, NULL); ok = CGImageDestinationFinalize(d); CFRelease(d); }
    CGImageRelease(i);
    return ok;
}

// iOS 6's shape is white on black; as a mask its brightness becomes the opacity.
static CGContextRef OKMaskCanvas(CGImageRef mask) {
    CGContextRef c = OKCanvas(SIDE);
    if (!c) return NULL;
    CGContextDrawImage(c, kWhole, mask);
    uint8_t *p = CGBitmapContextGetData(c);
    for (size_t k = 0; k < SIDE * SIDE; k++) { p[4 * k + 3] = p[4 * k]; p[4 * k] = p[4 * k + 1] = p[4 * k + 2] = 0; }
    return c;
}

// Square artwork in iOS 6's shape, on its shadow.
static CGContextRef OKShaped(NSArray *layers, CGImageRef mask, CGImageRef shadow) {
    CGContextRef m = OKMaskCanvas(mask), c = OKCanvas(SIDE);
    if (!m || !c) { CGContextRelease(m); CGContextRelease(c); return NULL; }
    for (id l in layers) CGContextDrawImage(c, kBody, (__bridge CGImageRef)l);
    CGImageRef shape = CGBitmapContextCreateImage(m);
    CGContextSetBlendMode(c, kCGBlendModeDestinationIn);
    CGContextDrawImage(c, CGRectMake(0, 0, SIDE, SIDE), shape);
    CGContextSetBlendMode(c, kCGBlendModeDestinationOver);
    CGContextDrawImage(c, kWhole, shadow);
    CGImageRelease(shape);
    CGContextRelease(m);
    return c;
}

// Settings keeps its rows' icons as plain pixels, 58 × 58 (BGRA, 256 bytes a line, one
// every 16 KB), followed by a property list with their names.
static BOOL OKWriteRows(NSData *d, NSString *dir) {
    enum { N = 58, LINE = 256, EACH = 16384 };
    NSRange r = [d rangeOfData:[@"bplist00" dataUsingEncoding:NSASCIIStringEncoding] options:NSDataSearchBackwards range:NSMakeRange(0, d.length)];
    if (r.location == NSNotFound || d.length < r.location + 24) return NO;
    // After the list: its length, then the icons' width and height.
    uint32_t len = 0;
    [d getBytes:&len range:NSMakeRange(d.length - 24, 4)];
    if (r.location + len > d.length) return NO;
    NSDictionary *at = [NSPropertyListSerialization propertyListWithData:[d subdataWithRange:NSMakeRange(r.location, len)] options:0 format:NULL error:nil];
    if (![at isKindOfClass:NSDictionary.class]) return NO;
    __block BOOL ok = YES;
    [OKRowNames() enumerateKeysAndObjectsUsingBlock:^(NSString *name, NSArray *rows, BOOL *stop) {
        size_t off = [at[name] unsignedLongValue] * EACH;
        CGContextRef c = at[name] && off + LINE * N <= d.length ? OKCanvas(N) : NULL;
        if (!c) { ok = NO; *stop = YES; return; }
        const uint8_t *s = (const uint8_t *)d.bytes + off;
        uint8_t *p = CGBitmapContextGetData(c);
        for (size_t y = 0; y < N; y++)
            for (size_t x = 0; x < N; x++) {
                const uint8_t *a = s + y * LINE + 4 * x;
                uint8_t *b = p + 4 * (y * N + x);
                b[0] = a[2]; b[1] = a[1]; b[2] = a[0]; b[3] = a[3];
            }
        for (NSString *row in rows) ok = ok && OKSave(CGContextRetain(c), [dir stringByAppendingFormat:@"/%@@2x.png", row]);
        CGContextRelease(c);
    }];
    return ok;
}

#pragma mark - Theme

// Whether the Weather icon shows 23° or 73°.
static BOOL OKUsesCelsius(void) {
    CFStringRef user = CFSTR("mobile");
    NSString *u = CFBridgingRelease(CFPreferencesCopyValue(CFSTR("AppleTemperatureUnit"), kCFPreferencesAnyApplication, user, kCFPreferencesAnyHost));
    if ([u isKindOfClass:NSString.class] && u.length) return ![u isEqual:@"Fahrenheit"];
    NSString *l = CFBridgingRelease(CFPreferencesCopyValue(CFSTR("AppleLocale"), kCFPreferencesAnyApplication, user, kCFPreferencesAnyHost));
    NSString *country = [l isKindOfClass:NSString.class] ? [[NSLocale localeWithLocaleIdentifier:l] objectForKey:NSLocaleCountryCode] : nil;
    return ![@[ @"US", @"BS", @"BZ", @"KY", @"PW", @"LR" ] containsObject:country ?: @""];
}

// nil when it worked, else what to tell the user.
static NSString *OKMakeIOS6Theme(NSString *themes, BOOL celsius) {
    NSString *why = nil;
    NSDictionary<NSNumber *, NSData *> *got = OKFetch(^BOOL(OKKind k) {
        return k < OKSound && (celsius ? k != OKBigF && k != OKSmallF : k != OKBigC && k != OKSmallC);
    }, &why);
    if (!got) return why;

    // Made next to its place under a hidden name, then moved there whole.
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *t = [themes stringByAppendingPathComponent:@".okasikit-ios6"], *old = [t stringByAppendingString:@"-old"];
    NSString *icons = [t stringByAppendingPathComponent:@"IconBundles"], *rows = [t stringByAppendingPathComponent:@"Bundles/com.apple.preferences-ui-framework"],
             *shape = [t stringByAppendingPathComponent:@"Bundles/com.apple.mobileicons.framework"];
    umask(022);
    [fm removeItemAtPath:t error:nil];
    [fm removeItemAtPath:old error:nil];
    BOOL ok = YES;
    for (NSString *d in @[ icons, rows, shape ]) ok = ok && [fm createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil];

    id mask = nil, shadow = nil, shelf = nil, border = nil;
    for (unsigned i = 0; ok && i < PIECES; i++) @autoreleasepool {
        NSData *d = got[@(i)];
        if (!d) continue;   // Weather in the other unit, and the sounds
        OKKind k = kPieces[i].kind;
        NSString *name = @(kPieces[i].name);
        if (k == OKRows) { ok = OKWriteRows(d, rows); continue; }
        id img = CFBridgingRelease(OKDecode(d));
        if (!img) { ok = NO; break; }
        if (k == OKShelf) shelf = img;
        else if (k == OKShelfBorder) border = img;
        else if (k == OKMask) { mask = img; ok = OKSave(OKMaskCanvas((__bridge CGImageRef)img), [shape stringByAppendingFormat:@"/%@@2x.png", name]); }
        else if (k == OKSmall || k == OKSmallF || k == OKSmallC) {
            CGContextRef c = OKCanvas(58);
            if (c) CGContextDrawImage(c, CGRectMake(0, 0, 58, 58), (__bridge CGImageRef)img);
            ok = OKSave(c, [rows stringByAppendingFormat:@"/%@@2x.png", name]);
        } else if (k != OKSquare) {
            CGContextRef c = OKCanvas(SIDE);
            if (c) CGContextDrawImage(c, kWhole, (__bridge CGImageRef)img);
            if ([name isEqual:@"AppIconShadow"]) shadow = img;
            ok = OKSave(c, [k == OKLayer ? shape : icons stringByAppendingFormat:@"/%@@2x.png", name]);
        }
    }
    // These need the shape and the shadow.
    ok = ok && mask && shadow && shelf && border;
    for (unsigned i = 0; ok && i < PIECES; i++) {
        if (kPieces[i].kind != OKSquare) continue;
        id img = CFBridgingRelease(OKDecode(got[@(i)]));
        CGContextRef row = img ? OKCanvas(58) : NULL;   // Books, the only one, has no small icon
        if (row) CGContextDrawImage(row, CGRectMake(0, 0, 58, 58), (__bridge CGImageRef)img);
        ok = OKSave(row, [rows stringByAppendingPathComponent:@"Books@2x.png"]) && OKSave(OKShaped(@[ img ], (__bridge CGImageRef)mask, (__bridge CGImageRef)shadow), [icons stringByAppendingFormat:@"/%s@2x.png", kPieces[i].name]);
    }
    ok = ok && OKSave(OKShaped(@[ shelf, border ], (__bridge CGImageRef)mask, (__bridge CGImageRef)shadow), [icons stringByAppendingPathComponent:@"com.apple.news@2x.png"]);
    ok = ok && [fm copyItemAtPath:[rows stringByAppendingPathComponent:@"General@2x.png"] toPath:[t stringByAppendingPathComponent:@"icon.png"] error:nil];
    ok = ok && [@{ @"PackageName": @"iOS 6", @"IB-MaskIcons": @NO, OK_CLASSIC_KEY: @YES, OK_IOS6_VERSION_KEY: @(OK_IOS6_VERSION) }
                writeToFile:[t stringByAppendingPathComponent:@"Info.plist"] atomically:NO];
    NSString *to = [themes stringByAppendingPathComponent:OK_IOS6_THEME @".theme"];
    if (ok) {
        rename(to.fileSystemRepresentation, old.fileSystemRepresentation);
        ok = rename(t.fileSystemRepresentation, to.fileSystemRepresentation) == 0;
        if (!ok) rename(old.fileSystemRepresentation, to.fileSystemRepresentation);
    }
    [fm removeItemAtPath:t error:nil];
    [fm removeItemAtPath:old error:nil];
    return ok ? nil : @"The icons couldn't be saved. Is the phone's storage full?";
}

#pragma mark - Sounds

// Two of iOS 6's sounds are much louder than what plays in their place today, at the
// same ringer volume. The samples of a CAF file (16 bits, not compressed) times gain.
static NSData *OKSoftened(NSData *d, double gain) {
    NSMutableData *out = [d mutableCopy];
    uint8_t *p = out.mutableBytes, *end = p + out.length;
    BOOL little = NO;
    if (out.length < 8 || memcmp(p, "caff", 4)) return nil;
    for (p += 8; end - p >= 12;) {
        uint64_t size = OSReadBigInt64(p, 4);
        uint8_t *body = p + 12;
        BOOL samples = !memcmp(p, "data", 4);
        if (samples && size == UINT64_MAX) size = end - body;   // up to the end of the file
        if (size > (uint64_t)(end - body)) return nil;
        if (!memcmp(p, "desc", 4)) {
            if (size < 32 || memcmp(body + 8, "lpcm", 4) || OSReadBigInt32(body, 28) != 16) return nil;
            little = OSReadBigInt32(body, 12) & 2;
        } else if (samples) {
            for (uint8_t *s = body + 4; s + 2 <= body + size; s += 2) {   // after an edit count
                int16_t v = little ? OSReadLittleInt16(s, 0) : OSReadBigInt16(s, 0);
                v = (int16_t)lrint(v * gain);
                if (little) OSWriteLittleInt16(s, 0, v); else OSWriteBigInt16(s, 0, v);
            }
            return out;
        }
        p = body + size;
    }
    return nil;
}

static NSString *OKGetSounds(NSString *dir) {
    NSString *why = nil;
    NSDictionary<NSNumber *, NSData *> *got = OKFetch(^BOOL(OKKind k) { return k == OKSound; }, &why);
    if (!got) return why;
    NSDictionary *gain = @{ @"sms-received1": @0.33, @"beep-beep": @0.57 };   // measured against iOS 16's
    BOOL ok = YES;
    for (NSNumber *i in got) {
        NSString *name = @(kPieces[i.unsignedIntValue].name);
        NSData *d = gain[name] ? OKSoftened(got[i], [gain[name] doubleValue]) : got[i];
        ok = ok && [d writeToFile:[dir stringByAppendingFormat:@"/%@.caf", name] atomically:YES];
    }
    return ok ? nil : @"The sounds couldn't be saved. Is the phone's storage full?";
}

#pragma mark - Home Screen and status bar

// The images wanted from UIKit's artwork: "WhiteOnBlackEtch_" is the status bar's.
static BOOL OKWantsArt(const char *n) {
    return !strncmp(n, "WhiteOnBlackEtch_", 17) || !strncmp(n, "UIPageIndicator", 15) || !strcmp(n, "InCall_Base.png")
        || !strcmp(n, "Tethering_Base.png") || !strcmp(n, "Recording_Base.png") || !strcmp(n, "InVideoConference_Base.png");
}

// UIKit's images are plain pixels in one file: how many, where their table is, where each
// name is, and in the table kind, width, height and place. Kinds 0 and 1 are BGRA, 1 opaque.
static BOOL OKWriteArt(NSData *d, NSString *dir) {
    const uint8_t *b = d.bytes;
    uint32_t n, table;
    if (d.length < 8) return NO;
    memcpy(&n, b, 4);
    memcpy(&table, b + 4, 4);
    if (n > 5000 || table > d.length || d.length - table < n * 12ul || d.length < 8 + n * 4ul) return NO;
    unsigned made = 0;
    for (uint32_t i = 0; i < n; i++) @autoreleasepool {
        struct { uint32_t kind; uint16_t w, h; uint32_t at; } e;
        uint32_t name;
        memcpy(&name, b + 8 + 4 * i, 4);
        memcpy(&e, b + table + 12 * i, 12);
        if (name >= d.length || !memchr(b + name, 0, d.length - name)) return NO;
        const char *s = (const char *)b + name;
        if (!OKWantsArt(s)) continue;
        size_t len = 4ul * e.w * e.h;
        if (e.kind > 1 || !e.w || !e.h || len > d.length || e.at > d.length - len) return NO;
        CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef c = CGBitmapContextCreate(NULL, e.w, e.h, 8, 4 * e.w, cs, (CGBitmapInfo)(e.kind ? kCGImageAlphaNoneSkipFirst : kCGImageAlphaPremultipliedFirst) | kCGBitmapByteOrder32Little);
        CGColorSpaceRelease(cs);
        if (!c) return NO;
        memcpy(CGBitmapContextGetData(c), b + e.at, len);
        if (!OKSave(c, [dir stringByAppendingFormat:@"/%@@2x.png", @(s).stringByDeletingPathExtension])) return NO;
        made++;
    }
    return made == 82;
}

static NSString *OKGetLook(NSString *dir) {
    NSString *why = nil;
    NSDictionary<NSNumber *, NSData *> *got = OKFetch(^BOOL(OKKind k) { return k == OKLook || k == OKArtwork; }, &why);
    if (!got) return why;
    BOOL ok = YES;
    for (NSNumber *i in got) @autoreleasepool {
        if (kPieces[i.unsignedIntValue].kind == OKArtwork) { ok = ok && OKWriteArt(got[i], dir); continue; }
        id img = CFBridgingRelease(OKDecode(got[i]));
        size_t w = img ? CGImageGetWidth((__bridge CGImageRef)img) : 0, h = img ? CGImageGetHeight((__bridge CGImageRef)img) : 0;
        CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef c = w && h ? CGBitmapContextCreate(NULL, w, h, 8, w * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast) : NULL;
        CGColorSpaceRelease(cs);
        if (c) CGContextDrawImage(c, CGRectMake(0, 0, w, h), (__bridge CGImageRef)img);
        ok = OKSave(c, [dir stringByAppendingFormat:@"/%s@2x.png", kPieces[i.unsignedIntValue].name]) && ok;
    }
    return ok ? nil : @"The images couldn't be saved. Is the phone's storage full?";
}

#ifndef OK_TEST
int main(int argc, char *argv[]) {
    if (argc > 1 && !strcmp(argv[1], "sounds")) @autoreleasepool {
        umask(022);   // mediaserverd reads them as mobile
        [NSFileManager.defaultManager createDirectoryAtPath:OK_SOUNDS_DIR withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *why = OKGetSounds(OK_SOUNDS_DIR);
        [why ? @{ @"error": why } : @{ @"version": @OK_SOUNDS_VERSION } writeToFile:OK_SOUNDS_DIR @"/" OK_SOUNDS_MARK atomically:YES];
        printf("%s\n", why.UTF8String ?: "done");
        return why != nil;
    }
    if (argc > 1 && !strcmp(argv[1], "look")) @autoreleasepool {
        umask(022);   // SpringBoard reads them as mobile
        [NSFileManager.defaultManager createDirectoryAtPath:OK_LOOK_DIR withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *why = OKGetLook(OK_LOOK_DIR);
        [why ? @{ @"error": why } : @{ @"version": @OK_LOOK_VERSION } writeToFile:OK_LOOK_DIR @"/" OK_LOOK_MARK atomically:YES];
        printf("%s\n", why.UTF8String ?: "done");
        return why != nil;
    }
    @autoreleasepool {
        [NSFileManager.defaultManager createDirectoryAtPath:OK_THEMES_DIR withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *why = OKMakeIOS6Theme(OK_THEMES_DIR, OKUsesCelsius());
        if (why) {
            [@{ @"error": why } writeToFile:OK_IOS6_PATH atomically:YES];
            lchown(OK_IOS6_PATH.fileSystemRepresentation, 501, 501);
        } else {
            unlink(OK_IOS6_PATH.fileSystemRepresentation);
        }
        printf("%s\n", why.UTF8String ?: "done");
        return why != nil;
    }
}
#endif
