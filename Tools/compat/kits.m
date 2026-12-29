// Objective-C classes, functions and constants of the media, Health, web and accessory frameworks newer than iOS 16.
#import <UIKit/UIKit.h>
#import <HealthKit/HealthKit.h>
#import <VideoToolbox/VideoToolbox.h>
#import <WebKit/WebKit.h>
#include <objc/runtime.h>

#pragma mark - Constants

#define OUT __attribute__((visibility("default")))
#define C(name, value) const CFStringRef name OUT = CFSTR(value);
#define S(name, value) NSString *const name OUT = value;
S(AVAssetImageGeneratorDynamicRangePolicyMatchSource, @"MatchSource")
S(AVCaptureDeviceTypeMicrophone, @"AVCaptureDeviceTypeBuiltInMicrophone")   // its name on iOS 16
C(kCGColorSpaceCoreMedia709, "kCGColorSpaceITUR_709")
C(kCGImageDestinationEncodeToISOHDR, "kCGImageDestinationEncodeToISOHDR")
C(kCVImageBufferLogTransferFunctionKey, "LogTransferFunction")
C(kIOSurfaceContentHeadroom, "IOSurfaceContentHeadroom")
C(kSecKeyAlgorithmECDSASignatureDigestRFC4754SHA256, "algid:sign:ECDSA:digest-RFC4754:SHA256")
C(kVTCompressionPropertyKey_CalculateMeanSquaredError, "CalculateMeanSquaredError")
C(kVTDecompressionPropertyKey_RequestedMVHEVCVideoLayerIDs, "RequestedMVHEVCVideoLayerIDs")
C(kVTSampleAttachmentQualityMetricsKey_ChromaBlueMeanSquaredError, "ChromaBlueMeanSquaredError")
C(kVTSampleAttachmentQualityMetricsKey_ChromaRedMeanSquaredError, "ChromaRedMeanSquaredError")
C(kVTSampleAttachmentQualityMetricsKey_LumaMeanSquaredError, "LumaMeanSquaredError")
const int kCIFormatRGB10 OUT = 775;

#pragma mark - Video for two eyes, which iOS 16 decodes as ordinary video

typedef struct { uint32_t category, type; uint64_t value; } Tag;
const Tag OKLeft __asm("_kCMTagStereoLeftEye") OUT = { 'eyes', 7, 1 }, OKRight __asm("_kCMTagStereoRightEye") OUT = { 'eyes', 7, 2 };
OUT Boolean okHasTag(CFTypeRef c, Tag t) __asm("_CMTagCollectionContainsTag"); Boolean okHasTag(CFTypeRef c, Tag t) { return false; }
OUT OSStatus okTags(CFTypeRef c, uint32_t k, Tag *t, CFIndex n, CFIndex *found) __asm("_CMTagCollectionGetTagsWithCategory");
OSStatus okTags(CFTypeRef c, uint32_t k, Tag *t, CFIndex n, CFIndex *found) { if (found) *found = 0; return noErr; }
OUT CVPixelBufferRef okTagged(CFTypeRef g, Tag t, CFIndex *i) __asm("_CMTaggedBufferGroupGetCVPixelBufferForTag"); CVPixelBufferRef okTagged(CFTypeRef g, Tag t, CFIndex *i) { return NULL; }
OUT OSStatus okLayers(CMFormatDescriptionRef f, CFArrayRef *a) __asm("_CMVideoFormatDescriptionCopyTagCollectionArray"); OSStatus okLayers(CMFormatDescriptionRef f, CFArrayRef *a) { if (a) *a = NULL; return noErr; }
OUT Boolean okStereo(void) __asm("_VTIsStereoMVHEVCDecodeSupported"); Boolean okStereo(void) { return false; }
typedef void (^Decoded)(OSStatus, VTDecodeInfoFlags, CVImageBufferRef, CFTypeRef, CMTime, CMTime);
OUT OSStatus okDecode(VTDecompressionSessionRef s, CMSampleBufferRef b, VTDecodeFrameFlags f, VTDecodeInfoFlags *i, Decoded done) __asm("_VTDecompressionSessionDecodeFrameWithMultiImageCapableOutputHandler");
OSStatus okDecode(VTDecompressionSessionRef s, CMSampleBufferRef b, VTDecodeFrameFlags f, VTDecodeInfoFlags *i, Decoded done) {
    return VTDecompressionSessionDecodeFrameWithOutputHandler(s, b, f, i, ^(OSStatus e, VTDecodeInfoFlags fl, CVImageBufferRef p, CMTime at, CMTime len) { done(e, fl, p, NULL, at, len); });
}

#pragma mark - Accessories: iOS 16 has no picker for them, so none are found

#define CLASS(name, super) __attribute__((objc_runtime_name(#name), visibility("default"))) @interface OK_##name : super
static NSError *no(NSString *domain, NSInteger code) { return [NSError errorWithDomain:domain code:code userInfo:@{NSLocalizedDescriptionKey: @"Not available on this version of iOS"}]; }
CLASS(ASDiscoveryDescriptor, NSObject)
@property (nonatomic) NSUInteger supportedOptions, bluetoothNameSubstringCompareOptions; @property (nonatomic) uint16_t bluetoothCompanyIdentifier; @property (nonatomic) NSInteger bluetoothRange, wifiAwareServiceRole;
@property (nonatomic, copy) id bluetoothManufacturerDataBlob, bluetoothManufacturerDataMask, bluetoothNameSubstring, bluetoothServiceDataBlob, bluetoothServiceDataMask, bluetoothServiceUUID, SSID, SSIDPrefix, wifiAwareServiceName, wifiAwareModelNameMatch, wifiAwareVendorNameMatch; @end
@implementation OK_ASDiscoveryDescriptor @end
CLASS(ASAccessory, NSObject) @property (nonatomic, readonly) NSInteger state; @property (nonatomic, readonly) NSUUID *bluetoothIdentifier; @property (nonatomic, readonly) NSData *bluetoothTransportBridgingIdentifier;
@property (nonatomic, readonly) NSString *displayName, *SSID; @property (nonatomic, readonly) OK_ASDiscoveryDescriptor *descriptor; @end
@implementation OK_ASAccessory - (NSString *)displayName { return @""; } - (OK_ASDiscoveryDescriptor *)descriptor { return [OK_ASDiscoveryDescriptor new]; } @end
CLASS(ASPickerDisplayItem, NSObject) @property (nonatomic, readonly, copy) NSString *name; @property (nonatomic, readonly) UIImage *productImage; @property (nonatomic, readonly) id descriptor; @property (nonatomic) NSUInteger renameOptions, setupOptions; @end
@implementation OK_ASPickerDisplayItem - (instancetype)initWithName:(NSString *)n productImage:(UIImage *)i descriptor:(id)d { if ((self = [super init])) { _name = [n copy]; _productImage = i; _descriptor = d; } return self; } @end
CLASS(ASAccessoryEvent, NSObject) @property (nonatomic, readonly) NSInteger eventType; @property (nonatomic, readonly) OK_ASAccessory *accessory; @property (nonatomic, readonly) NSError *error; @end
@implementation OK_ASAccessoryEvent - (instancetype)initWithType:(NSInteger)t { if ((self = [super init])) _eventType = t; return self; } @end
CLASS(ASAccessorySession, NSObject) @property (nonatomic, readonly) NSArray *accessories; @property (nonatomic, copy) id pickerDisplaySettings; @end
@implementation OK_ASAccessorySession { dispatch_queue_t _queue; void (^_event)(id); }
- (NSArray *)accessories { return @[]; }
- (void)tell:(NSInteger)type { void (^f)(id) = _event; if (f) dispatch_async(_queue, ^{ f([[OK_ASAccessoryEvent alloc] initWithType:type]); }); }
- (void)refuse:(void (^)(NSError *))done { if (done) dispatch_async(_queue ?: dispatch_get_main_queue(), ^{ done(no(@"ASErrorDomain", 450)); }); }   // the picker isn't available
- (void)activateWithQueue:(dispatch_queue_t)q eventHandler:(void (^)(id))f { _queue = q ?: dispatch_get_main_queue(); _event = [f copy]; [self tell:10]; }
- (void)invalidate { [self tell:11]; _event = nil; }
- (void)showPickerWithCompletionHandler:(id)done { [self refuse:done]; }
- (void)showPickerForDisplayItems:(NSArray *)i completionHandler:(id)done { [self refuse:done]; }
- (void)finishAuthorization:(id)a settings:(id)s completionHandler:(id)done { [self refuse:done]; }
- (void)failAuthorization:(id)a completionHandler:(id)done { [self refuse:done]; }
- (void)removeAccessory:(id)a completionHandler:(id)done { [self refuse:done]; }
- (void)renameAccessory:(id)a options:(NSUInteger)o completionHandler:(id)done { [self refuse:done]; }
- (void)updateAuthorization:(id)a descriptor:(id)d completionHandler:(id)done { [self refuse:done]; }
- (void)updatePickerShowingDiscoveredDisplayItems:(NSArray *)i completionHandler:(id)done { [self refuse:done]; }
- (void)finishPickerDiscovery:(id)done { [self refuse:done]; }
@end

#pragma mark - Health

CLASS(HKStateOfMind, HKSample) @property (nonatomic, readonly) NSInteger kind, valenceClassification; @property (nonatomic, readonly) double valence; @end
@implementation OK_HKStateOfMind @end

#pragma mark - Page dots that go on by themselves

@class OK_UIPageControlProgress;
@protocol OKPageDelegate <NSObject> @optional
- (float)pageControlProgress:(id)p initialProgressForPage:(NSInteger)n;
- (void)pageControlProgressVisibilityDidChange:(id)p;
- (void)pageControlTimerProgressDidChange:(id)p;
- (BOOL)pageControlTimerProgress:(id)p shouldAdvanceToPage:(NSInteger)n;
@end
CLASS(UIPageControlProgress, NSObject) @property (nonatomic, weak) id<OKPageDelegate> delegate; @property (nonatomic) float currentProgress; @property (nonatomic, readonly, getter=isProgressVisible) BOOL progressVisible; @property (nonatomic, weak) UIPageControl *okControl; @end
@implementation OK_UIPageControlProgress - (BOOL)isProgressVisible { return self.okControl.window != nil; } @end
@interface OKPageTick : NSObject @property (nonatomic, weak) id to; @end
@implementation OKPageTick - (void)tick:(CADisplayLink *)l { if (_to) [_to tick:l]; else [l invalidate]; } @end
CLASS(UIPageControlTimerProgress, OK_UIPageControlProgress) @property (nonatomic) BOOL resetsToInitialPageAfterEnd; @property (nonatomic, readonly, getter=isRunning) BOOL running; @property (nonatomic) NSTimeInterval preferredDuration; @end
@implementation OK_UIPageControlTimerProgress { NSMutableDictionary<NSNumber *, NSNumber *> *_durations; CADisplayLink *_link; NSInteger _page; }
- (instancetype)initWithPreferredDuration:(NSTimeInterval)d { if ((self = [super init])) { _preferredDuration = d; _durations = [NSMutableDictionary dictionary]; } return self; }
- (void)setDuration:(NSTimeInterval)d forPage:(NSInteger)p { _durations[@(p)] = @(d); }
- (NSTimeInterval)durationForPage:(NSInteger)p { return _durations[@(p)] ? _durations[@(p)].doubleValue : _preferredDuration; }
- (BOOL)isRunning { return _link != nil; }
- (void)resumeTimer { if (_link) return; OKPageTick *t = [OKPageTick new]; t.to = self; _link = [CADisplayLink displayLinkWithTarget:t selector:@selector(tick:)]; [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes]; }
- (void)pauseTimer { [_link invalidate]; _link = nil; }
- (void)dealloc { [_link invalidate]; }
- (void)tick:(CADisplayLink *)l {
    UIPageControl *c = self.okControl; id<OKPageDelegate> d = self.delegate; if (!c.window) return;
    if (c.currentPage != _page) { _page = c.currentPage; self.currentProgress = [d respondsToSelector:@selector(pageControlProgress:initialProgressForPage:)] ? [d pageControlProgress:self initialProgressForPage:_page] : 0; }
    NSTimeInterval all = [self durationForPage:_page]; if (all <= 0) return;
    self.currentProgress = MIN(1, self.currentProgress + (l.targetTimestamp - l.timestamp) / all);
    if ([d respondsToSelector:@selector(pageControlTimerProgressDidChange:)]) [d pageControlTimerProgressDidChange:self];
    if (self.currentProgress < 1) return;
    NSInteger next = _page + 1;
    if (next >= c.numberOfPages) { if (!_resetsToInitialPageAfterEnd) return [self pauseTimer]; next = 0; }
    self.currentProgress = 0;
    if ([d respondsToSelector:@selector(pageControlTimerProgress:shouldAdvanceToPage:)] && ![d pageControlTimerProgress:self shouldAdvanceToPage:next]) return;
    c.currentPage = _page = next; [c sendActionsForControlEvents:UIControlEventValueChanged];
}
@end

#pragma mark - Web extensions: WebKit here can't run them, so none load

CLASS(WKWebExtension, NSObject) @end @implementation OK_WKWebExtension
+ (void)extensionWithAppExtensionBundle:(NSBundle *)b completionHandler:(void (^)(id, NSError *))f { dispatch_async(dispatch_get_main_queue(), ^{ f(nil, no(@"WKWebExtensionErrorDomain", 1)); }); }
+ (void)extensionWithResourceBaseURL:(NSURL *)u completionHandler:(void (^)(id, NSError *))f { [self extensionWithAppExtensionBundle:nil completionHandler:f]; } @end
CLASS(WKWebExtensionContext, NSObject) @property (nonatomic, readonly) id webExtension; @property (nonatomic, copy) NSURL *baseURL; @property (nonatomic, copy) NSString *uniqueIdentifier, *inspectionName; @property (nonatomic) BOOL inspectable, hasAccessToPrivateData; @end
@implementation OK_WKWebExtensionContext + (instancetype)contextForExtension:(id)e { return [[self alloc] initForExtension:e]; } - (instancetype)initForExtension:(id)e { if ((self = [super init])) { _webExtension = e; _uniqueIdentifier = NSUUID.UUID.UUIDString; } return self; } - (BOOL)isLoaded { return NO; } - (NSArray *)errors { return @[]; } @end
CLASS(WKWebExtensionControllerConfiguration, NSObject) <NSCopying> @property (nonatomic, readonly) BOOL persistent; @property (nonatomic, readonly) NSUUID *identifier; @property (nonatomic, copy) WKWebViewConfiguration *webViewConfiguration; @property (nonatomic) WKWebsiteDataStore *defaultWebsiteDataStore; @end
@implementation OK_WKWebExtensionControllerConfiguration
- (instancetype)initKept:(BOOL)k id:(NSUUID *)i { if ((self = [super init])) { _persistent = k; _identifier = i; } return self; }
+ (instancetype)defaultConfiguration { return [[self alloc] initKept:YES id:nil]; } + (instancetype)nonPersistentConfiguration { return [[self alloc] initKept:NO id:nil]; } + (instancetype)configurationWithIdentifier:(NSUUID *)i { return [[self alloc] initKept:YES id:i]; }
- (BOOL)isPersistent { return _persistent; }
- (WKWebViewConfiguration *)webViewConfiguration { return _webViewConfiguration ?: (_webViewConfiguration = [WKWebViewConfiguration new]); }
- (WKWebsiteDataStore *)defaultWebsiteDataStore { return _defaultWebsiteDataStore ?: _persistent ? WKWebsiteDataStore.defaultDataStore : (_defaultWebsiteDataStore = WKWebsiteDataStore.nonPersistentDataStore); }
- (id)copyWithZone:(NSZone *)z { OK_WKWebExtensionControllerConfiguration *c = [[OK_WKWebExtensionControllerConfiguration alloc] initKept:_persistent id:_identifier]; c.webViewConfiguration = _webViewConfiguration; c.defaultWebsiteDataStore = _defaultWebsiteDataStore; return c; } @end
CLASS(WKWebExtensionController, NSObject) @property (nonatomic, weak) id delegate; @property (nonatomic, readonly, copy) OK_WKWebExtensionControllerConfiguration *configuration; @end
@implementation OK_WKWebExtensionController
- (instancetype)init { return [self initWithConfiguration:OK_WKWebExtensionControllerConfiguration.defaultConfiguration]; } - (instancetype)initWithConfiguration:(id)c { if ((self = [super init])) _configuration = [c copy]; return self; }
- (BOOL)loadExtensionContext:(id)c error:(NSError **)e { if (e) *e = no(@"WKWebExtensionContextErrorDomain", 1); return NO; } - (BOOL)unloadExtensionContext:(id)c error:(NSError **)e { return [self loadExtensionContext:c error:e]; }
- (id)extensionContextForExtension:(id)x { return nil; } - (id)extensionContextForURL:(id)x { return nil; } - (NSSet *)extensions { return NSSet.set; } - (NSSet *)extensionContexts { return NSSet.set; } + (NSSet *)allExtensionDataTypes { return NSSet.set; }
- (void)fetchDataRecordsOfTypes:(id)t completionHandler:(void (^)(NSArray *))f { dispatch_async(dispatch_get_main_queue(), ^{ f(@[]); }); } - (void)fetchDataRecordOfTypes:(id)t forExtensionContext:(id)c completionHandler:(void (^)(id))f { dispatch_async(dispatch_get_main_queue(), ^{ f(nil); }); }
- (void)removeDataOfTypes:(id)t fromDataRecords:(id)r completionHandler:(void (^)(void))f { dispatch_async(dispatch_get_main_queue(), f); }
- (void)didOpenWindow:(id)w {} - (void)didCloseWindow:(id)w {} - (void)didFocusWindow:(id)w {} - (void)didOpenTab:(id)t {} - (void)didCloseTab:(id)t windowIsClosing:(BOOL)c {} - (void)didActivateTab:(id)t previousActiveTab:(id)p {} - (void)didSelectTabs:(id)t {} - (void)didDeselectTabs:(id)t {}
- (void)didMoveTab:(id)t fromIndex:(NSUInteger)i inWindow:(id)w {} - (void)didReplaceTab:(id)t withTab:(id)n {} - (void)didChangeTabProperties:(NSUInteger)p forTab:(id)t {} @end
CLASS(WKWebExtensionMatchPattern, NSObject) <NSCopying> @property (nonatomic, readonly, copy) NSString *string, *scheme, *host, *path; @end
@implementation OK_WKWebExtensionMatchPattern
+ (void)registerCustomURLScheme:(NSString *)s {} + (instancetype)allURLsMatchPattern { return [self matchPatternWithString:@"<all_urls>"]; } + (instancetype)allHostsAndSchemesMatchPattern { return [self matchPatternWithString:@"*://*/*"]; }
+ (instancetype)matchPatternWithString:(NSString *)s { return [[self alloc] initWithString:s error:nil]; } + (instancetype)matchPatternWithScheme:(NSString *)s host:(NSString *)h path:(NSString *)p { return [[self alloc] initWithScheme:s host:h path:p error:nil]; }
- (instancetype)initWithScheme:(NSString *)s host:(NSString *)h path:(NSString *)p error:(NSError **)e { return [self initWithString:[NSString stringWithFormat:@"%@://%@%@", s, h, p] error:e]; }
- (instancetype)initWithString:(NSString *)s error:(NSError **)e {
    NSTextCheckingResult *m = [[NSRegularExpression regularExpressionWithPattern:@"^(\\*|[a-z][a-z0-9+.-]*)://(\\*|(?:\\*\\.)?[^/*]*)(/.*)$" options:1 error:nil] firstMatchInString:s ?: @"" options:0 range:NSMakeRange(0, s.length)];
    if (!m && ![s isEqual:@"<all_urls>"]) { if (e) *e = no(@"WKWebExtensionMatchPatternErrorDomain", 1); return nil; }
    if ((self = [super init])) { _string = [s copy]; if (m) { _scheme = [s substringWithRange:[m rangeAtIndex:1]]; _host = [s substringWithRange:[m rangeAtIndex:2]]; _path = [s substringWithRange:[m rangeAtIndex:3]]; } } return self; }
- (BOOL)matchesAllURLs { return !_scheme; } - (BOOL)matchesAllHosts { return !_scheme || [_host isEqual:@"*"]; }
- (BOOL)matchesURL:(NSURL *)u { NSString *s = u.scheme.lowercaseString, *h = u.host.lowercaseString ?: @""; if (!s) return NO; BOOL web = [s hasPrefix:@"http"] || [s hasPrefix:@"ws"]; if (!_scheme) return web || u.isFileURL;
    if (![_scheme isEqual:@"*"] ? ![_scheme isEqual:s] : !web) return NO; NSString *w = _host.lowercaseString;
    if ([w hasPrefix:@"*."] ? ![h isEqual:[w substringFromIndex:2]] && ![h hasSuffix:[w substringFromIndex:1]] : ![w isEqual:@"*"] && ![w isEqual:h]) return NO;
    NSString *p = u.path.length ? u.path : @"/"; if (u.query) p = [p stringByAppendingFormat:@"?%@", u.query];
    NSString *r = [[NSRegularExpression escapedPatternForString:_path] stringByReplacingOccurrencesOfString:@"\\*" withString:@".*"];
    return [p rangeOfString:[NSString stringWithFormat:@"^%@$", r] options:NSRegularExpressionSearch].length > 0; }
- (BOOL)matchesURL:(NSURL *)u options:(NSUInteger)o { return [self matchesURL:u]; } - (BOOL)isEqual:(id)x { return [x isKindOfClass:self.class] && [[x string] isEqual:_string]; } - (NSUInteger)hash { return _string.hash; } - (id)copyWithZone:(NSZone *)z { return self; } @end

#pragma mark - Where they are set

static void property(Class c, NSString *get, NSString *set, void (^changed)(id me, id value)) {   // only where iOS doesn't have it
    static NSMutableSet *keys; keys = keys ?: [NSMutableSet set]; [keys addObject:get]; const void *key = (__bridge void *)[keys member:get];
    if (!c || [c instancesRespondToSelector:NSSelectorFromString(set)]) return;
    class_addMethod(c, NSSelectorFromString(get), imp_implementationWithBlock(^id(id me) { return objc_getAssociatedObject(me, key); }), "@@:");
    class_addMethod(c, NSSelectorFromString(set), imp_implementationWithBlock(^(id me, id v) { objc_setAssociatedObject(me, key, v, OBJC_ASSOCIATION_RETAIN); if (changed) changed(me, v); }), "v@:@");
}
static void method(Class c, NSString *name, const char *types, id block) { SEL s = NSSelectorFromString(name); if (c && !class_getInstanceMethod(c, s)) class_addMethod(c, s, imp_implementationWithBlock(block), types); }
__attribute__((constructor)) static void kits(void) {
    // Mindful minutes are the nearest thing iOS 16 keeps, and asking for the same type twice asks once.
    method(object_getClass(HKObjectType.class), @"stateOfMindType", "@@:", ^id(id me) { return [HKObjectType categoryTypeForIdentifier:HKCategoryTypeIdentifierMindfulSession]; });
    for (NSString *k in @[ @"Kind:", @"Label:", @"Association:" ]) method(object_getClass(HKQuery.class), [@"predicateForStatesOfMindWith" stringByAppendingString:k], "@@:q", ^id(id me, NSInteger n) { return [NSPredicate predicateWithValue:NO]; });
    method(object_getClass(HKQuery.class), @"predicateForStatesOfMindWithValence:operatorType:", "@@:dQ", ^id(id me, double v, NSUInteger o) { return [NSPredicate predicateWithValue:NO]; });
    method(CIImage.class, @"contentHeadroom", "f@:", ^float(id me) { return 1; });
    property(WKWebViewConfiguration.class, @"webExtensionController", @"setWebExtensionController:", nil);
    property(NSClassFromString(@"UIPageControl"), @"progress", @"setProgress:", ^(id me, OK_UIPageControlProgress *p) { if ([p isKindOfClass:OK_UIPageControlProgress.class]) p.okControl = me; });
}
