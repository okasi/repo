// Objective-C classes, methods and constants newer than iOS 16.
#import <mach-o/getsect.h>
#import <UIKit/UIKit.h>
#import <AVFAudio/AVFAudio.h>
#import <Accelerate/Accelerate.h>
#import <JavaScriptCore/JavaScriptCore.h>
#import <ImageIO/ImageIO.h>
#import <Vision/Vision.h>
#include <objc/runtime.h>
#include <objc/message.h>
#include <os/log.h>
#include <ctype.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdatomic.h>

#pragma mark - Constants

#define S(name, value) NSString *const name __attribute__((visibility("default"))) = value;
#define C(name, value) const CFStringRef name __attribute__((visibility("default"))) = CFSTR(value);
S(SFSpeechErrorDomain, @"SFSpeechErrorDomain")
S(AVAudioSessionRenderingModeChangeNotification, @"AVAudioSessionRenderingModeChangeNotification")
S(AVAudioSessionRenderingModeNewRenderingModeKey, @"AVAudioSessionRenderingModeNewRenderingModeKey")
S(HKQuantityTypeIdentifierCrossCountrySkiingSpeed, @"HKQuantityTypeIdentifierCrossCountrySkiingSpeed")
S(HKQuantityTypeIdentifierCyclingCadence, @"HKQuantityTypeIdentifierCyclingCadence")
S(HKQuantityTypeIdentifierCyclingFunctionalThresholdPower, @"HKQuantityTypeIdentifierCyclingFunctionalThresholdPower")
S(HKQuantityTypeIdentifierCyclingPower, @"HKQuantityTypeIdentifierCyclingPower")
S(HKQuantityTypeIdentifierCyclingSpeed, @"HKQuantityTypeIdentifierCyclingSpeed")
S(HKQuantityTypeIdentifierDistanceCrossCountrySkiing, @"HKQuantityTypeIdentifierDistanceCrossCountrySkiing")
S(HKQuantityTypeIdentifierDistancePaddleSports, @"HKQuantityTypeIdentifierDistancePaddleSports")
S(HKQuantityTypeIdentifierDistanceRowing, @"HKQuantityTypeIdentifierDistanceRowing")
S(HKQuantityTypeIdentifierDistanceSkatingSports, @"HKQuantityTypeIdentifierDistanceSkatingSports")
S(HKQuantityTypeIdentifierEstimatedWorkoutEffortScore, @"HKQuantityTypeIdentifierEstimatedWorkoutEffortScore")
S(HKQuantityTypeIdentifierPaddleSportsSpeed, @"HKQuantityTypeIdentifierPaddleSportsSpeed")
S(HKQuantityTypeIdentifierPhysicalEffort, @"HKQuantityTypeIdentifierPhysicalEffort")
S(HKQuantityTypeIdentifierRowingSpeed, @"HKQuantityTypeIdentifierRowingSpeed")
S(HKQuantityTypeIdentifierWorkoutEffortScore, @"HKQuantityTypeIdentifierWorkoutEffortScore")
S(NSAdaptiveImageGlyphAttributeName, @"NSAdaptiveImageGlyph")
S(UIAccessibilityPriorityHigh, @"UIAccessibilityPriorityHigh")
S(UIAccessibilityPriorityLow, @"UIAccessibilityPriorityLow")
S(UIAccessibilitySpeechAttributeAnnouncementPriority, @"UIAccessibilitySpeechAttributeAnnouncementPriority")
// The largest style iOS 16 has; UIFont raises an exception for names it doesn't know.
S(UIFontTextStyleExtraLargeTitle, @"UICTFontTextStyleTitle0")
S(UIFontTextStyleExtraLargeTitle2, @"UICTFontTextStyleTitle0")
C(kCGImageAuxiliaryDataTypeISOGainMap, "kCGImageAuxiliaryDataTypeISOGainMap")
C(kCGImageSourceDecodeRequest, "kCGImageSourceDecodeRequest")
C(kCGImageSourceDecodeToHDR, "kCGImageSourceDecodeToHDR")
S(kCIImageExpandToHDR, @"kCIImageExpandToHDR")
S(AVCaptureDeviceTypeExternal, @"AVCaptureDeviceTypeExternal")
S(AVURLAssetOverrideMIMETypeKey, @"AVURLAssetOverrideMIMETypeKey")
S(HKQuantityTypeIdentifierTimeInDaylight, @"HKQuantityTypeIdentifierTimeInDaylight")
S(UITextContentTypeCreditCardExpiration, @"cc-exp")
S(UITextContentTypeCreditCardName, @"cc-name")
S(UITextContentTypeCreditCardSecurityCode, @"cc-csc")
S(AVAudioApplicationInputMuteStateChangeNotification, @"AVAudioApplicationInputMuteStateChangeNotification")
S(AVAudioApplicationMuteStateKey, @"AVAudioApplicationMuteStateKey")
S(UITextContentTypeCreditCardExpirationMonth, @"cc-exp-month")
S(UITextContentTypeCreditCardExpirationYear, @"cc-exp-year")
S(UITextContentTypeCreditCardFamilyName, @"cc-family-name")
S(UITextContentTypeCreditCardGivenName, @"cc-given-name")
S(UITextContentTypeCreditCardMiddleName, @"cc-additional-name")
S(UITextContentTypeCreditCardType, @"cc-type")
S(UITextContentTypeBirthdate, @"bday")
S(UITextContentTypeBirthdateDay, @"bday-day")
S(UITextContentTypeBirthdateMonth, @"bday-month")
S(UITextContentTypeBirthdateYear, @"bday-year")
S(UITextContentTypeCellularEID, @"cellular-eid")
S(UITextContentTypeCellularIMEI, @"cellular-imei")
S(UIAccessibilityPriorityDefault, @"UIAccessibilityPriorityDefault")
S(AVAudioSessionPortContinuityMicrophone, @"ContinuityMicrophone")
S(UIMenuAutoFill, @"com.apple.menu.auto-fill")
C(kCGImageAuxiliaryDataInfoColorSpace, "kCGImageAuxiliaryDataInfoColorSpace")
const NSInteger NSDeviceCertificationiPhonePerformanceGaming __attribute__((visibility("default"))) = 1;
const uint64_t UIAccessibilityTraitToggleButton __attribute__((visibility("default"))) = 1ull << 0;   // read out as a button

#define N(name, value) const CGFloat name __attribute__((visibility("default"))) = value;
N(UICollectionLayoutSectionOrthogonalScrollingDecelerationRateAutomatic, 0) N(UICollectionLayoutSectionOrthogonalScrollingDecelerationRateNormal, 0.998) N(UICollectionLayoutSectionOrthogonalScrollingDecelerationRateFast, 0.99)

#pragma mark - Images: iOS 16 shows them in standard range

BOOL CGImageContainsImageSpecificToneMappingMetadata(CGImageRef i) { return NO; }
float CGImageGetContentHeadroom(CGImageRef i) { return 1; }
CGImageRef CGImageCreateCopyWithContentHeadroom(float h, CGImageRef i) { return CGImageCreateCopy(i); }

// A blur or the like: two passes, the rows' results kept as numbers with a fraction.
vImage_Error vImageSepConvolve_ARGB8888(const vImage_Buffer *src, const vImage_Buffer *dest, void *temp, vImagePixelCount ox, vImagePixelCount oy,
                                        const float *kx, uint32_t nx, const float *ky, uint32_t ny, float bias, const Pixel_8888 back, vImage_Flags flags) {
    if (flags & kvImageGetTempBufferSize) return 0;
    long w = dest->width, h = dest->height, sw = src->width, sh = src->height, rx = nx / 2, ry = ny / 2; BOOL extend = !(flags & kvImageBackgroundColorFill);
    if (!w || !h) return kvImageNoError;
    float *mid = malloc((h + 2 * ry) * w * 4 * sizeof(float)); if (!mid) return kvImageMemoryAllocationError;
    dispatch_apply(h + 2 * ry, DISPATCH_APPLY_AUTO, ^(size_t j) {
        long y = (long)j - ry + (long)oy; float *o = mid + j * w * 4; BOOL out = y < 0 || y >= sh;
        const uint8_t *row = (uint8_t *)src->data + MIN(MAX(y, 0), sh - 1) * src->rowBytes;
        for (long x = 0; x < w; x++) for (int c = 0; c < 4; c++) {
            float t = 0;
            for (long k = 0; k < nx; k++) { long at = x + (long)ox + k - rx; t += kx[k] * (!extend && (out || at < 0 || at >= sw) ? back[c] : row[MIN(MAX(at, 0), sw - 1) * 4 + c]); }
            o[x * 4 + c] = t;
        }
    });
    dispatch_apply(h, DISPATCH_APPLY_AUTO, ^(size_t y) {
        uint8_t *o = (uint8_t *)dest->data + y * dest->rowBytes, keep = (flags & kvImageLeaveAlphaUnchanged) != 0;
        for (long i = 0; i < w * 4; i++) {
            if (keep && !(i & 3)) continue;
            float t = bias; for (long k = 0; k < ny; k++) t += ky[k] * mid[(y + k) * w * 4 + i];
            o[i] = MIN(MAX(t + 0.5f, 0), 255);
        }
    });
    free(mid); return kvImageNoError;
}

#pragma mark - JavaScript's large whole numbers

static JSValueRef big(JSContextRef c, JSValueRef v, JSValueRef *e) {
    JSStringRef n = JSStringCreateWithUTF8CString("BigInt"); JSValueRef f = JSObjectGetProperty(c, JSContextGetGlobalObject(c), n, e); JSStringRelease(n);
    JSObjectRef o = f ? JSValueToObject(c, f, e) : NULL; return o ? JSObjectCallAsFunction(c, o, NULL, 1, &v, e) : NULL;
}
JSValueRef JSBigIntCreateWithString(JSContextRef c, JSStringRef s, JSValueRef *e) { return big(c, JSValueMakeString(c, s), e); }
JSValueRef JSBigIntCreateWithInt64(JSContextRef c, int64_t n, JSValueRef *e) {
    char t[24]; snprintf(t, sizeof t, "%lld", n); JSStringRef s = JSStringCreateWithUTF8CString(t); JSValueRef r = JSBigIntCreateWithString(c, s, e); JSStringRelease(s); return r;
}
int64_t JSValueToInt64(JSContextRef c, JSValueRef v, JSValueRef *e) {
    if (JSValueIsNumber(c, v)) { double d = JSValueToNumber(c, v, e); return !isfinite(d) ? 0 : d >= 0x1p63 ? INT64_MAX : d < -0x1p63 ? INT64_MIN : (int64_t)d; }
    JSStringRef s = JSValueToStringCopy(c, v, e); if (!s) return 0;
    char t[64]; JSStringGetUTF8CString(s, t, sizeof t); JSStringRelease(s); return strtoll(t, NULL, 10);
}
JSRelationCondition JSValueCompareInt64(JSContextRef c, JSValueRef v, int64_t n, JSValueRef *e) {
    if (JSValueIsNumber(c, v)) { double d = JSValueToNumber(c, v, e); if (isnan(d)) return kJSRelationConditionUndefined; if (fabs(d) >= 0x1p63) return d > 0 ? kJSRelationConditionGreaterThan : kJSRelationConditionLessThan; if (d != trunc(d) && (int64_t)d == n) return d > n ? kJSRelationConditionGreaterThan : kJSRelationConditionLessThan; }
    int64_t a = JSValueToInt64(c, v, e); return a == n ? kJSRelationConditionEqual : a > n ? kJSRelationConditionGreaterThan : kJSRelationConditionLessThan;
}

#pragma mark - Classes

#define CLASS(name) __attribute__((objc_runtime_name(#name), visibility("default"))) @interface OK_##name : NSObject
CLASS(AVAudioApplication) @end
@implementation OK_AVAudioApplication
+ (instancetype)sharedInstance { static id s; static dispatch_once_t o; dispatch_once(&o, ^{ s = [self new]; }); return s; }
- (NSInteger)recordPermission { return (NSInteger)AVAudioSession.sharedInstance.recordPermission; }   // same values
+ (void)requestRecordPermissionWithCompletionHandler:(void (^)(BOOL))h { [AVAudioSession.sharedInstance requestRecordPermission:h]; }
- (BOOL)isInputMuted { return NO; }
- (BOOL)setInputMuted:(BOOL)m error:(NSError **)e { return YES; }
- (BOOL)setInputMuteStateChangeHandler:(id)h error:(NSError **)e { return YES; }
@end

CLASS(NSAdaptiveImageGlyph) @end @implementation OK_NSAdaptiveImageGlyph + (id)contentType { return nil; } @end
CLASS(UITextLoupeSession) @end @implementation OK_UITextLoupeSession   // the magnifier is optional: no session, none shown
+ (instancetype)beginLoupeSessionAtPoint:(CGPoint)p fromSelectionWidgetView:(id)w inView:(id)v { return nil; } @end
CLASS(UIImageReaderConfiguration) @property (nonatomic) BOOL prefersHighDynamicRange, preparesImagesForDisplay; @property (nonatomic) CGSize preferredThumbnailSize; @property (nonatomic) CGFloat pixelsPerInch; @end
@implementation OK_UIImageReaderConfiguration - (id)copyWithZone:(NSZone *)z { OK_UIImageReaderConfiguration *c = [OK_UIImageReaderConfiguration new]; c.prefersHighDynamicRange = _prefersHighDynamicRange; c.preparesImagesForDisplay = _preparesImagesForDisplay; c.preferredThumbnailSize = _preferredThumbnailSize; c.pixelsPerInch = _pixelsPerInch; return c; } @end
CLASS(UIImageReader) @property (nonatomic, copy) OK_UIImageReaderConfiguration *configuration; @end
@implementation OK_UIImageReader
+ (instancetype)readerWithConfiguration:(id)c { OK_UIImageReader *r = [self new]; r.configuration = c; return r; }
+ (instancetype)defaultReader { return [self readerWithConfiguration:[OK_UIImageReaderConfiguration new]]; }
- (UIImage *)ready:(UIImage *)i { CGSize t = _configuration.preferredThumbnailSize; return !i ? nil : t.width > 0 && t.height > 0 ? [i imageByPreparingThumbnailOfSize:t] ?: i : _configuration.preparesImagesForDisplay ? i.imageByPreparingForDisplay ?: i : i; }
- (UIImage *)imageWithContentsOfFileURL:(NSURL *)u { return [self ready:[UIImage imageWithContentsOfFile:u.path]]; }
- (UIImage *)imageWithData:(NSData *)d { return [self ready:d ? [UIImage imageWithData:d] : nil]; }
- (void)imageWithContentsOfFileURL:(NSURL *)u completion:(void (^)(UIImage *))f { dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ f([self imageWithContentsOfFileURL:u]); }); }
- (void)imageWithData:(NSData *)d completion:(void (^)(UIImage *))f { dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ f([self imageWithData:d]); }); }
@end
CLASS(UICollectionLayoutSectionOrthogonalScrollingProperties) @property (nonatomic) CGFloat decelerationRate; @property (nonatomic) NSInteger bounce; @end   // iOS 16 always scrolls its own way
@implementation OK_UICollectionLayoutSectionOrthogonalScrollingProperties - (id)copyWithZone:(NSZone *)z { return self; } @end
CLASS(MXCrashDiagnosticObjectiveCExceptionReason) @end @implementation OK_MXCrashDiagnosticObjectiveCExceptionReason @end
CLASS(UITextItemMenuConfiguration) @end
@implementation OK_UITextItemMenuConfiguration
+ (instancetype)configurationWithMenu:(id)m { return [self new]; }
+ (instancetype)configurationWithPreview:(id)p menu:(id)m { return [self new]; }
@end
CLASS(UIZoomTransitionOptions) @property (copy) id alignmentRectProvider; @property (copy) id interactiveDismissShouldBegin; @property (copy) id dimmingColor; @property (copy) id dimmingVisualEffect; @end
@implementation OK_UIZoomTransitionOptions @end
CLASS(UIViewControllerTransition) @end
@implementation OK_UIViewControllerTransition
+ (instancetype)zoomWithOptions:(id)o sourceViewProvider:(id)p { return [self new]; }
+ (instancetype)coverVerticalTransition { return [self new]; } + (instancetype)flipHorizontalTransition { return [self new]; }
+ (instancetype)crossDissolveTransition { return [self new]; } + (instancetype)partialCurlTransition { return [self new]; }
@end
CLASS(ASWebAuthenticationSessionCallback) @property (copy) NSString *scheme, *host, *path; @end
@implementation OK_ASWebAuthenticationSessionCallback
+ (instancetype)callbackWithCustomScheme:(NSString *)s { OK_ASWebAuthenticationSessionCallback *c = [self new]; c.scheme = s; return c; }
+ (instancetype)callbackWithHTTPSHost:(NSString *)h path:(NSString *)p { OK_ASWebAuthenticationSessionCallback *c = [self new]; c.scheme = @"https"; c.host = h; c.path = p; return c; }
- (BOOL)matchesURL:(NSURL *)u { return [u.scheme.lowercaseString isEqual:_scheme.lowercaseString] && (!_host || [u.host isEqual:_host]) && (!_path || [u.path hasPrefix:_path]); }
@end
#define TRAIT(name) CLASS(name) @end @implementation OK_##name @end
TRAIT(UITraitAccessibilityContrast) TRAIT(UITraitDisplayScale) TRAIT(UITraitLayoutDirection) TRAIT(UITraitLegibilityWeight)
TRAIT(UITraitHorizontalSizeClass) TRAIT(UITraitVerticalSizeClass) TRAIT(UITraitUserInterfaceLevel) TRAIT(PKToolPickerItem)
TRAIT(UITraitActiveAppearance) TRAIT(UITraitDisplayGamut) TRAIT(UITraitForceTouchCapability) TRAIT(UITraitImageDynamicRange) TRAIT(UITraitListEnvironment)
TRAIT(UITraitSceneCaptureState) TRAIT(UITraitToolbarItemPresentationSize) TRAIT(UITraitTypesettingLanguage) TRAIT(UITraitUserInterfaceIdiom)
CLASS(ASSettingsHelper) @end
@implementation OK_ASSettingsHelper
+ (void)openCredentialProviderAppSettingsWithCompletionHandler:(void (^)(NSError *))h { [UIApplication.sharedApplication openURL:[NSURL URLWithString:UIApplicationOpenSettingsURLString] options:@{} completionHandler:^(BOOL ok) { if (h) h(nil); }]; }
@end
__attribute__((objc_runtime_name("PKToolPickerInkingItem"), visibility("default"))) @interface OK_PKToolPickerInkingItem : OK_PKToolPickerItem @end @implementation OK_PKToolPickerInkingItem @end
__attribute__((objc_runtime_name("PKToolPickerEraserItem"), visibility("default"))) @interface OK_PKToolPickerEraserItem : OK_PKToolPickerItem @end @implementation OK_PKToolPickerEraserItem @end
__attribute__((objc_runtime_name("PKToolPickerLassoItem"), visibility("default"))) @interface OK_PKToolPickerLassoItem : OK_PKToolPickerItem @end @implementation OK_PKToolPickerLassoItem @end
CLASS(MXSignpostRecord) @end @implementation OK_MXSignpostRecord @end
__attribute__((objc_runtime_name("UIStandardTextCursorView"), visibility("default"))) @interface OK_UIStandardTextCursorView : UIView @property (nonatomic, getter=isBlinking) BOOL blinking; @end
@implementation OK_UIStandardTextCursorView - (void)resetBlinkAnimation {} - (void)tintColorDidChange { [super tintColorDidChange]; self.backgroundColor = self.tintColor; } @end
// The volume buttons as a shutter: iOS 16 has no say in them, so they change the volume.
CLASS(AVCaptureEventInteraction) <UIInteraction> @property (nonatomic, weak) UIView *view; @property (nonatomic, getter=isEnabled) BOOL enabled; @end
@implementation OK_AVCaptureEventInteraction
- (instancetype)initWithEventHandler:(id)h { return [self init]; } - (instancetype)initWithPrimaryEventHandler:(id)h secondaryEventHandler:(id)s { return [self init]; }
- (void)willMoveToView:(UIView *)v {} - (void)didMoveToView:(UIView *)v { _view = v; }
@end

// Pointer effects and shapes: nothing shows them without a pointer.
CLASS(UIShape) <NSCopying> @end
@implementation OK_UIShape
- (id)copyWithZone:(NSZone *)z { return self; } - (id)shapeByApplyingInsets:(UIEdgeInsets)i { return self; } - (id)shapeByApplyingInset:(CGFloat)i { return self; }
+ (instancetype)rectShape { return [self new]; } + (instancetype)capsuleShape { return [self new]; } + (instancetype)circleShape { return [self new]; }
+ (instancetype)rectShapeWithCornerRadius:(CGFloat)r { return [self new]; } + (instancetype)rectShapeWithCornerRadius:(CGFloat)r cornerCurve:(NSInteger)c { return [self new]; }
+ (instancetype)rectShapeWithCornerRadius:(CGFloat)r cornerCurve:(NSInteger)c maskedCorners:(NSUInteger)m { return [self new]; }
+ (instancetype)fixedRectShapeWithRect:(CGRect)f { return [self new]; } + (instancetype)fixedRectShapeWithRect:(CGRect)f cornerRadius:(CGFloat)r { return [self new]; }
+ (instancetype)fixedRectShapeWithRect:(CGRect)f cornerRadius:(CGFloat)r cornerCurve:(NSInteger)c maskedCorners:(NSUInteger)m { return [self new]; }
+ (instancetype)shapeWithBezierPath:(id)p { return [self new]; } + (instancetype)shapeWithProvider:(id)p { return [self new]; }
@end
#define EFFECT(name) CLASS(name) <NSCopying> @end @implementation OK_##name + (instancetype)effect { return [self new]; } - (id)copyWithZone:(NSZone *)z { return self; } @end
EFFECT(UIHoverAutomaticEffect) EFFECT(UIHoverHighlightEffect) EFFECT(UIHoverLiftEffect)
CLASS(UIHoverStyle) <NSCopying> @property (strong) id effect, shape; @property (getter=isEnabled) BOOL enabled; @end
@implementation OK_UIHoverStyle
+ (instancetype)styleWithEffect:(id)e shape:(id)s { OK_UIHoverStyle *h = [self new]; h.effect = e; h.shape = s; h.enabled = YES; return h; }
+ (instancetype)styleWithShape:(id)s { return [self styleWithEffect:[OK_UIHoverAutomaticEffect new] shape:s]; } + (instancetype)automaticStyle { return [self styleWithShape:nil]; }
- (id)copyWithZone:(NSZone *)z { OK_UIHoverStyle *h = [OK_UIHoverStyle styleWithEffect:_effect shape:_shape]; h.enabled = _enabled; return h; }
@end
id ok_hover_style(void) NS_RETURNS_RETAINED { return [OK_UIHoverStyle automaticStyle]; }

// A second window: iPhones don't have one, so these are only ever made.
CLASS(UISceneSessionActivationRequest) <NSCopying> @property (copy) NSString *role; @property (strong) id session, userActivity; @property (copy) id options; @end
@implementation OK_UISceneSessionActivationRequest
+ (instancetype)request { return [self requestWithRole:UIWindowSceneSessionRoleApplication]; }
+ (instancetype)requestWithRole:(NSString *)r { OK_UISceneSessionActivationRequest *q = [self new]; q.role = r; return q; }
+ (instancetype)requestWithSession:(UISceneSession *)s { OK_UISceneSessionActivationRequest *q = [self requestWithRole:s.role]; q.session = s; return q; }
- (id)copyWithZone:(NSZone *)z { OK_UISceneSessionActivationRequest *q = [OK_UISceneSessionActivationRequest requestWithRole:_role]; q.session = _session; q.userActivity = _userActivity; q.options = _options; return q; }
@end
CLASS(UIWindowSceneProminentPlacement) <NSCopying> @end
@implementation OK_UIWindowSceneProminentPlacement + (instancetype)prominentPlacement { return [self new]; } - (id)copyWithZone:(NSZone *)z { return self; } @end

// How one symbol turns into the next. The new one just appears.
CLASS(NSSymbolReplaceContentTransition) <NSCopying> @end
@implementation OK_NSSymbolReplaceContentTransition
+ (instancetype)transition { return [self new]; } + (instancetype)replaceDownUpTransition { return [self new]; } + (instancetype)replaceUpUpTransition { return [self new]; } + (instancetype)replaceOffUpTransition { return [self new]; }
+ (id)magicTransitionWithFallback:(id)f { return f; } - (id)transitionWithByLayer { return self; } - (id)transitionWithWholeSymbol { return self; } - (id)copyWithZone:(NSZone *)z { return self; }
@end

// A passkey to offer above the keyboard. iOS 16 only offers passwords, so it isn't kept.
CLASS(ASPasskeyCredentialIdentity) <NSCopying, NSSecureCoding> @property (copy) NSString *relyingPartyIdentifier, *userName, *recordIdentifier; @property (copy) NSData *credentialID, *userHandle; @property NSInteger rank; @end
@implementation OK_ASPasskeyCredentialIdentity
+ (BOOL)supportsSecureCoding { return YES; } - (void)encodeWithCoder:(NSCoder *)c {} - (instancetype)initWithCoder:(NSCoder *)c { return nil; } - (id)copyWithZone:(NSZone *)z { return self; }
- (instancetype)initWithRelyingPartyIdentifier:(NSString *)r userName:(NSString *)u credentialID:(NSData *)c userHandle:(NSData *)h recordIdentifier:(NSString *)i {
    if ((self = [super init])) { _relyingPartyIdentifier = [r copy]; _userName = [u copy]; _credentialID = [c copy]; _userHandle = [h copy]; _recordIdentifier = [i copy]; } return self; }
+ (instancetype)identityWithRelyingPartyIdentifier:(NSString *)r userName:(NSString *)u credentialID:(NSData *)c userHandle:(NSData *)h recordIdentifier:(NSString *)i { return [[self alloc] initWithRelyingPartyIdentifier:r userName:u credentialID:c userHandle:h recordIdentifier:i]; }
- (NSString *)user { return _userName; } - (id)serviceIdentifier { Class c = NSClassFromString(@"ASCredentialServiceIdentifier"); return [[c alloc] performSelector:@selector(initWithIdentifier:type:) withObject:_relyingPartyIdentifier withObject:nil]; }
@end

// Items of a half, a third and so on of the width, with space between them: newer iOS makes them that much narrower, iOS 16 puts
// one fewer in each row (Brave's tabs). Asked for a number of items instead, iOS 16 makes room for the space too.
static void addGroups(void) {
    Method m = class_getClassMethod(NSCollectionLayoutGroup.class, @selector(horizontalGroupWithLayoutSize:subitems:)); id (*o)(id, SEL, id, NSArray *) = (void *)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^id(id me, NSCollectionLayoutSize *size, NSArray<NSCollectionLayoutItem *> *items) {
        NSCollectionLayoutDimension *w = items.count == 1 ? items[0].layoutSize.widthDimension : nil;
        if (w.isFractionalWidth && w.dimension > 0 && w.dimension <= 0.5) {
            double n = 1 / w.dimension;
            if (fabs(n - round(n)) < 0.001) return [NSCollectionLayoutGroup horizontalGroupWithLayoutSize:size subitem:items[0] count:(NSInteger)round(n)];
        }
        return o(me, @selector(horizontalGroupWithLayoutSize:subitems:), size, items);
    }));
}

// What a password manager offers above the keyboard: iOS 17 takes passwords and passkeys together, iOS 16 passwords alone.
static NSArray *onlyPasswords(NSArray *a) { Class c = NSClassFromString(@"ASPasswordCredentialIdentity"); return [a filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id o, id _) { return [o isKindOfClass:c]; }]]; }
static void addPasswordStore(void) {
    Class c = NSClassFromString(@"ASCredentialIdentityStore"); if (!c) return;
    for (NSArray *p in @[ @[ @"replaceCredentialIdentityEntries:completion:", @"replaceCredentialIdentitiesWithIdentities:completion:" ], @[ @"saveCredentialIdentityEntries:completion:", @"saveCredentialIdentities:completion:" ],
                          @[ @"removeCredentialIdentityEntries:completion:", @"removeCredentialIdentities:completion:" ] ]) {
        SEL to = NSSelectorFromString(p[1]); if (![c instancesRespondToSelector:to]) continue;
        class_addMethod(c, NSSelectorFromString(p[0]), imp_implementationWithBlock(^(id me, NSArray *a, id done) { ((void (*)(id, SEL, id, id))objc_msgSend)(me, to, onlyPasswords(a), done); }), "v@:@@?");
    }
}

CLASS(MLNeuralEngineComputeDevice) @end @implementation OK_MLNeuralEngineComputeDevice @end
NSArray *MLAllComputeDevices(void) { return @[]; }
BOOL AXAssistiveAccessEnabled(void) { return NO; }
// Proxies for one web view or session: iOS 16 has only the phone's own.
id nw_proxy_config_create_http_connect(id endpoint, id tls) NS_RETURNS_RETAINED { return [NSObject new]; }
void nw_proxy_config_add_match_domain(id config, const char *domain) {}
void nw_proxy_config_add_excluded_domain(id config, const char *domain) {}
void nw_proxy_config_clear_match_domains(id config) {}
void nw_proxy_config_clear_excluded_domains(id config) {}
void nw_proxy_config_set_failover_allowed(id config, bool allowed) {}
id nw_relay_hop_create(id http3, id http2, id tls) NS_RETURNS_RETAINED { return [NSObject new]; }
id nw_proxy_config_create_relay(id first, id second) NS_RETURNS_RETAINED { return [NSObject new]; }
BOOL AXAnimatedImagesEnabled(void) { return YES; }
NSData *UIImageHEICRepresentation(UIImage *i) {
    NSMutableData *d = [NSMutableData data]; CGImageDestinationRef to = i.CGImage ? CGImageDestinationCreateWithData((__bridge CFMutableDataRef)d, CFSTR("public.heic"), 1, NULL) : NULL; if (!to) return nil;
    static const int turn[] = { 1, 3, 8, 6, 2, 4, 5, 7 };   // UIImageOrientation as EXIF
    CGImageDestinationAddImage(to, i.CGImage, (__bridge CFDictionaryRef)@{ (id)kCGImagePropertyOrientation: @(turn[i.imageOrientation & 7]), (id)kCGImageDestinationLossyCompressionQuality: @0.9 });
    BOOL ok = CGImageDestinationFinalize(to); CFRelease(to); return ok ? d : nil;
}
// Finding what stands out in a picture: iOS 16 can only do that in Photos, so there is never anything.
CLASS(VNInstanceMaskObservation) @end
@implementation OK_VNInstanceMaskObservation - (NSIndexSet *)allInstances { return [NSIndexSet indexSet]; } - (CVPixelBufferRef)instanceMask { return NULL; }
- (CVPixelBufferRef)generateMaskForInstances:(NSIndexSet *)s error:(NSError **)e { return NULL; }
- (CVPixelBufferRef)generateMaskedImageOfInstances:(NSIndexSet *)s fromRequestHandler:(id)h croppedToInstancesExtent:(BOOL)c error:(NSError **)e { return NULL; }
- (CVPixelBufferRef)generateScaledMaskForImageForInstances:(NSIndexSet *)s fromRequestHandler:(id)h error:(NSError **)e { return NULL; } @end
__attribute__((objc_runtime_name("VNGenerateForegroundInstanceMaskRequest"), visibility("default"))) @interface OK_VNGenerateForegroundInstanceMaskRequest : VNImageBasedRequest @end
@implementation OK_VNGenerateForegroundInstanceMaskRequest
- (NSArray *)results { return nil; }
- (BOOL)internalPerformRevision:(NSUInteger)r inContext:(id)c error:(NSError **)e { if (e) *e = [NSError errorWithDomain:VNErrorDomain code:VNErrorUnsupportedRequest userInfo:nil]; return NO; }
@end

CLASS(UITab) @property (copy) NSString *title, *identifier, *badgeValue; @property (strong) UIImage *image; @property (strong) UIViewController *viewController; @property (strong) id parent, userInfo; @property (weak) UITabBarController *tabBarController; @property (copy) UIViewController *(^provider)(id); @end
@implementation OK_UITab
- (instancetype)initWithTitle:(NSString *)t image:(UIImage *)i identifier:(NSString *)n viewControllerProvider:(UIViewController *(^)(id))p { if ((self = [super init])) { _title = [t copy]; _image = i; _identifier = [n copy]; _provider = [p copy]; } return self; }
- (UIViewController *)viewController { if (!_viewController && _provider) { _viewController = _provider(self); if (!_viewController.tabBarItem.title) _viewController.tabBarItem = [[UITabBarItem alloc] initWithTitle:_title image:_image tag:0]; } return _viewController; }
@end

// A custom text view's cursor and selection. It draws the cursor; the selection is the view's own rectangles.
CLASS(UITextSelectionDisplayInteraction) <UIInteraction> @property (nonatomic, weak) UIView *view; @property (weak) id delegate; @property (weak) UIView<UITextInput> *textInput; @property (nonatomic, getter=isActivated) BOOL activated; @property (strong) UIView *cursorView, *highlightView; @property (copy) NSArray *handleViews; @end
@implementation OK_UITextSelectionDisplayInteraction { NSMutableArray<UIView *> *_rects; }
- (instancetype)initWithTextInput:(id)t delegate:(id)d {
    if ((self = [super init])) { _textInput = t; _delegate = d; _rects = [NSMutableArray new]; _handleViews = @[]; _cursorView = [UIView new]; _highlightView = [UIView new]; _cursorView.layer.cornerRadius = 1; _cursorView.userInteractionEnabled = _highlightView.userInteractionEnabled = NO; _cursorView.hidden = YES; }
    return self;
}
- (void)willMoveToView:(UIView *)v { if (!v) { [_cursorView removeFromSuperview]; [_highlightView removeFromSuperview]; } _view = v; }
- (void)didMoveToView:(UIView *)v { _view = v; if (!v) return; [v insertSubview:_highlightView atIndex:0]; [v addSubview:_cursorView]; [self setNeedsSelectionUpdate]; }
- (void)setActivated:(BOOL)a { _activated = a; [self setNeedsSelectionUpdate]; }
- (void)setNeedsSelectionUpdate { dispatch_async(dispatch_get_main_queue(), ^{ [self layoutManagedSubviews]; }); }
- (void)layoutManagedSubviews {
    UITextRange *r = _textInput.selectedTextRange; for (UIView *v in _rects) [v removeFromSuperview]; [_rects removeAllObjects];
    _cursorView.hidden = !_activated || !r || !r.empty; if (!r) return;
    _cursorView.backgroundColor = _view.tintColor;
    if (r.empty) { _cursorView.frame = [_textInput caretRectForPosition:r.start]; return; }
    _highlightView.frame = _view.bounds;
    for (UITextSelectionRect *s in [_textInput selectionRectsForRange:r]) { UIView *v = [[UIView alloc] initWithFrame:s.rect]; v.backgroundColor = [_view.tintColor colorWithAlphaComponent:0.2]; [_highlightView addSubview:v]; [_rects addObject:v]; }
}
@end

// A display link with a place in the frame for each action.
CLASS(UIUpdateActionPhase) @property NSInteger order; @end
@implementation OK_UIUpdateActionPhase
+ (instancetype)at:(NSInteger)n { OK_UIUpdateActionPhase *p = [self new]; p.order = n; return p; }
+ (instancetype)afterUpdateScheduled { return [self at:0]; } + (instancetype)beforeEventDispatch { return [self at:1]; } + (instancetype)afterEventDispatch { return [self at:2]; }
+ (instancetype)beforeCADisplayLinkDispatch { return [self at:3]; } + (instancetype)afterCADisplayLinkDispatch { return [self at:4]; } + (instancetype)beforeCATransactionCommit { return [self at:5]; }
+ (instancetype)afterCATransactionCommit { return [self at:6]; } + (instancetype)beforeLowLatencyEventDispatch { return [self at:7]; } + (instancetype)afterLowLatencyEventDispatch { return [self at:8]; } + (instancetype)beforeLowLatencyCATransactionCommit { return [self at:9]; }
+ (instancetype)afterLowLatencyCATransactionCommit { return [self at:10]; } + (instancetype)afterUpdateComplete { return [self at:11]; }
@end
CLASS(UIUpdateInfo) @property NSTimeInterval modelTime, completionDeadlineTime, estimatedPresentationTime; @property BOOL immediatePresentationExpected, performingLowLatencyPhases, lowLatencyEventDispatchConfirmed; @end @implementation OK_UIUpdateInfo @end
CLASS(UIUpdateLink) @property (nonatomic, getter=isEnabled) BOOL enabled; @property (nonatomic) BOOL requiresContinuousUpdates; @property BOOL wantsLowLatencyEventDispatch, wantsImmediatePresentation; @property CAFrameRateRange preferredFrameRateRange; @property (strong) OK_UIUpdateInfo *currentUpdateInfo; @end
@interface OKLinkTarget : NSObject @property (weak) OK_UIUpdateLink *link; @end
@interface OK_UIUpdateLink () - (void)tick:(CADisplayLink *)l; - (void)wake; @end
@implementation OKLinkTarget - (void)tick:(CADisplayLink *)l { if (_link) [_link tick:l]; else [l invalidate]; } @end
// Whether the screen changes: Core Animation asks every changed layer for its copy when it commits. Watched from the
// first link on that isn't continuous.
static NSHashTable *restingLinks;   // main thread
static _Atomic(unsigned) layerCommits;
static void *(*origCopyLayer)(id, SEL, void *, unsigned, void *);
static void *copyLayer(id me, SEL s, void *t, unsigned f, void *c) {
    atomic_fetch_add_explicit(&layerCommits, 1, memory_order_relaxed);
    if (pthread_main_np() && restingLinks.count) {
        NSArray *l = restingLinks.allObjects; [restingLinks removeAllObjects];
        for (OK_UIUpdateLink *x in l) [x wake];
    }
    return origCopyLayer(me, s, t, f, c);
}
static BOOL watchCommits(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Method m = class_getInstanceMethod(CALayer.class, sel_registerName("_copyRenderLayer:layerFlags:commitFlags:"));
        char a[3][8] = {{0}}; if (!m || method_getNumberOfArguments(m) != 5) return;
        for (int i = 0; i < 3; i++) method_getArgumentType(m, i + 2, a[i], sizeof a[i] - 1);
        if (a[0][0] != '^' || a[1][0] != 'I' || a[2][0] != '^') return;
        restingLinks = [NSHashTable weakObjectsHashTable];
        origCopyLayer = (void *)method_getImplementation(m); method_setImplementation(m, (IMP)copyLayer);
    });
    return origCopyLayer != NULL;
}
@implementation OK_UIUpdateLink { NSMutableArray *_actions; CADisplayLink *_display; unsigned _commits; int _still; }
+ (instancetype)updateLinkForView:(UIView *)v { return [self new]; }
+ (instancetype)updateLinkForWindowScene:(id)s { return [self new]; }
+ (instancetype)updateLinkForView:(UIView *)v actionHandler:(id)h { OK_UIUpdateLink *l = [self new]; [l addActionWithHandler:h]; return l; }
+ (instancetype)updateLinkForWindowScene:(id)s actionHandler:(id)h { OK_UIUpdateLink *l = [self new]; [l addActionWithHandler:h]; return l; }
+ (instancetype)updateLinkForView:(UIView *)v actionTarget:(id)t selector:(SEL)a { OK_UIUpdateLink *l = [self new]; [l addActionWithTarget:t selector:a]; return l; }
- (instancetype)init { if ((self = [super init])) { _actions = [NSMutableArray new]; _requiresContinuousUpdates = NO; } return self; }
- (void)dealloc { [_display invalidate]; }
- (void)wake { _still = 0; _display.paused = NO; }
- (void)addActionWithHandler:(void (^)(id, id))h { [self addActionToPhase:[OK_UIUpdateActionPhase beforeCADisplayLinkDispatch] handler:h]; }
- (void)addActionToPhase:(OK_UIUpdateActionPhase *)p handler:(void (^)(id, id))h { [_actions addObject:@[@(p.order), [h copy]]]; [_actions sortUsingComparator:^(NSArray *a, NSArray *b) { return [a[0] compare:b[0]]; }]; }
- (void)addActionWithTarget:(id)t selector:(SEL)a { [self addActionToPhase:[OK_UIUpdateActionPhase beforeCADisplayLinkDispatch] target:t selector:a]; }
- (void)addActionToPhase:(id)p target:(id)t selector:(SEL)a { __weak id w = t; [self addActionToPhase:p handler:^(id l, id i) { id g = w; if (g) ((void (*)(id, SEL, id, id))objc_msgSend)(g, a, l, i); }]; }
- (void)setEnabled:(BOOL)on { _enabled = on; [self update]; }
- (void)setRequiresContinuousUpdates:(BOOL)on { _requiresContinuousUpdates = on; [self update]; }
// Without continuous updates it only runs along with others' changes. Here it rests after half a second without any,
// and the next one wakes it.
- (void)update {
    [self wake];
    if (_enabled && !_display) { OKLinkTarget *t = [OKLinkTarget new]; t.link = self; _display = [CADisplayLink displayLinkWithTarget:t selector:@selector(tick:)]; [_display addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes]; }
    else if (!_enabled) { [_display invalidate]; _display = nil; }
}
- (void)tick:(CADisplayLink *)l {
    OK_UIUpdateInfo *i = [OK_UIUpdateInfo new]; i.modelTime = l.timestamp; i.completionDeadlineTime = i.estimatedPresentationTime = l.targetTimestamp; _currentUpdateInfo = i;
    for (NSArray *a in [_actions copy]) ((void (^)(id, id))a[1])(self, i);
    if (_requiresContinuousUpdates || !watchCommits()) return;
    unsigned now = atomic_load_explicit(&layerCommits, memory_order_relaxed);
    if (now != _commits) { _commits = now; _still = 0; } else if (++_still >= 30 && NSThread.isMainThread) { _display.paused = YES; [restingLinks addObject:self]; }
}
@end

#pragma mark - Methods iOS 16 lacks

// A method newer than iOS 16, called on a system object: log it and carry on as if it returned 0.
static BOOL systemClass(Class c) {
    const char *i = class_getImageName(c);
    return i && (!strncmp(i, "/System/", 8) || !strncmp(i, "/usr/lib/", 9));
}
static NSMethodSignature *(*origSignature)(id, SEL, SEL), *(*origClassSignature)(id, SEL, SEL);
static NSMethodSignature *dummy(id me, SEL s) {
    // Only for UIKit-side objects: elsewhere code asks for a signature to find out what an object can do.
    Class c = object_getClass(me), k = class_isMetaClass(c) ? (Class)me : c;
    for (Class x = k; x; x = class_getSuperclass(x)) if (systemClass(x) && x != NSObject.class && class_getMethodImplementation(object_getClass(k), @selector(respondsToSelector:))) {
        const char *n = class_getName(x);
        if (strncmp(n, "UI", 2) && strncmp(n, "AV", 2) && strncmp(n, "PH", 2) && strncmp(n, "WK", 2) && strncmp(n, "CA", 2) && strncmp(n, "NSURLSession", 12) && strncmp(n, "NSText", 6) && strncmp(n, "__NSCFURLSession", 16)) continue;   // e.g. a hosting controller, which is a UIViewController further up
        os_log_error(OS_LOG_DEFAULT, "OKSHIM selector: %{public}c[%{public}s %{public}s]", class_isMetaClass(c) ? '+' : '-', class_getName(k), sel_getName(s));
        NSMutableString *t = [NSMutableString stringWithString:@"@@:"];
        for (const char *p = sel_getName(s); *p; p++) if (*p == ':') [t appendString:@"@"];
        return [NSMethodSignature signatureWithObjCTypes:t.UTF8String];
    }
    return nil;
}
static void addFallback(void) {
    Class n = NSObject.class;
    Method m = class_getInstanceMethod(n, @selector(methodSignatureForSelector:)), k = class_getClassMethod(n, @selector(methodSignatureForSelector:));
    origSignature = (void *)method_getImplementation(m); origClassSignature = (void *)method_getImplementation(k);
    method_setImplementation(m, imp_implementationWithBlock(^(id me, SEL s) { return origSignature(me, @selector(methodSignatureForSelector:), s) ?: dummy(me, s); }));
    method_setImplementation(k, imp_implementationWithBlock(^(id me, SEL s) { return origClassSignature(me, @selector(methodSignatureForSelector:), s) ?: dummy(me, s); }));
    for (int meta = 0; meta < 2; meta++) {
        Method f = meta ? class_getClassMethod(n, @selector(forwardInvocation:)) : class_getInstanceMethod(n, @selector(forwardInvocation:));
        void (*o)(id, SEL, NSInvocation *) = (void *)method_getImplementation(f);
        method_setImplementation(f, imp_implementationWithBlock(^(id me, NSInvocation *i) {
            if ([me respondsToSelector:i.selector] || !dummy(me, i.selector)) { o(me, @selector(forwardInvocation:), i); return; }
            void *zero = NULL; [i setReturnValue:&zero];
        }));
    }
    // Text views pass what they don't know to their input traits, without asking NSObject.
    for (Class c in @[ UITextView.class, UITextField.class, UISearchBar.class ]) {
        Method a = class_getInstanceMethod(c, @selector(methodSignatureForSelector:)), b = class_getInstanceMethod(c, @selector(forwardInvocation:));
        if (a == class_getInstanceMethod(n, @selector(methodSignatureForSelector:)) || !b) continue;
        NSMethodSignature *(*oa)(id, SEL, SEL) = (void *)method_getImplementation(a); void (*ob)(id, SEL, NSInvocation *) = (void *)method_getImplementation(b);
        class_replaceMethod(c, @selector(methodSignatureForSelector:), imp_implementationWithBlock(^(id me, SEL s) { return oa(me, @selector(methodSignatureForSelector:), s) ?: dummy(me, s); }), "@@::");
        class_replaceMethod(c, @selector(forwardInvocation:), imp_implementationWithBlock(^(id me, NSInvocation *i) {
            if (oa(me, @selector(methodSignatureForSelector:), i.selector)) { ob(me, @selector(forwardInvocation:), i); return; }
            void *zero = NULL; [i setReturnValue:&zero];
        }), "v@:@");
    }
}

// Methods whose result matters. Added only where the class doesn't have them.
static void add(Class c, NSString *sel, const char *types, id block) {
    SEL s = NSSelectorFromString(sel);
    if (c && !class_getInstanceMethod(c, s)) class_addMethod(c, s, imp_implementationWithBlock(block), types);
}
#define META(c) object_getClass(NSClassFromString(@c))
#define CLS(c) NSClassFromString(@c)
static NSString *encoded(NSString *s) {
    NSMutableCharacterSet *a = NSCharacterSet.URLQueryAllowedCharacterSet.mutableCopy; [a addCharactersInString:@"#%[]"];
    return [s stringByAddingPercentEncodingWithAllowedCharacters:a];
}

// Custom traits set from Objective-C. The last value set anywhere counts, as in Traits.swift.
static NSMutableDictionary *customTraits(void) { static NSMutableDictionary *d; static dispatch_once_t o; dispatch_once(&o, ^{ d = [NSMutableDictionary new]; }); return d; }
static id traitValue(Class t) {
    id v; @synchronized (customTraits()) { v = customTraits()[NSStringFromClass(t)]; }
    return v ?: [t respondsToSelector:@selector(defaultValue)] && strcmp([t methodSignatureForSelector:@selector(defaultValue)].methodReturnType, "@") == 0 ? [t performSelector:@selector(defaultValue)] : nil;
}
id ok_objc_trait(NSString *n) { Class c = NSClassFromString(n); return c ? traitValue(c) : nil; }
extern void ok_traits_changed(void);
@interface OKTraitEdits : NSObject @property (strong) NSMutableArray *made; @property (weak) id owner; @end
@implementation OKTraitEdits
- (void)set:(id)v for:(Class)t { @synchronized (customTraits()) { customTraits()[NSStringFromClass(t)] = v; } if (_owner) ok_traits_changed(); }
- (void)setObject:(id)v forTrait:(Class)t { [self set:v for:t]; }
- (void)setNSIntegerValue:(NSInteger)v forTrait:(Class)t { [self set:@(v) for:t]; }
- (void)setCGFloatValue:(CGFloat)v forTrait:(Class)t { [self set:@(v) for:t]; }
- (id)objectForTrait:(Class)t { return traitValue(t); }
- (NSInteger)valueForNSIntegerTrait:(Class)t { return [traitValue(t) integerValue]; }
- (CGFloat)valueForCGFloatTrait:(Class)t { return [traitValue(t) doubleValue]; }
- (BOOL)containsTrait:(Class)t { @synchronized (customTraits()) { return customTraits()[NSStringFromClass(t)] != nil; } }
- (void)removeTrait:(Class)t { @synchronized (customTraits()) { [customTraits() removeObjectForKey:NSStringFromClass(t)]; } if (_owner) ok_traits_changed(); }
- (void)setUserInterfaceStyle:(UIUserInterfaceStyle)s { [_made addObject:[UITraitCollection traitCollectionWithUserInterfaceStyle:s]]; if ([_owner respondsToSelector:@selector(setOverrideUserInterfaceStyle:)]) [_owner setOverrideUserInterfaceStyle:s]; }
- (void)setPreferredContentSizeCategory:(NSString *)c { [_made addObject:[UITraitCollection traitCollectionWithPreferredContentSizeCategory:c]]; }
- (void)setHorizontalSizeClass:(UIUserInterfaceSizeClass)c { [_made addObject:[UITraitCollection traitCollectionWithHorizontalSizeClass:c]]; }
- (void)setVerticalSizeClass:(UIUserInterfaceSizeClass)c { [_made addObject:[UITraitCollection traitCollectionWithVerticalSizeClass:c]]; }
- (void)setDisplayScale:(CGFloat)c { [_made addObject:[UITraitCollection traitCollectionWithDisplayScale:c]]; }
- (void)setLegibilityWeight:(UILegibilityWeight)w { [_made addObject:[UITraitCollection traitCollectionWithLegibilityWeight:w]]; }
- (void)setAccessibilityContrast:(UIAccessibilityContrast)w { [_made addObject:[UITraitCollection traitCollectionWithAccessibilityContrast:w]]; }
- (void)setLayoutDirection:(UITraitEnvironmentLayoutDirection)d { [_made addObject:[UITraitCollection traitCollectionWithLayoutDirection:d]]; }
- (NSMethodSignature *)methodSignatureForSelector:(SEL)s { return [super methodSignatureForSelector:s] ?: [NSMethodSignature signatureWithObjCTypes:"q@:q"]; }
- (void)forwardInvocation:(NSInvocation *)i { }
@end
static UITraitCollection *edited(UITraitCollection *base, void (^f)(id)) {
    OKTraitEdits *e = [OKTraitEdits new]; e.made = [NSMutableArray arrayWithObject:base]; if (f) f(e);
    return [UITraitCollection traitCollectionWithTraitsFromCollections:e.made];
}

// Where content smaller than its scroll view sits (iOS 17.4).
static char alignmentKey;
static void align(UIScrollView *v) {
    NSValue *k = objc_getAssociatedObject(v, &alignmentKey); if (!k || v.isTracking || v.isDragging || v.isDecelerating) return;
    CGPoint a = k.CGPointValue, o = v.contentOffset; UIEdgeInsets i = v.adjustedContentInset; CGSize c = v.contentSize, b = v.bounds.size;
    CGFloat w = b.width - i.left - i.right - c.width, h = b.height - i.top - i.bottom - c.height;
    if (w > 0) o.x = -i.left - w * a.x;
    if (h > 0) o.y = -i.top - h * a.y;
    if (c.width > 0 && c.height > 0 && (fabs(o.x - v.contentOffset.x) > 0.5 || fabs(o.y - v.contentOffset.y) > 0.5)) v.contentOffset = o;
}
static void addAlignment(void) {
    Class c = UIScrollView.class; if (class_getInstanceMethod(c, sel_registerName("setContentAlignmentPoint:"))) return;
    add(c, @"setContentAlignmentPoint:", "v@:{CGPoint=dd}", ^(UIScrollView *me, CGPoint p) { objc_setAssociatedObject(me, &alignmentKey, [NSValue valueWithCGPoint:p], OBJC_ASSOCIATION_RETAIN); [me setNeedsLayout]; });
    add(c, @"contentAlignmentPoint", "{CGPoint=dd}@:", ^CGPoint(UIScrollView *me) { return [objc_getAssociatedObject(me, &alignmentKey) CGPointValue]; });
    Method m = class_getInstanceMethod(c, @selector(layoutSubviews)); void (*o)(id, SEL) = (void *)method_getImplementation(m);
    class_replaceMethod(c, @selector(layoutSubviews), imp_implementationWithBlock(^(UIScrollView *me) { o(me, @selector(layoutSubviews)); align(me); }), "v@:");
}

// A text view's text is drawn by a view per paragraph. Before iOS 17 those aren't redrawn with the
// text view or when only rendering attributes change, so text an app fades in stays at its first step.
static BOOL gDrawingText;
static void redrawText(UIView *v) {
    Class text = NSClassFromString(@"_UITextLayoutFragmentView");
    for (UIView *s in v.subviews) { if (text && [s isKindOfClass:text]) [s setNeedsDisplay]; else if ([NSStringFromClass(s.class) hasPrefix:@"_UIText"]) redrawText(s); }
}
static void redrawLayout(NSTextLayoutManager *l) {
    if (!NSThread.isMainThread || gDrawingText) return;   // the app's validator also sets attributes, while drawing
    id c = l.textContainer; SEL s = NSSelectorFromString(@"textView");
    UIView *v = [c respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(c, s) : nil;
    while (v && ![v isKindOfClass:UITextView.class]) v = v.superview;   // it's the container inside the text view
    if (v) redrawText(v);
}
static void addTextRedraw(void) {
    Class c = NSClassFromString(@"UITextView"), f = NSClassFromString(@"_UITextLayoutFragmentView"), l = NSClassFromString(@"NSTextLayoutManager");
    SEL s = @selector(setNeedsDisplay), d = @selector(drawRect:); Method m = class_getInstanceMethod(c, s), n = class_getInstanceMethod(f, d); if (!m || !n || !l) return;
    void (*o)(id, SEL) = (void *)method_getImplementation(m); void (*q)(id, SEL, CGRect) = (void *)method_getImplementation(n);
    class_replaceMethod(c, s, imp_implementationWithBlock(^(UIView *me) { o(me, s); redrawText(me); }), method_getTypeEncoding(m));
    class_replaceMethod(f, d, imp_implementationWithBlock(^(id me, CGRect r) { BOOL was = gDrawingText; gDrawingText = YES; q(me, d, r); gDrawingText = was; }), method_getTypeEncoding(n));
    for (NSString *k in @[ @"addRenderingAttribute:value:forTextRange:", @"setRenderingAttributes:forTextRange:", @"removeRenderingAttribute:forTextRange:", @"invalidateRenderingAttributesForTextRange:" ]) {
        SEL z = NSSelectorFromString(k); Method e = class_getInstanceMethod(l, z); if (!e) continue;
        void (*u)(id, SEL, void *, void *, void *) = (void *)method_getImplementation(e);   // all take one to three objects
        class_replaceMethod(l, z, imp_implementationWithBlock(^(id me, void *x, void *y, void *w) { u(me, z, x, y, w); redrawLayout(me); }), method_getTypeEncoding(e));
    }
}

// A list keeps rows it doesn't need, hidden, for the next one. iOS 16's SwiftUI goes on drawing whatever moves in them:
// Copilot's "Thinking" took a quarter of a core for as long as the chat was open. So the timer waits until the row is used.
static const char kWaiting;
extern void *loadWeak(void *slot) __asm("_objc_loadWeakRetained");
static BOOL putAside(UIView *v) { for (; v; v = v.superview) if (([v isKindOfClass:UICollectionReusableView.class] || [v isKindOfClass:UITableViewCell.class]) && ((BOOL (*)(id, SEL))objc_msgSend)(v, sel_registerName("_isHiddenForReuse"))) return YES; return NO; }
static void wakeRow(UIView *v) {
    CADisplayLink *l = objc_getAssociatedObject(v, &kWaiting);
    if (l) { objc_setAssociatedObject(v, &kWaiting, nil, OBJC_ASSOCIATION_RETAIN); l.paused = NO; }
    for (UIView *k in v.subviews) wakeRow(k);
}
static void addRowRest(void) {
    Class c = NSClassFromString(@"SwiftUI.DisplayLink"); SEL t = sel_registerName("displayLinkTimer:"), h = sel_registerName("_setHiddenForReuse:");
    Ivar host = c ? class_getInstanceVariable(c, "host") : NULL, link = c ? class_getInstanceVariable(c, "link") : NULL;
    Method m = c ? class_getInstanceMethod(c, t) : NULL, n = class_getInstanceMethod(UIView.class, h);
    if (!m || !n || !class_getInstanceMethod(UIView.class, sel_registerName("_isHiddenForReuse")) || !host || !link || ivar_getOffset(host) != 8 || ivar_getOffset(link) != 24) return;   // host: a weak reference
    void (*tick)(id, SEL, id) = (void *)method_getImplementation(m); void (*hide)(id, SEL, BOOL) = (void *)method_getImplementation(n);
    class_replaceMethod(c, t, imp_implementationWithBlock(^(id me, CADisplayLink *l) {
        if (NSThread.isMainThread) {
            UIView *v = (__bridge_transfer id)loadWeak((char *)(__bridge void *)me + 8);
            if ([v isKindOfClass:UIView.class] && putAside(v)) { l.paused = YES; objc_setAssociatedObject(v, &kWaiting, l, OBJC_ASSOCIATION_RETAIN); return; }
        }
        tick(me, t, l); }), method_getTypeEncoding(m));
    class_replaceMethod(UIView.class, h, imp_implementationWithBlock(^(UIView *me, BOOL hidden) { hide(me, h, hidden); if (!hidden) wakeRow(me); }), method_getTypeEncoding(n));
}

// From iOS 17 on, a layer hands out an object that takes its video. Here the layer takes the video itself.
static void addVideoRenderer(void) {
    Class c = NSClassFromString(@"AVSampleBufferDisplayLayer"); if (!c || class_getInstanceMethod(c, sel_registerName("sampleBufferRenderer"))) return;
    add(c, @"sampleBufferRenderer", "@@:", ^id(id me) { return me; });
    add(c, @"flushWithRemovalOfDisplayedImage:completionHandler:", "v@:B@?", ^(id me, BOOL remove, void (^done)(void)) {
        ((void (*)(id, SEL))objc_msgSend)(me, sel_registerName(remove ? "flushAndRemoveImage" : "flush")); if (done) done(); });
    add(c, @"loadVideoPerformanceMetricsWithCompletionHandler:", "v@:@?", ^(id me, void (^done)(id)) { if (done) done(nil); });
    add(c, @"copyDisplayedPixelBuffer", "^v@:", ^void *(id me) { return NULL; });
    add(c, @"expectMinimumUpcomingSampleBufferPresentationTime:", "v@:{?=qiIq}", ^(id me, struct { int64_t v; int32_t s; uint32_t f; int64_t e; } t) { });
    add(c, @"expectMonotonicallyIncreasingUpcomingSampleBufferPresentationTimes", "v@:", ^(id me) { });
    add(c, @"resetUpcomingSampleBufferPresentationTimeExpectations", "v@:", ^(id me) { });
}

static void addMethods(void) {
    addVideoRenderer();
    addAlignment();
    addTextRedraw();
    addRowRest();
    static char scrollKey;
    add(NSClassFromString(@"NSCollectionLayoutSection"), @"orthogonalScrollingProperties", "@@:", ^id(id me) {
        id p = objc_getAssociatedObject(me, &scrollKey);
        if (!p) objc_setAssociatedObject(me, &scrollKey, p = [OK_UICollectionLayoutSectionOrthogonalScrollingProperties new], OBJC_ASSOCIATION_RETAIN);
        return p; });
    add(META("NSURL"), @"URLWithString:encodingInvalidCharacters:", "@@:@B", ^id(id me, NSString *s, BOOL e) { NSURL *u = s ? [NSURL URLWithString:s] : nil; return u || !e || !s ? u : [NSURL URLWithString:encoded(s)]; });
    add(META("NSURLComponents"), @"componentsWithString:encodingInvalidCharacters:", "@@:@B", ^id(id me, NSString *s, BOOL e) { NSURLComponents *u = s ? [NSURLComponents componentsWithString:s] : nil; return u || !e || !s ? u : [NSURLComponents componentsWithString:encoded(s)]; });
    // The one permission iOS 16 has. An app that doesn't give the older reason for asking would be ended for it.
    void (^ask)(id, NSUInteger, NSString *, id) = ^(id me, NSUInteger type, NSString *key, id done) {
        SEL old = NSSelectorFromString(@"requestAccessToEntityType:completion:");
        if ([NSBundle.mainBundle objectForInfoDictionaryKey:key]) ((void (*)(id, SEL, NSUInteger, id))objc_msgSend)(me, old, type, done);
        else if (done) ((void (^)(BOOL, NSError *))done)(NO, nil);
    };
    add(CLS("EKEventStore"), @"requestFullAccessToEventsWithCompletion:", "v@:@?", ^(id me, id done) { ask(me, 0, @"NSCalendarsUsageDescription", done); });
    add(CLS("EKEventStore"), @"requestWriteOnlyAccessToEventsWithCompletion:", "v@:@?", ^(id me, id done) { ask(me, 0, @"NSCalendarsUsageDescription", done); });
    add(CLS("EKEventStore"), @"requestFullAccessToRemindersWithCompletion:", "v@:@?", ^(id me, id done) { ask(me, 1, @"NSRemindersUsageDescription", done); });
    add(CLS("CASpringAnimation"), @"initWithPerceptualDuration:bounce:", "@@:dd", ^id(CASpringAnimation *me, double d, double b) {
        me = [me init]; double w = 2 * M_PI / MAX(d, 0.01), z = b >= 0 ? 1 - b : 1 / (1 + b); me.mass = 1; me.stiffness = w * w; me.damping = 2 * z * w; me.duration = me.settlingDuration; return me; });
    add(CLS("UISpringTimingParameters"), @"initWithDuration:bounce:initialVelocity:", "@@:dd{CGVector=dd}", ^id(UISpringTimingParameters *me, double d, double b, CGVector v) {
        double w = 2 * M_PI / MAX(d, 0.01), z = b >= 0 ? 1 - b : 1 / (1 + b); return [me initWithMass:1 stiffness:w * w damping:2 * z * w initialVelocity:v]; });
    add(CLS("UISpringTimingParameters"), @"initWithDuration:bounce:", "@@:dd", ^id(UISpringTimingParameters *me, double d, double b) {
        double w = 2 * M_PI / MAX(d, 0.01), z = b >= 0 ? 1 - b : 1 / (1 + b); return [me initWithMass:1 stiffness:w * w damping:2 * z * w initialVelocity:CGVectorMake(0, 0)]; });
    // The reports an app gets about its own crashes and speed, a day later.
    add(CLS("MXMetaData"), @"pid", "i@:", ^pid_t(id me) { return 0; });
    add(CLS("MXMetaData"), @"lowPowerModeEnabled", "B@:", ^BOOL(id me) { return NO; });
    add(CLS("MXMetaData"), @"isTestFlightApp", "B@:", ^BOOL(id me) { return NO; });
    add(CLS("MXMetaData"), @"bundleIdentifier", "@@:", ^id(id me) { return NSBundle.mainBundle.bundleIdentifier; });
    add(CLS("MXDiagnostic"), @"signpostData", "@@:", ^id(id me) { return nil; });
    add(CLS("MXCrashDiagnostic"), @"exceptionReason", "@@:", ^id(id me) { return nil; });
    add(CLS("MXMetricPayload"), @"diskSpaceUsageMetrics", "@@:", ^id(id me) { return nil; });
    for (NSString *q in @[ @"isDeviceCertifiedFor:", @"hasPerformanceProfile:" ]) add(NSProcessInfo.class, q, "B@:q", ^BOOL(id me, NSInteger k) { return NO; });
    add(NSProcessInfo.class, @"isiOSAppOnVision", "B@:", ^BOOL(id me) { return NO; });
    add(NSUndoManager.class, @"undoCount", "Q@:", ^NSUInteger(NSUndoManager *me) { return me.canUndo; });
    add(NSUndoManager.class, @"redoCount", "Q@:", ^NSUInteger(NSUndoManager *me) { return me.canRedo; });
    add(META("UIFeedbackGenerator"), @"feedbackGeneratorForView:", "@@:@", ^id(Class me, id v) { return [me new]; });
    add(META("UIImpactFeedbackGenerator"), @"feedbackGeneratorWithStyle:forView:", "@@:q@", ^id(id me, NSInteger s, id v) { return [[UIImpactFeedbackGenerator alloc] initWithStyle:s]; });
    add(CLS("WKHTTPCookieStore"), @"setCookies:completionHandler:", "v@:@@?", ^(id me, NSArray *c, void (^done)(void)) {
        dispatch_group_t g = dispatch_group_create();
        for (NSHTTPCookie *k in c) { dispatch_group_enter(g); ((void (*)(id, SEL, id, id))objc_msgSend)(me, sel_registerName("setCookie:completionHandler:"), k, ^{ dispatch_group_leave(g); }); }
        dispatch_group_notify(g, dispatch_get_main_queue(), ^{ if (done) done(); }); });
    Class t = UITraitCollection.class;
    add(t, @"objectForTrait:", "@@:#", ^id(id me, Class c) { return traitValue(c); });
    add(t, @"valueForNSIntegerTrait:", "q@:#", ^NSInteger(id me, Class c) { return [traitValue(c) integerValue]; });
    add(t, @"valueForCGFloatTrait:", "d@:#", ^CGFloat(id me, Class c) { return [traitValue(c) doubleValue]; });
    add(t, @"changedTraitsFromTraitCollection:", "@@:@", ^id(UITraitCollection *me, UITraitCollection *old) {
        NSMutableSet *r = [NSMutableSet set];
        for (NSString *n in @[ @"UserInterfaceStyle", @"PreferredContentSizeCategory", @"HorizontalSizeClass", @"VerticalSizeClass", @"DisplayScale", @"LayoutDirection", @"AccessibilityContrast", @"LegibilityWeight", @"UserInterfaceLevel" ]) {
            NSString *key = [[n substringToIndex:1].lowercaseString stringByAppendingString:[n substringFromIndex:1]]; Class c = NSClassFromString([@"UITrait" stringByAppendingString:n]);
            if (c && ![[me valueForKey:key] isEqual:[old valueForKey:key]]) [r addObject:c]; }
        return r; });
    add(t, @"traitCollectionByModifyingTraits:", "@@:@?", ^id(id me, id f) { return edited(me, f); });
    add(object_getClass(t), @"traitCollectionWithTraits:", "@@:@?", ^id(id me, id f) { return edited([UITraitCollection new], f); });
    for (Class c in @[ UIView.class, UIViewController.class, UIPresentationController.class, UIWindowScene.class ])
        add(c, @"traitOverrides", "@@:", ^id(id me) { OKTraitEdits *e = [OKTraitEdits new]; e.owner = me; return e; });
    // Edits above count at once, so there is nothing left to bring up to date.
    for (Class c in @[ UIView.class, UIViewController.class ]) add(c, @"updateTraitsIfNeeded", "v@:", ^(id me) { });
    // Pictures and formulas inside text.
    add(META("NSAttributedString"), @"attributedStringWithAttachment:attributes:", "@@:@@", ^id(id me, NSTextAttachment *x, NSDictionary *d) {
        NSMutableAttributedString *t = [[NSAttributedString attributedStringWithAttachment:x] mutableCopy];
        if (d) [t addAttributes:d range:NSMakeRange(0, t.length)];
        if (x) [t addAttribute:NSAttachmentAttributeName value:x range:NSMakeRange(0, t.length)];
        return [[me alloc] initWithAttributedString:t]; });
    add(UIView.class, @"frameInView:", "{CGRect={CGPoint=dd}{CGSize=dd}}@:@", ^CGRect(UIView *me, UIView *v) { return [me convertRect:me.bounds toView:v]; });
    for (Class c in @[ UIBarButtonItem.class, UITabBarItem.class ])
        add(c, @"frameInView:", "{CGRect={CGPoint=dd}{CGSize=dd}}@:@", ^CGRect(id me, UIView *v) {
            UIView *w = [me respondsToSelector:@selector(view)] ? [me valueForKey:@"view"] : nil; return [w isKindOfClass:UIView.class] ? [w convertRect:w.bounds toView:v] : CGRectNull; });
    add(CLS("UIKeyboardLayoutGuide"), @"keyboardDismissPadding", "d@:", ^CGFloat(id me) { return 0; });
    add(UITabBarController.class, @"isTabBarHidden", "B@:", ^BOOL(UITabBarController *me) { return me.tabBar.hidden; });
    add(UITabBarController.class, @"setTabBarHidden:", "v@:B", ^(UITabBarController *me, BOOL h) { me.tabBar.hidden = h; });
    add(UITabBarController.class, @"setTabBarHidden:animated:", "v@:BB", ^(UITabBarController *me, BOOL h, BOOL a) { me.tabBar.hidden = h; });
    for (NSString *q in @[ @"setAccessibilityFrameBlock:", @"setAccessibilityHeaderElementsBlock:" ]) add(NSObject.class, q, "v@:@?", ^(id me, id b) { });
    add(CLS("PKToolPicker"), @"initWithToolItems:", "@@:@", ^id(id me, id items) { return [me init]; });
    add(CLS("PKToolPicker"), @"accessoryItem", "@@:", ^id(id me) { return nil; });
    add(CLS("PKToolPicker"), @"setAccessoryItem:", "v@:@", ^(id me, id i) { });
    add(CLS("WKWebView"), @"fetchDataOfTypes:completionHandler:", "v@:Q@?", ^(id me, NSUInteger t, void (^done)(NSData *, NSError *)) { if (done) done(nil, [NSError errorWithDomain:@"WKErrorDomain" code:1 userInfo:nil]); });
    add(CLS("ASWebAuthenticationSession"), @"initWithURL:callback:completionHandler:", "@@:@@@?", ^id(id me, NSURL *u, id c, id h) {
        NSString *s = [c isKindOfClass:OK_ASWebAuthenticationSessionCallback.class] ? [c scheme] : nil;
        return ((id (*)(id, SEL, id, id, id))objc_msgSend)(me, sel_registerName("initWithURL:callbackURLScheme:completionHandler:"), u, s, h); });
}

// iOS 18, for apps that ask for it: UIKit notes which @Observable properties layout, drawing,
// constraints and cell or button configuration read, and does them again when one changes.
extern void ok_observe(id owner, const void *key, void (^body)(void), void (^change)(void));
static void observe(Class c, SEL s, const char *arg, void (*again)(id)) {
    Method m = class_getInstanceMethod(c, s); if (!m || method_getNumberOfArguments(m) != 3) return;
    char t[8] = ""; method_getArgumentType(m, 2, t, sizeof t); if (t[0] != arg[0]) return;
    method_getReturnType(m, t, sizeof t); if (t[0] != 'v') return;
    void (*o)(id, SEL, uintptr_t) = (void *)method_getImplementation(m);
    class_replaceMethod(c, s, imp_implementationWithBlock(^(id me, uintptr_t a) {
        if (!NSThread.isMainThread) { o(me, s, a); return; }
        __weak id w = me;
        ok_observe(me, s, ^{ o(me, s, a); }, ^{ id v = w; if (v) again(v); });
    }), method_getTypeEncoding(m));
}
static void observeDrawing(void) {
    SEL s = @selector(drawLayer:inContext:); Method m = class_getInstanceMethod(UIView.class, s);
    void (*o)(id, SEL, CALayer *, CGContextRef) = (void *)method_getImplementation(m);
    class_replaceMethod(UIView.class, s, imp_implementationWithBlock(^(UIView *me, CALayer *l, CGContextRef x) {
        if (!NSThread.isMainThread) { o(me, s, l, x); return; }
        __weak UIView *w = me; ok_observe(me, s, ^{ o(me, s, l, x); }, ^{ [w setNeedsDisplay]; });
    }), method_getTypeEncoding(m));
}
static void layoutAgain(id v) { [v setNeedsLayout]; }
static void constrainAgain(id v) { [v setNeedsUpdateConstraints]; }
static void configureAgain(id v) { [v setNeedsUpdateConfiguration]; }
static void addObserving(void) {
    if (![[NSBundle.mainBundle objectForInfoDictionaryKey:@"UIObservationTrackingEnabled"] isEqual:@YES]) return;
    observe(UIView.class, @selector(layoutSublayersOfLayer:), "@", layoutAgain);   // also calls the view controller's layout methods
    observe(UIView.class, NSSelectorFromString(@"_sendUpdateConstraintsIfNecessaryForSecondPass:"), "B", constrainAgain);
    for (Class c in @[ UIButton.class, UICollectionViewCell.class, UITableViewCell.class, UITableViewHeaderFooterView.class ])
        observe(c, NSSelectorFromString(@"_updateConfigurationUsingState:"), "@", configureAgain);
    observeDrawing();
}

#pragma mark - Opus

// From iOS 17 on, Opus sound can be decoded without saying how long its packets are. On iOS 16 that gives
// silence, so this says 20 ms: what Opus uses unless told otherwise, and what speech services send.
// Sound an app hands over packet by packet (YouTube) is worse: the system's media server crashes on it.
extern void ok_hook(void *function, void *replacement, void **original);
static OSStatus (*makeFormat)(CFAllocatorRef, const AudioStreamBasicDescription *, size_t, const void *, size_t, const void *, CFDictionaryRef, void **);
static OSStatus makeFormatFixed(CFAllocatorRef a, const AudioStreamBasicDescription *f, size_t ls, const void *l, size_t cs, const void *c, CFDictionaryRef e, void **out) {
    AudioStreamBasicDescription d;
    if (f && f->mFormatID == kAudioFormatOpus && !f->mFramesPerPacket) { d = *f; d.mFramesPerPacket = d.mSampleRate / 50; f = &d; }
    return makeFormat(a, f, ls, l, cs, c, e, out);
}
static void addOpus(void) {
    ok_hook(dlsym(RTLD_DEFAULT, "CMAudioFormatDescriptionCreate"), makeFormatFixed, (void **)&makeFormat);
    SEL sel = @selector(initFromFormat:toFormat:);
    Method m = class_getInstanceMethod(AVAudioConverter.class, sel);
    if (!m) return;
    id (*real)(id, SEL, AVAudioFormat *, AVAudioFormat *) = (void *)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^id(id me, AVAudioFormat *from, AVAudioFormat *to) {
        const AudioStreamBasicDescription *f = from.streamDescription;
        if (f && f->mFormatID == kAudioFormatOpus && !f->mFramesPerPacket) {
            AudioStreamBasicDescription d = *f;
            d.mFramesPerPacket = d.mSampleRate / 50;
            from = [[AVAudioFormat alloc] initWithStreamDescription:&d channelLayout:from.channelLayout] ?: from;
        }
        return real(me, sel, from, to);
    }));
}

#pragma mark - Long texts

// iOS 16 guesses the height of paragraphs it hasn't laid out yet, and after the text has changed its total can keep
// those guesses: up to three times too high for headings and lists. A text view asked for its size gave that total,
// which left screens of nothing under long answers (Grok).
static __thread int measuring;
static void measureFirst(SEL sel) {
    Method m = class_getInstanceMethod(UITextView.class, sel);
    IMP real = method_getImplementation(m);
    IMP exact = sel == @selector(sizeThatFits:)
        ? imp_implementationWithBlock(^CGSize(UITextView *me, CGSize s) { measuring++; CGSize r = ((CGSize (*)(id, SEL, CGSize))real)(me, sel, s); measuring--; return r; })
        : imp_implementationWithBlock(^CGSize(UITextView *me) { measuring++; CGSize r = ((CGSize (*)(id, SEL))real)(me, sel); measuring--; return r; });
    class_replaceMethod(UITextView.class, sel, exact, method_getTypeEncoding(m));
}
static CGFloat endOfText(NSTextLayoutManager *m) {
    __block CGFloat end = 0;
    [m enumerateTextLayoutFragmentsFromLocation:m.documentRange.location options:NSTextLayoutFragmentEnumerationOptionsEnsuresLayout | NSTextLayoutFragmentEnumerationOptionsEnsuresExtraLineFragment
                                     usingBlock:^BOOL(NSTextLayoutFragment *f) { end = MAX(end, CGRectGetMaxY(f.layoutFragmentFrame)); return YES; }];
    return end;
}
static void addTextSizes(void) {
    SEL sel = @selector(usageBoundsForTextContainer);
    Method m = class_getInstanceMethod(NSTextLayoutManager.class, sel);
    if (!m) return;
    CGRect (*real)(id, SEL) = (void *)method_getImplementation(m);
    extern const void *_dyld_get_shared_cache_range(size_t *);
    size_t size = 0; uintptr_t system = (uintptr_t)_dyld_get_shared_cache_range(&size);
    method_setImplementation(m, imp_implementationWithBlock(^CGRect(NSTextLayoutManager *me) {
        // UIKit also asks in the middle of laying out, where nothing may be laid out again; an app asks from outside.
        if (measuring || (uintptr_t)__builtin_extract_return_addr(__builtin_return_address(0)) - system >= size) {
            int was = measuring; measuring = 0;   // laying out asks for this too
            if (fabs(endOfText(me) - CGRectGetMaxY(real(me, sel))) > 1) {
                [me invalidateLayoutForRange:me.documentRange]; endOfText(me);
            }
            measuring = was;
        }
        return real(me, sel);
    }));
    measureFirst(@selector(sizeThatFits:)); measureFirst(@selector(intrinsicContentSize));
}

#pragma mark - Symbols

// Symbols from newer asset catalogs may hold groups that scale or move what is in them. iOS 16 takes the outline
// without that and draws nothing, so such a symbol gets the numbers in its paths changed instead.
typedef struct { double x, y, dx, dy; } OKMove;   // x' = x * p + dx, y' = y * q + dy
static OKMove within(OKMove a, OKMove b) { return (OKMove){ a.x * b.x, a.y * b.y, a.x * b.dx + a.dx, a.y * b.dy + a.dy }; }

static bool attribute(NSString *tag, NSString *name, NSRange *whole, NSRange *value) {
    NSRange r = [tag rangeOfString:[NSString stringWithFormat:@" %@=\"", name]];
    if (!r.length) return false;
    NSUInteger from = NSMaxRange(r), end = [tag rangeOfString:@"\"" options:0 range:NSMakeRange(from, tag.length - from)].location;
    if (end == NSNotFound) return false;
    *value = NSMakeRange(from, end - from); *whole = NSMakeRange(r.location, end + 1 - r.location);
    return true;
}

static bool readMove(const char *c, OKMove *out) {
    OKMove m = { 1, 1, 0, 0 };
    while (*c) {
        if (strchr(" ,\t\n", *c)) { c++; continue; }
        char name[16]; int used = 0; double v[6]; int n = 0;
        if (sscanf(c, "%15[a-zA-Z](%n", name, &used) != 1 || !used) return false;
        for (c += used; *c && *c != ')';) {
            if (strchr(" ,\t\n", *c)) { c++; continue; }
            char *e; if (n == 6) return false;
            v[n++] = strtod(c, &e); if (e == c) return false; c = e;
        }
        if (!*c++) return false;
        if (!strcmp(name, "scale") && (n == 1 || n == 2)) m = within(m, (OKMove){ v[0], n == 2 ? v[1] : v[0], 0, 0 });
        else if (!strcmp(name, "translate") && (n == 1 || n == 2)) m = within(m, (OKMove){ 1, 1, v[0], n == 2 ? v[1] : 0 });
        else if (!strcmp(name, "matrix") && n == 6 && !v[1] && !v[2]) m = within(m, (OKMove){ v[0], v[3], v[4], v[5] });
        else return false;
    }
    *out = m;
    return true;
}

static NSString *movedPath(const char *c, OKMove m) {
    NSMutableString *o = [NSMutableString new];
    char op = 0; int i = 0; bool first = true;
    while (*c) {
        if (strchr(" ,\t\n", *c)) { c++; continue; }
        if (isalpha(*c)) { op = *c++; i = 0; [o appendFormat:@"%c", op]; if (!strchr("MmLlHhVvCcSsQqTtAaZz", op)) return nil; continue; }
        if (!op || strchr("Zz", op)) return nil;
        char up = toupper(op); int in = up == 'A' ? i % 7 : i; double v; bool flag = up == 'A' && (in == 3 || in == 4), relative = op != up;
        if (flag) { if (*c != '0' && *c != '1') return nil; v = *c++ - '0'; }   // flags may stand without spaces
        else { char *e; v = strtod(c, &e); if (e == c) return nil; c = e; }
        // A path's first point is absolute even when it is written as relative.
        bool still = relative && !(op == 'm' && first && i < 2);
        if (up == 'A' && in < 5) { if (in < 2) v *= fabs(in ? m.y : m.x); else if (m.x != m.y && in == 2 && v) return nil; }
        else { bool y = up == 'V' || (up == 'A' ? in == 6 : up != 'H' && i % 2); v = v * (y ? m.y : m.x) + (still ? 0 : y ? m.dy : m.dx); }
        if (++i >= 2) first = false;
        [o appendFormat:@" %.6g", v];
    }
    return o;
}

static NSString *withoutMoves(NSString *t) {
    NSRange start = [t rangeOfString:@"<g id=\"s\" transform=\""];
    if (!start.length || ![t rangeOfString:@" transform=\"" options:0 range:NSMakeRange(NSMaxRange(start), t.length - NSMaxRange(start))].length) return nil;
    for (NSString *s in @[ @"<linearG", @"<radialG", @"<filter", @"clip-path", @"<!--", @"<use", @"<mask" ]) if ([t containsString:s]) return nil;
    NSMutableString *o = [NSMutableString new];
    OKMove stack[32] = { { 1, 1, 0, 0 } }; int depth = 0;
    NSUInteger at = [t rangeOfString:@">" options:0 range:NSMakeRange(start.location, t.length - start.location)].location + 1;
    [o appendString:[t substringToIndex:at]];
    while (at < t.length) {
        NSRange open = [t rangeOfString:@"<" options:0 range:NSMakeRange(at, t.length - at)];
        if (!open.length) { [o appendString:[t substringFromIndex:at]]; break; }
        NSRange close = [t rangeOfString:@">" options:0 range:NSMakeRange(open.location, t.length - open.location)];
        if (!close.length) return nil;
        [o appendString:[t substringWithRange:NSMakeRange(at, open.location - at)]];
        NSMutableString *tag = [[t substringWithRange:NSMakeRange(open.location, NSMaxRange(close) - open.location)] mutableCopy];
        at = NSMaxRange(close);
        bool ends = [tag hasPrefix:@"</"], single = [tag hasSuffix:@"/>"];
        if (ends) { if (depth) depth--; [o appendString:tag]; continue; }
        OKMove m = { 1, 1, 0, 0 }; NSRange whole, value;
        if (attribute(tag, @"transform", &whole, &value)) {
            if (!readMove([tag substringWithRange:value].UTF8String, &m)) return nil;
            [tag deleteCharactersInRange:whole];
        }
        m = within(stack[depth], m);
        bool same = m.x == 1 && m.y == 1 && !m.dx && !m.dy;
        if (!same && ([tag hasPrefix:@"<path"])) {
            if (!attribute(tag, @"d", &whole, &value)) return nil;
            NSString *d = movedPath([tag substringWithRange:value].UTF8String, m);
            if (!d) return nil;
            [tag replaceCharactersInRange:value withString:d];
            if (attribute(tag, @"stroke-width", &whole, &value)) [tag replaceCharactersInRange:value withString:[NSString stringWithFormat:@"%.6g", [tag substringWithRange:value].doubleValue * sqrt(fabs(m.x * m.y))]];
            else if ([tag containsString:@" stroke=\""]) return nil;
        } else if (!same && ![tag hasPrefix:@"<g"]) return nil;
        if (!single) { if (depth == 31) return nil; stack[++depth] = m; }
        [o appendString:tag];
    }
    return o;
}

static CFTypeRef (*readSVG)(CFDataRef, CFDictionaryRef);
static CFTypeRef readSVGFixed(CFDataRef d, CFDictionaryRef options) {
    NSData *data = (__bridge NSData *)d;
    if (data.length > 200 && data.length < 200000 && [data rangeOfData:[NSData dataWithBytes:"<g id=\"s\" t" length:11] options:0 range:NSMakeRange(0, MIN(data.length, 8000))].length) {
        NSString *t = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding], *n = t ? withoutMoves(t) : nil;
        if (n) return readSVG((__bridge CFDataRef)[n dataUsingEncoding:NSUTF8StringEncoding], options);
    }
    return readSVG(d, options);
}
static void addSymbols(void) {
    // One symbol turning into the next: it's shown at once.
    for (Class c in @[ UIImageView.class, UIBarButtonItem.class ]) {
        add(c, @"setSymbolImage:withContentTransition:", "v@:@@", ^(id me, UIImage *i, id t) { [me setImage:i]; });
        add(c, @"setSymbolImage:withContentTransition:options:", "v@:@@@", ^(id me, UIImage *i, id t, id o) { [me setImage:i]; });
        add(c, @"setSymbolImage:withContentTransition:options:completion:", "v@:@@@@?", ^(id me, UIImage *i, id t, id o, void (^done)(id)) { [me setImage:i]; if (done) dispatch_async(dispatch_get_main_queue(), ^{ done(nil); }); });
    }
    void *f = dlsym(dlopen("/System/Library/PrivateFrameworks/CoreSVG.framework/CoreSVG", RTLD_LAZY), "CGSVGDocumentCreateFromData");
    if (f) ok_hook(f, readSVGFixed, (void **)&readSVG);
}

// iOS 16 stops the app when the attributes of a line break that starts a text are set, if more follows
// it (every Claude answer with a blank first line). Formats.swift does those itself.
extern void ok_set_attributes(void);
void *ok_real_set_attributes;
__asm__(".text\n .p2align 2\n .globl _ok_set_attributes_real\n_ok_set_attributes_real:\n"
        " adrp x16, _ok_real_set_attributes@PAGE\n ldr x16, [x16, _ok_real_set_attributes@PAGEOFF]\n br x16\n");
static void addLineBreaks(void) {
    void *f = dlsym(RTLD_DEFAULT, "$s10Foundation19AttributedSubstringV13setAttributesyyAA18AttributeContainerVF");
    if (f) ok_hook(f, ok_set_attributes, &ok_real_set_attributes);
}

// UIColor(Color), see Views.swift.
extern void ok_uicolor(void);
void *ok_real_uicolor, *ok_uicolor_class;
__asm__(".text\n .p2align 2\n .globl _ok_uicolor_real\n_ok_uicolor_real:\n"
        " stp x20, x30, [sp, #-16]!\n adrp x20, _ok_uicolor_class@PAGE\n ldr x20, [x20, _ok_uicolor_class@PAGEOFF]\n"
        " adrp x16, _ok_real_uicolor@PAGE\n ldr x16, [x16, _ok_real_uicolor@PAGEOFF]\n blr x16\n ldp x20, x30, [sp], #16\n ret\n");
@interface UITraitCollection (OKEnvironment)
+ (UITraitCollection *)_traitCollectionWithEnvironmentWrapper:(id)w;
@end
id ok_env_traits(id w) { return [UITraitCollection respondsToSelector:@selector(_traitCollectionWithEnvironmentWrapper:)] ? [UITraitCollection _traitCollectionWithEnvironmentWrapper:w] : nil; }
static void addColors(void) {
    void *f = dlsym(RTLD_DEFAULT, "$sSo7UIColorC7SwiftUIEyAbC5ColorVcfC");
    ok_uicolor_class = (__bridge void *)UIColor.class;
    if (f) ok_hook(f, ok_uicolor, &ok_real_uicolor);
}

// iOS 16 stops the app when a picture with a scale below 1 (a web page's thumbnail in Claude's artifact
// list) is filed in an image asset: it files them by whole scale, and none isn't allowed. So they go under 1.
static char addImageScaleKey;
static void addImageScale(void) {
    SEL s = NSSelectorFromString(@"initWithCGImage:withDescription:forKey:");
    Method m = class_getInstanceMethod(NSClassFromString(@"CUIMutableThemeRendition"), s);
    if (!m || strcmp(method_getTypeEncoding(m), "@40@0:8^{CGImage=}16@24r^{_renditionkeytoken=SS}32")) return;
    id (*was)(id, SEL, CGImageRef, id, uint16_t *) = (void *)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^id(__unsafe_unretained id me, CGImageRef i, id desc, uint16_t *key) {
        size_t n = 0; bool scale = !key;   // pairs of what and value, ended by 0; 12 is the scale, left out when 0
        for (; key && key[n]; n += 2) scale |= key[n] == 12;
        if (scale) return was(me, s, i, desc, key);
        NSMutableData *full = [NSMutableData dataWithLength:(n + 4) * 2]; uint16_t *k = full.mutableBytes;
        memcpy(k, key, n * 2); k[n] = 12; k[n + 1] = 1;
        SEL get = NSSelectorFromString(@"scale"), set = NSSelectorFromString(@"setScale:");   // these two have to agree
        Method g = class_getInstanceMethod(object_getClass(desc), get), w = class_getInstanceMethod(object_getClass(desc), set);
        if (!g || !w || strcmp(method_getTypeEncoding(g), "d16@0:8") || strcmp(method_getTypeEncoding(w), "v24@0:8d16")) return was(me, s, i, desc, key);
        double real = ((double (*)(id, SEL))objc_msgSend)(desc, get);
        ((void (*)(id, SEL, double))objc_msgSend)(desc, set, 1);
        id r = was(me, s, i, desc, k);
        ((void (*)(id, SEL, double))objc_msgSend)(desc, set, real);
        Ivar v = r ? class_getInstanceVariable(object_getClass(r), "_scale") : NULL;
        if (v && real > 0 && !strcmp(ivar_getTypeEncoding(v), "d")) *(double *)((char *)(__bridge void *)r + ivar_getOffset(v)) = real;
        if (r) objc_setAssociatedObject(r, &addImageScaleKey, full, OBJC_ASSOCIATION_RETAIN);   // it may keep the pointer
        return r;
    }));
}

// Custom traits: iOS 16 keeps them by name, and has one place per view or view controller for overrides.
@interface UITraitCollection (OKCustom)
+ (UITraitCollection *)_traitCollectionWithValue:(id)v forTraitNamed:(NSString *)n;
- (id)_valueForTraitNamed:(NSString *)n;
@end
id ok_trait_value(UITraitCollection *t, NSString *n) { return [t respondsToSelector:@selector(_valueForTraitNamed:)] ? [t _valueForTraitNamed:n] : nil; }
UITraitCollection *ok_trait_make(id v, NSString *n) { return [UITraitCollection respondsToSelector:@selector(_traitCollectionWithValue:forTraitNamed:)] ? [UITraitCollection _traitCollectionWithValue:v forTraitNamed:n] : nil; }
id ok_trait_env(UITraitCollection *t) { static Ivar i; static dispatch_once_t once; dispatch_once(&once, ^{ i = class_getInstanceVariable(UITraitCollection.class, "_environmentWrapper"); }); return i ? object_getIvar(t, i) : nil; }
static const char kMine, kTheirs;
static SEL overrideSetter(id o) {
    SEL s = [o isKindOfClass:UIView.class] ? sel_registerName("_setLocalOverrideTraitCollection:") : [o isKindOfClass:UIViewController.class] || [o isKindOfClass:UIPresentationController.class] ? @selector(setOverrideTraitCollection:) : NULL;
    return s && [o respondsToSelector:s] ? s : NULL;
}
void ok_trait_override(id o, UITraitCollection *t) {
    SEL s = overrideSetter(o); if (!s) return;
    objc_setAssociatedObject(o, &kMine, t, OBJC_ASSOCIATION_RETAIN);
    ((void (*)(id, SEL, id))objc_msgSend)(o, s, objc_getAssociatedObject(o, &kTheirs));
    // A view controller's children ask it, not its view.
    id c = [o isKindOfClass:UIView.class] ? [o nextResponder] : nil;
    if ([c isKindOfClass:UIViewController.class] && [c viewIfLoaded] == o) ok_trait_override(c, t);
}
// Everything else that sets the override (dark mode for one view, a container's children) keeps ours.
static void keepOverrides(Class c, SEL s) {
    Method m = class_getInstanceMethod(c, s); if (!m) return;
    void (*real)(id, SEL, id) = (void *)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(id me, UITraitCollection *t) {
        UITraitCollection *mine = objc_getAssociatedObject(me, &kMine);
        if (mine || objc_getAssociatedObject(me, &kTheirs) != t) objc_setAssociatedObject(me, &kTheirs, t, OBJC_ASSOCIATION_RETAIN);
        real(me, s, mine ? [UITraitCollection traitCollectionWithTraitsFromCollections:t ? @[t, mine] : @[mine]] : t);
    }));
}
// Traits are sent along to views from other processes (the photo picker), where ours mean nothing and can't go.
static void addTraitCoding(void) {
    SEL s = @selector(encodeWithCoder:); Method m = class_getInstanceMethod(UITraitCollection.class, s);
    Ivar at = class_getInstanceVariable(UITraitCollection.class, "_clientDefinedTraits");
    if (!m || !at || ![UITraitCollection respondsToSelector:@selector(_traitCollectionWithValue:forTraitNamed:)]) return;
    void (*was)(id, SEL, NSCoder *) = (void *)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(UITraitCollection *me, NSCoder *c) {
        NSDictionary *all = object_getIvar(me, at); NSMutableDictionary *rest = nil;
        for (NSString *k in all) if ([k hasPrefix:@"ok."]) { rest = rest ?: all.mutableCopy; [rest removeObjectForKey:k]; }
        if (!rest) return was(me, s, c);
        UITraitCollection *t = [UITraitCollection traitCollectionWithTraitsFromCollections:@[me, [UITraitCollection _traitCollectionWithValue:@0 forTraitNamed:@"ok.sent"]]];
        object_setIvarWithStrongDefault(t, at, rest.count ? rest.copy : nil);
        was(t, s, c);
    }));
}
static void addOverrides(void) {
    addTraitCoding();
    keepOverrides(UIView.class, sel_registerName("_setLocalOverrideTraitCollection:"));
    keepOverrides(UIViewController.class, @selector(setOverrideTraitCollection:));
    keepOverrides(UIPresentationController.class, @selector(setOverrideTraitCollection:));
}

// iOS 16 lets the empty box around a UIKit view in SwiftUI take the touches that view itself refuses,
// so what's drawn under it can't be tapped (the menu anchor over Claude's Send button). SwiftUI only
// asks whether the box takes touches at all, after UIKit has looked for the touched view.
static void addTouchThrough(void) {
    Class c = NSClassFromString(@"_UIConstraintBasedLayoutHostingView");
    SEL find = @selector(hitTest:withEvent:), on = @selector(isUserInteractionEnabled);
    Method m = class_getInstanceMethod(c, find), n = class_getInstanceMethod(c, on);
    if (!m || !n) return;
    UIView *(*realFind)(id, SEL, CGPoint, UIEvent *) = (void *)method_getImplementation(m);
    BOOL (*realOn)(id, SEL) = (void *)method_getImplementation(n);
    static const char kRefused;
    static NSNumber *latest;   // main thread
    class_replaceMethod(c, find, imp_implementationWithBlock(^UIView *(UIView *me, CGPoint p, UIEvent *e) {
        if (!latest || latest.doubleValue != e.timestamp) latest = @(e.timestamp);
        objc_setAssociatedObject(me, &kRefused, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UIView *hit = realFind(me, find, p, e);
        if (hit != me || !me.subviews.count || strstr(object_getClassName(me.subviews[0]), "OKGesture")) return hit;   // not the ones a gesture hangs on
        objc_setAssociatedObject(me, &kRefused, latest, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return nil;
    }), method_getTypeEncoding(m));
    class_replaceMethod(c, on, imp_implementationWithBlock(^BOOL(UIView *me) {
        return realOn(me, on) && !(latest && objc_getAssociatedObject(me, &kRefused) == latest);
    }), method_getTypeEncoding(n));
}

// iOS 16 asks everything under a finger for a priority: whatever has a gesture says 16, but a contentShape around
// it says 1, so a round button loses its taps to a photo or picture with a gesture behind it (Claude's X). A shape
// now says what is said inside it, too. The functions are found through Swift's descriptions of the classes.
void *ok_shape_real[2], *ok_multi_points;
#define SHAPE(n) __asm__(".text\n.p2align 2\n_ok_shape_" #n ":\n" \
    "stp x29, x30, [sp, #-0x40]!\nmov x29, sp\nstp x20, x0, [sp, #0x10]\nstr x1, [sp, #0x20]\n" \
    "adrp x16, _ok_shape_real@PAGE\nadd x16, x16, _ok_shape_real@PAGEOFF\nldr x16, [x16, #8*" #n "]\nblr x16\n" \
    "fmov d1, #1.0\nfcmp d0, d1\nb.ne 1f\n" \
    "str x0, [sp, #0x28]\nldp x20, x0, [sp, #0x10]\nldr x1, [sp, #0x20]\n" \
    "adrp x16, _ok_multi_points@PAGE\nldr x16, [x16, _ok_multi_points@PAGEOFF]\nblr x16\n" \
    "fmov d1, #1.0\nfmaxnm d0, d0, d1\nldr x0, [sp, #0x28]\n" \
    "1:\nldr x20, [sp, #0x10]\nldp x29, x30, [sp], #0x40\nret\n"); extern void ok_shape_##n(void);
SHAPE(0) SHAPE(1)
static const char *rel(const void *p) { int32_t v = *(const int32_t *)p; const char *t = (const char *)p + (v & ~1); return !v ? NULL : v & 1 ? (const char *)(*(const uintptr_t *)t & 0xfffffffffULL) : t; }
// A class description's table of new methods (count at +4, entries at +8), or of overridden ones (count at +0).
static const char *methodTable(const char *d, BOOL overrides) {
    uint32_t f = *(const uint32_t *)d; if ((f & 31) != 16) return NULL;
    const char *p = d + 44;
    if (f & 0x80) { const uint16_t *g = (const uint16_t *)(p + 8); p += 16 + ((g[0] + 3) & ~3) + 12 * g[1]; }
    if (f >> 29 & 1) p += 4;
    if (f >> 16 & 3) p += 12;
    if (!overrides) return f >> 31 ? p : NULL;
    if (f >> 31) p += 8 + 8 * *(const uint32_t *)(p + 4);
    return f >> 30 & 1 ? p : NULL;
}
static void addShapePriority(void) {
    Class multi = objc_lookUpClass("SwiftUI.MultiViewResponder"), base = objc_lookUpClass("SwiftUI.ViewResponder"); Dl_info i;
    if (!multi || !base || !dladdr((__bridge void *)base, &i)) return;
    enum { kPoints = 21, kMethods = 17 };   // containsGlobalPoints' word in the class, and how many methods it should have
    const char *bd = (const char *)(((const uintptr_t *)(__bridge void *)base)[8] & 0xfffffffffULL), *bt = methodTable(bd, NO);
    if (!bt || ((const uint32_t *)bt)[1] != kMethods || ((const uint32_t *)bt)[0] > kPoints) return;
    const char *points = bt + 8 + 8 * (kPoints - ((const uint32_t *)bt)[0]);
    unsigned long n = 0; const int32_t *types = (const int32_t *)getsectiondata((const struct mach_header_64 *)i.dli_fbase, "__TEXT", "__swift5_types", &n);
    void *found[2]; int k = 0;
    for (unsigned long t = 0; types && t < n / 4 && k < 2; t++) {
        const char *d = rel(types + t), *name, *o; uint32_t f = d ? *(const uint32_t *)d : 0;
        if ((f & 31) != 16 || strcmp(name = d + 8 + *(const int32_t *)(d + 8), "ShapeResponder") || !(o = methodTable(d, YES))) continue;
        for (uint32_t j = 0; j < *(const uint32_t *)o && k < 2; j++) if (rel(o + 4 + 12 * j + 4) == points) { const char *impl = o + 4 + 12 * j + 8; found[k++] = (void *)(impl + *(const int32_t *)impl); }
    }
    ok_multi_points = (void *)(((const uintptr_t *)(__bridge void *)multi)[kPoints] & 0xfffffffffULL);
    if (k != 2 || !ok_multi_points) return;
    ok_hook(found[0], ok_shape_0, &ok_shape_real[0]); ok_hook(found[1], ok_shape_1, &ok_shape_real[1]);
}

// A frame with only minimums or maximums, asked how large it would like to be, asks its content the same. When
// iOS 16 then lays the content out it proposes the size it answered instead, so content that adds something
// to what it is offered (ChatGPT's message field, by a row of buttons) grows with every frame around it.
// Newer versions repeat the question, unless a limit decided the size. The function that places the content
// gets that proposal in x3 to x6. x20 is the frame (minimum, ideal and maximum of width and height, each with
// a "none" byte), x2 + 8 its size and what was proposed to it, or where to find them; then x24 points to them.
void *ok_frame_real;
#define AXIS(n, frame, size, a, b) "ldr d2, [x16, #" #size "+16]\nfcmp d2, d2\nb.vc " #n "f\nldrb w17, [x20, #" #frame "+24]\ntbz w17, #0, " #n "f\nldr d3, [x16, #" #size "]\n" \
    "ldrb w17, [x20, #" #frame "+8]\ntbnz w17, #0, 1f\nldr d4, [x20, #" #frame "]\nfcmp d4, d3\nb.ge " #n "f\n" \
    "1:\nldrb w17, [x20, #" #frame "+40]\ntbnz w17, #0, 1f\nldr d4, [x20, #" #frame "+32]\nfcmp d4, d3\nb.le " #n "f\n" \
    "1:\nmov x" #a ", #0\nmov w" #b ", #1\n" #n ":\n"
__asm__(".text\n.p2align 2\n_ok_frame:\nadd x16, x2, #8\nldrb w17, [x2, #0x28]\ncmp w17, #0\ncsel x16, x16, x24, eq\n"
        AXIS(5, 0, 0, 3, 4) AXIS(6, 48, 8, 5, 6)
        "adrp x16, _ok_frame_real@PAGE\nldr x16, [x16, _ok_frame_real@PAGEOFF]\nbr x16\n");
extern void ok_frame(void);
static void addFrameProposals(void) {
    const char *type = dlsym(RTLD_DEFAULT, "$s7SwiftUI16_FlexFrameLayoutVMn"); Dl_info i;
    if (!type || !dladdr(type, &i)) return;
    unsigned long n = 0, z = 0; const struct mach_header_64 *h = i.dli_fbase;
    const int32_t *all = (const int32_t *)getsectiondata(h, "__TEXT", "__swift5_proto", &n);
    const char *text = (const char *)getsectiondata(h, "__TEXT", "__text", &z);
    for (unsigned long k = 0; all && k < n / 4; k++) {
        const char *c = rel(all + k); if (!c) continue;
        uint32_t f = *(const uint32_t *)(c + 12), kind = f >> 3 & 7; if (kind > 1) continue;
        const char *t = c + 4 + *(const int32_t *)(c + 4), *p = rel(c);
        if (kind) t = (const char *)(*(const uintptr_t *)t & 0xfffffffffULL);
        if (t != type || !p || (*(const uint32_t *)p & 31) != 3) continue;
        const uintptr_t *w = (const uintptr_t *)rel(c + 8); uint32_t count = *(const uint32_t *)(p + 16);
        for (uint32_t j = 1; w && j <= count && j < 16; j++) {
            // The entry copies the frame and calls the real function.
            const uint32_t *entry = (const uint32_t *)(w[j] & 0xfffffffffULL);
            for (int e = 0; e < 24 && (const char *)entry >= text && (const char *)(entry + 24) < text + z; e++) {
                if (entry[e] >> 26 != 0x25) continue;
                const uint32_t *code = entry + e + ((int32_t)(entry[e] << 6) >> 6);
                if ((const char *)code < text || (const char *)(code + 64) > text + z) continue;
                for (int q = 10; q < 56; q++) {
                    // mov w4, #0; mov w6, #0; bl, after ldr x5, [x8]; ldr x3, [x24]
                    if (code[q] != 0x52800004 || code[q + 1] != 0x52800006 || code[q + 2] >> 26 != 0x25) continue;
                    BOOL sizes = NO; for (int r = q - 10; r < q; r++) if (code[r] == 0xf9400105 && code[r + 1] == 0xf9400303) sizes = YES;
                    if (!sizes) continue;
                    ok_hook((void *)(code + q + 2 + ((int32_t)(code[q + 2] << 6) >> 6)), ok_frame, &ok_frame_real);
                    return;
                }
            }
        }
    }
    NSLog(@"OKCompat frames unchanged");
}

// SwiftUI keeps what views hand down (their inputs, the environment) as a chain of links. Letting go of the last
// one lets go of the one before it from inside, and so on. iOS 16's chains get much longer than newer ones do, and
// thousands of links (ChatGPT's Codex page) are more than the main thread's stack holds. So this lets go of them
// one after another.
extern void ok_a_link(void (^)(void *));   // Views.swift
static __attribute__((swiftcall)) void (*endLink)(__attribute__((swift_context)) void *);
static ptrdiff_t gBefore, gAfter;
static __thread struct { void **list; size_t count, room; BOOL running; } gLinks;
extern void swift_release(void *);
static void laterLink(void *l) {
    if (!l) return;
    if (gLinks.count == gLinks.room) gLinks.list = reallocf(gLinks.list, (gLinks.room = gLinks.room * 2 ?: 64) * sizeof(void *));
    gLinks.list[gLinks.count++] = l;
}
static __attribute__((swiftcall)) void endLinkFlat(__attribute__((swift_context)) char *me) {
    void **b = (void **)(me + gBefore), **a = (void **)(me + gAfter);
    laterLink(*b); laterLink(*a); *b = *a = NULL;
    endLink(me);
    if (gLinks.running) return;
    gLinks.running = YES;
    while (gLinks.count) swift_release(gLinks.list[--gLinks.count]);
    gLinks.running = NO;
    free(gLinks.list); gLinks.list = NULL; gLinks.room = 0;
}
static void addLinks(void) {
    ok_a_link(^(void *l) {
        if (!l) return;
        Class k = object_getClass((__bridge id)l); unsigned n = 0;
        for (Class c = k; c && !(gBefore && gAfter); c = class_getSuperclass(c)) {
            Ivar *v = class_copyIvarList(c, &n);
            for (unsigned i = 0; i < n; i++) { const char *m = ivar_getName(v[i]); if (m && !strcmp(m, "before")) gBefore = ivar_getOffset(v[i]); if (m && !strcmp(m, "after")) gAfter = ivar_getOffset(v[i]); }
            free(v);
        }
        void *end = (void *)(((const uintptr_t *)(__bridge void *)k)[-2] & 0xfffffffffULL); Dl_info i;
        if (gBefore < 16 || gAfter < 16 || !dladdr(end, &i) || !strstr(i.dli_fname, "/SwiftUI")) { os_log_error(OS_LOG_DEFAULT, "OKCompat links unchanged"); return; }
        ok_hook(end, endLinkFlat, (void **)&endLink);
    });
}

// A toolbar button's picture takes the bar's colour. Newer versions make a UIKit button of it, which sees to that;
// iOS 16 draws the picture as it is: black on black in dark mode (ChatGPT's menu button).
static __thread int inBar;
static BOOL isBlack(UIImage *i) {
    static char key; NSNumber *known = objc_getAssociatedObject(i, &key); if (known) return known.boolValue;
    BOOL black = NO; CGImageRef c = i.CGImage; size_t w = c ? CGImageGetWidth(c) : 0, h = c ? CGImageGetHeight(c) : 0;
    if (w && h && w <= 256 && h <= 256) {
        uint8_t *d = calloc(w * h, 4); CGColorSpaceRef s = CGColorSpaceCreateDeviceRGB();
        CGContextRef x = CGBitmapContextCreate(d, w, h, 8, w * 4, s, (uint32_t)kCGImageAlphaPremultipliedLast); CGColorSpaceRelease(s);
        if (x) {
            CGContextDrawImage(x, CGRectMake(0, 0, w, h), c); CGContextRelease(x); BOOL clear = NO; black = YES;
            for (size_t k = 0; k < w * h && black; k++) { if (d[4 * k] > 8 || d[4 * k + 1] > 8 || d[4 * k + 2] > 8) black = NO; if (d[4 * k + 3] < 8) clear = YES; }
            black = black && clear;
        }
        free(d);
    }
    objc_setAssociatedObject(i, &key, @(black), OBJC_ASSOCIATION_RETAIN); return black;
}
// SwiftUI also looks at the picture while it makes the button, from its own code next to these two methods.
static uintptr_t barCode, barCodeEnd;
static BOOL makingBar(void) {
    uintptr_t *f = __builtin_frame_address(0), top = (uintptr_t)pthread_get_stackaddr_np(pthread_self());
    for (int k = 0; f && k < 400; k++) {
        uintptr_t back = f[1] & 0xfffffffffULL, *up = (uintptr_t *)f[0]; if (back > barCode && back < barCodeEnd) return YES;
        if (up <= f || (uintptr_t)up >= top || ((uintptr_t)up & 7)) return NO;
        f = up;
    }
    return NO;
}
static void addBarPictures(void) {
    Class b = NSClassFromString(@"SwiftUI.UIKitBarButtonItem");
    for (NSString *n in @[ @"initWithCoder:", @"init" ]) {
        uintptr_t a = (uintptr_t)class_getMethodImplementation(b, NSSelectorFromString(n)) & 0xfffffffffULL; Dl_info i;
        if (!dladdr((void *)a, &i) || !strstr(i.dli_fname, "/SwiftUI")) return;
        barCode = barCode ? MIN(barCode, a) : a; barCodeEnd = MAX(barCodeEnd, a + 0x2000);
    }
    Class c = NSClassFromString(@"_TtGC7SwiftUI16UIKitBarItemHostVS_11BarItemView_"); Method m = class_getInstanceMethod(UIImage.class, @selector(renderingMode));
    if (![c isSubclassOfClass:UIView.class] || !m) return;
    NSInteger (*mode)(id, SEL) = (void *)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^NSInteger(UIImage *me) {
        NSInteger r = mode(me, @selector(renderingMode)); return r == UIImageRenderingModeAutomatic && (inBar || !NSThread.isMainThread ? inBar : makingBar()) && isBlack(me) ? UIImageRenderingModeAlwaysTemplate : r; }));
    SEL s = @selector(layoutSubviews); Method l = class_getInstanceMethod(c, s); void (*lay)(id, SEL) = (void *)method_getImplementation(l);
    class_replaceMethod(c, s, imp_implementationWithBlock(^(id me) { inBar++; lay(me, s); inBar--; }), method_getTypeEncoding(l));
    s = @selector(didMoveToWindow); l = class_getInstanceMethod(c, s); void (*move)(id, SEL) = (void *)method_getImplementation(l);
    class_replaceMethod(c, s, imp_implementationWithBlock(^(id me) { inBar++; move(me, @selector(didMoveToWindow)); inBar--; }), method_getTypeEncoding(l));
    s = @selector(sizeThatFits:); l = class_getInstanceMethod(c, s); CGSize (*fits)(id, SEL, CGSize) = (void *)method_getImplementation(l);
    class_replaceMethod(c, s, imp_implementationWithBlock(^CGSize(id me, CGSize z) { inBar++; CGSize r = fits(me, @selector(sizeThatFits:), z); inBar--; return r; }), method_getTypeEncoding(l));
    s = @selector(intrinsicContentSize); l = class_getInstanceMethod(c, s); CGSize (*own)(id, SEL) = (void *)method_getImplementation(l);
    class_replaceMethod(c, s, imp_implementationWithBlock(^CGSize(id me) { inBar++; CGSize r = own(me, @selector(intrinsicContentSize)); inBar--; return r; }), method_getTypeEncoding(l));
}

// Going back to a tab whose view hides the tab bar: SwiftUI hides it while the tab is being selected,
// and iOS 16's UIKit then shows it again at the end of the selection.
static void addHiddenTabBar(void) {
    static BOOL selecting, hid;
    Class c = UITabBarController.class;
    SEL a = NSSelectorFromString(@"_setSelectedViewController:"), h = NSSelectorFromString(@"_hideBarWithTransition:isExplicit:duration:"), w = NSSelectorFromString(@"_showBarWithTransition:isExplicit:duration:");
    Method set = class_getInstanceMethod(c, a), hide = class_getInstanceMethod(c, h), show = class_getInstanceMethod(c, w);
    const char *t = "v32@0:8i16B20d24";
    if (!set || !hide || !show || strcmp(method_getTypeEncoding(set), "v24@0:8@16") || strcmp(method_getTypeEncoding(hide), t) || strcmp(method_getTypeEncoding(show), t)) { NSLog(@"OKCompat tab bars unchanged"); return; }
    void (*was)(id, SEL, id) = (void *)method_getImplementation(set);
    void (*hides)(id, SEL, int, BOOL, double) = (void *)method_getImplementation(hide), (*shows)(id, SEL, int, BOOL, double) = (void *)method_getImplementation(show);
    method_setImplementation(set, imp_implementationWithBlock(^(id me, id v) { BOOL s = selecting, b = hid; selecting = YES; hid = NO; was(me, a, v); selecting = s; hid = b; }));
    method_setImplementation(hide, imp_implementationWithBlock(^(id me, int k, BOOL e, double d) { hid = e; hides(me, h, k, e, d); }));
    method_setImplementation(show, imp_implementationWithBlock(^(id me, int k, BOOL e, double d) { if (e) hid = NO; else if (selecting && hid) return; shows(me, w, k, e, d); }));
}

__asm__(".text\n.p2align 2\n_ok_set_self:\nstp x29, x30, [sp, #-0x20]!\nmov x29, sp\nstr x20, [sp, #0x10]\nmov x20, x2\nblr x1\nldr x20, [sp, #0x10]\nldp x29, x30, [sp], #0x20\nret\n");
extern void ok_set_self(const void *value, void *setter, void *me);   // calls a Swift property's setter
void ok_set_border(const void *shape, void *values) {
    static void *set; static dispatch_once_t once;
    dispatch_once(&once, ^{ set = dlsym(dlopen("/System/Library/Frameworks/SwiftUI.framework/SwiftUI", RTLD_LAZY), "$s7SwiftUI17EnvironmentValuesV18_buttonBorderShapeAA06ButtonfG0Vvs"); });
    if (set) ok_set_self(shape, set, values);
}

// ForEach over a view's sections or subviews: see Sections.swift.
extern void *const *ok_foreach_table(const void *data[3]);
void *ok_foreach_was;
static const void *forEach[3];
__attribute__((used)) BOOL ok_foreach_ours(const void *const *type) {   // is this ForEach<one of our collections, ...>?
    const void *const *d = type[1] == forEach[0] ? type[2] : NULL;
    return d && (d[1] == forEach[1] || d[1] == forEach[2]);
}
__asm__(".text\n.p2align 2\n_ok_foreach:\nstp x29, x30, [sp, #-0x40]!\nmov x29, sp\nstp x0, x1, [sp, #0x10]\nstp x2, x3, [sp, #0x20]\nstp x8, x20, [sp, #0x30]\n"
        "mov x0, x2\nbl _ok_foreach_ours\nmov w17, w0\nldp x0, x1, [sp, #0x10]\nldp x2, x3, [sp, #0x20]\nldp x8, x20, [sp, #0x30]\nldp x29, x30, [sp], #0x40\n"
        "cbz w17, 1f\nb _ok_foreach_list\n1:\nadrp x16, _ok_foreach_was@PAGE\nldr x16, [x16, _ok_foreach_was@PAGEOFF]\nbr x16\n");
extern void ok_foreach(void);
static void addForEach(void) {
    void *const *table = ok_foreach_table(forEach);
    void *list = (void *)((uintptr_t)table[4] & 0xfffffffffULL); Dl_info i;   // the protocol's 4th requirement
    if (dladdr(list, &i) && strstr(i.dli_fname, "/SwiftUI")) ok_hook(list, ok_foreach, &ok_foreach_was);
    else NSLog(@"OKCompat ForEach unchanged");
}

// Named website storage (web pages in Claude's artifacts): iOS 16.4's WebKit has it, for itself.
@interface NSObject (OKWebStores)
- (id)initWithIdentifier:(NSUUID *)i;
- (id)_initWithConfiguration:(id)c;
+ (void)_fetchAllIdentifiers:(void (^)(NSArray<NSUUID *> *))done;
+ (void)_removeDataStoreWithIdentifier:(NSUUID *)i completionHandler:(void (^)(NSError *))done;
@end
static void addWebStores(void) {
    Class c = NSClassFromString(@"WKWebsiteDataStore"), k = NSClassFromString(@"_WKWebsiteDataStoreConfiguration");
    if (![k instancesRespondToSelector:@selector(initWithIdentifier:)] || ![c instancesRespondToSelector:@selector(_initWithConfiguration:)]) return;
    static NSMapTable *open; open = [NSMapTable strongToWeakObjectsMapTable];   // one store per name at a time
    add(object_getClass(c), @"dataStoreForIdentifier:", "@24@0:8@16", ^id(Class me, NSUUID *i) {
        @synchronized (open) {
            id s = [open objectForKey:i];
            if (!s) { s = [(NSObject *)[c alloc] _initWithConfiguration:[(NSObject *)[k alloc] initWithIdentifier:i]]; [open setObject:s forKey:i]; }
            return s;
        }
    });
    if ([c respondsToSelector:@selector(_fetchAllIdentifiers:)])
        add(object_getClass(c), @"fetchAllDataStoreIdentifiers:", "v24@0:8@?16", ^(Class me, id done) { [me _fetchAllIdentifiers:done]; });
    if ([c respondsToSelector:@selector(_removeDataStoreWithIdentifier:completionHandler:)])
        add(object_getClass(c), @"removeDataStoreForIdentifier:completionHandler:", "v32@0:8@16@?24", ^(Class me, NSUUID *i, id done) { [me _removeDataStoreWithIdentifier:i completionHandler:done]; });
}

// Pop-ups in web pages: iOS 16's WebKit places a "position: fixed" box inside a CSS container
// ("container-type") from that container's corner instead of the screen's, and cuts it off there, so menus opened
// from such a box never show. Before a tap reaches the page, this turns off containers around it that no style
// depends on. It runs apart from the page's own scripts, and does nothing where WebKit places the box right.
static NSString *const fixedPopups =
    @"(() => {\n"
    @"const css = n => getComputedStyle(n), isBox = n => /size/.test(css(n).containerType);\n"
    @"const freed = new Map(), kept = new WeakSet();   // freed: box -> what to undo\n"
    @"let old, blind;\n"
    @"const isOld = () => {\n"
    @"  if (old === undefined) {\n"
    @"    const a = document.createElement('div'), b = document.createElement('div');\n"
    @"    a.style.cssText = 'container-type:inline-size;position:absolute;top:50px;width:9px;visibility:hidden'; b.style.cssText = 'position:fixed;top:0';\n"
    @"    a.append(b); document.documentElement.append(a); old = b.getBoundingClientRect().top !== 0; a.remove();\n"
    @"  }\n"
    @"  return old;\n"
    @"};\n"
    @"const rulesOf = s => { try { return s.cssRules; } catch (x) { blind = true; return []; } };\n"
    @"// The styles that depend on a container: [its name, who they are for, the widths taken from it or null].\n"
    @"const collect = (list, out, name) => {\n"
    @"  for (const r of list) {\n"
    @"    if (r instanceof CSSContainerRule) {\n"
    @"      const head = r.cssText.split('{')[0].replace(/style\\([^)]*\\)/g, '');   // style queries don't need one\n"
    @"      collect(r.cssRules, out, /width|height|size|ratio|orientation/.test(head) ? (/^@container\\s+(?!not\\b)([^\\s()]+)\\s/.exec(head) || [])[1] || '' : name);\n"
    @"      continue;\n"
    @"    }\n"
    @"    if (r.selectorText) {\n"
    @"      const any = /:host|::/.test(r.selectorText), sel = any ? '*' : r.selectorText;\n"
    @"      if (name !== undefined) out.push([name, sel, null]);\n"
    @"      else if (/\\dcq(w|h|i|b|min|max)\\b/.test(r.cssText)) {\n"
    @"        const own = [...r.style].map(p => [p, r.style.getPropertyValue(p)]).filter(p => /\\dcq/.test(p[1]));\n"
    @"        out.push(['', sel, !any && own.length && own.every(p => /^[\\d.]+cq[iw]$/.test(p[1])) ? own : null]);\n"
    @"      }\n"
    @"    }\n"
    @"    if (r.styleSheet) collect(rulesOf(r.styleSheet), out, name); else if (r.cssRules) collect(r.cssRules, out, name);\n"
    @"  }\n"
    @"};\n"
    @"const up = n => n.assignedSlot || n.parentElement || n.getRootNode().host;\n"
    @"const inside = (n, todo) => { todo.push(...(n.shadowRoot || n).children); if (n.localName === 'slot') todo.push(...n.assignedElements()); };\n"
    @"// Whether a box must stay a container. Widths that could be written out instead are added to pins.\n"
    @"const used = (box, pins) => {\n"
    @"  const s = css(box), names = s.containerName.split(' '), sheets = new Map(), todo = [box]; let count = 0;\n"
    @"  const width = box.clientWidth - parseFloat(s.paddingLeft) - parseFloat(s.paddingRight), now = freed.has(box) ? innerWidth : width;\n"
    @"  while (todo.length) {\n"
    @"    const n = todo.pop();\n"
    @"    if (++count > 4000) return true;\n"
    @"    if (n !== box) {\n"
    @"      const root = n.getRootNode();\n"
    @"      if (!sheets.has(root)) { const out = []; for (const s of [...root.styleSheets, ...(root.adoptedStyleSheets || [])]) collect(rulesOf(s), out); sheets.set(root, out); }\n"
    @"      for (const [name, sel, own] of sheets.get(root)) {\n"
    @"        if (name && !names.includes(name) || !n.matches(sel)) continue;\n"
    @"        let p = up(n); while (p && p !== box && !isBox(p)) p = up(p);\n"
    @"        if (!name && p !== box) continue;\n"
    @"        if (!own) return true;\n"
    @"        for (const [prop, v] of own)   // not where another style or an earlier pin wins\n"
    @"          if (!n.style.getPropertyValue(prop) && Math.abs(parseFloat(css(n).getPropertyValue(prop)) - parseFloat(v) * now / 100) < 0.6) pins.push([n, prop, parseFloat(v) * width / 100 + 'px']);\n"
    @"      }\n"
    @"    }\n"
    @"    inside(n, todo);\n"
    @"  }\n"
    @"  return false;\n"
    @"};\n"
    @"const looks = box => {   // how everything in it is laid out, but for pop-ups\n"
    @"  const out = [], todo = [box];\n"
    @"  while (todo.length) {\n"
    @"    const n = todo.pop(), s = css(n);\n"
    @"    if (s.position === 'fixed') continue;\n"
    @"    if (out.length > 1500) return '';\n"
    @"    const b = n.getBoundingClientRect();\n"
    @"    out.push([b.x, b.y, b.width, b.height, s.display, s.font, s.color, s.visibility, s.opacity, s.flexDirection, s.order].join());\n"
    @"    inside(n, todo);\n"
    @"  }\n"
    @"  return out.join(';');\n"
    @"};\n"
    @"const set = (box, pins) => { for (const [n, prop, v] of pins) { n.style.setProperty(prop, v); freed.get(box).push([n, prop]); } };\n"
    @"const back = box => { for (const [n, prop] of freed.get(box)) n.style.removeProperty(prop); freed.delete(box); };\n"
    @"const again = box => {   // what is in it can change\n"
    @"  if (!box.isConnected) { freed.delete(box); return; }\n"
    @"  const pins = []; if (used(box, pins)) { back(box); kept.add(box); } else set(box, pins);\n"
    @"};\n"
    @"const check = e => {\n"
    @"  let more = false;\n"
    @"  for (const n of e.composedPath()) {\n"
    @"    if (!(n instanceof Element) || kept.has(n)) continue;\n"
    @"    try {\n"
    @"      if (freed.has(n)) { again(n); more = true; continue; }\n"
    @"      if (!isBox(n) || !isOld()) continue;\n"
    @"      const pins = []; blind = false;\n"
    @"      if (used(n, pins)) continue;\n"
    @"      const s = css(n), kind = s.containerType, was = blind && looks(n);\n"
    @"      if (n.style.containerType || s.contain !== 'none' || was === '') { kept.add(n); continue; }\n"
    @"      freed.set(n, [[n, 'container-type'], [n, 'contain']]);\n"
    @"      n.style.setProperty('container-type', 'normal', 'important'); n.style.setProperty('contain', kind); set(n, pins);\n"
    @"      // Another site's style sheet can't be read, so see whether anything moved.\n"
    @"      if (blind && looks(n) !== was) { back(n); kept.add(n); } else more = true;\n"
    @"    } catch (x) {}\n"
    @"  }\n"
    @"  if (more) requestAnimationFrame(() => { for (const n of [...freed.keys()]) try { again(n); } catch (x) {} });\n"
    @"};\n"
    @"if (window.CSSContainerRule) {\n"
    @"  for (const t of ['click', 'focusin']) addEventListener(t, check, true);\n"
    @"  addEventListener('resize', () => { for (const n of [...freed.keys()]) back(n); });\n"
    @"}\n"
    @"})();\n";
// Standard JavaScript newer than iOS 16's WebKit, for web pages: without one of these a whole page can stay blank.
// This one runs among the page's own scripts, before them.
static NSString *const newerJavaScript =
    @"(() => {\n"
    @"const put = (o, n, f) => { if (o && !(n in o)) Object.defineProperty(o, n, { value: f, writable: true, configurable: true, enumerable: false }); };\n"
    @"const hex = c => c < 256 ? '\\\\x' + c.toString(16).padStart(2, '0') : '\\\\u' + c.toString(16).padStart(4, '0');\n"
    @"const M = { 9: '\\\\t', 10: '\\\\n', 11: '\\\\v', 12: '\\\\f', 13: '\\\\r' };\n"
    @"put(RegExp, 'escape', { escape(s) {\n"
    @"  if (typeof s !== 'string') throw new TypeError('RegExp.escape needs a string');\n"
    @"  let r = '';\n"
    @"  for (const ch of s) {\n"
    @"    const c = ch.codePointAt(0);\n"
    @"    if (r === '' && /^[0-9A-Za-z]$/.test(ch)) r += hex(c);\n"
    @"    else if (/^[\\^$\\\\.*+?()[\\]{}|\\/]$/.test(ch)) r += '\\\\' + ch;\n"
    @"    else if (M[c]) r += M[c];\n"
    @"    else if (/^[,\\-=<>#&!%:;@~'`\"\\s]$/.test(ch) || c >= 0xd800 && c <= 0xdfff) r += hex(c);\n"
    @"    else r += ch;\n"
    @"  }\n"
    @"  return r;\n"
    @"} }.escape);\n"
    @"put(Promise, 'withResolvers', { withResolvers() { let resolve, reject; const promise = new this((a, b) => { resolve = a; reject = b; }); return { promise, resolve, reject }; } }.withResolvers);\n"
    @"put(Promise, 'try', { try(f, ...a) { return new this(r => r(f(...a))); } }.try);\n"
    @"const group = (l, f, add) => { let i = 0; for (const x of l) add(f(x, i++), x); };\n"
    @"put(Object, 'groupBy', { groupBy(l, f) { const o = Object.create(null); group(l, f, (k, x) => { k = typeof k === 'symbol' ? k : `${k}`; (k in o ? o[k] : o[k] = []).push(x); }); return o; } }.groupBy);\n"
    @"put(Map, 'groupBy', { groupBy(l, f) { const m = new Map(); group(l, f, (k, x) => { const g = m.get(k); g ? g.push(x) : m.set(k, [x]); }); return m; } }.groupBy);\n"
    @"const has = Set.prototype.has, size = Object.getOwnPropertyDescriptor(Set.prototype, 'size').get;\n"
    @"const other = o => {\n"
    @"  if (Object(o) !== o) throw new TypeError('not a set'); const n = +o.size; if (n !== n) throw new TypeError('no size'); if (n < 0) throw new RangeError('size');\n"
    @"  if (typeof o.has !== 'function' || typeof o.keys !== 'function') throw new TypeError('not a set');\n"
    @"  return { size: n, has: x => !!o.has(x), keys: () => { const i = o.keys(), next = i.next; return { [Symbol.iterator]() { return this; }, next: () => next.call(i), return: v => { i.return?.(); return { done: true, value: v }; } }; } };\n"
    @"};\n"
    @"const sets = {\n"
    @"  union(o) { size.call(this); o = other(o); const r = new Set(this); for (const x of o.keys()) r.add(x); return r; },\n"
    @"  intersection(o) { const n = size.call(this); o = other(o); const r = new Set(); if (n <= o.size) { for (const x of [...this]) if (o.has(x)) r.add(x); } else for (const x of o.keys()) if (has.call(this, x)) r.add(x); return r; },\n"
    @"  difference(o) { const n = size.call(this); o = other(o); const r = new Set(this); if (n <= o.size) { for (const x of [...this]) if (o.has(x)) r.delete(x); } else for (const x of o.keys()) r.delete(x); return r; },\n"
    @"  symmetricDifference(o) { size.call(this); o = other(o); const r = new Set(this); for (const x of o.keys()) has.call(this, x) ? r.delete(x) : r.add(x); return r; },\n"
    @"  isSubsetOf(o) { const n = size.call(this); o = other(o); if (n > o.size) return false; for (const x of [...this]) if (!o.has(x)) return false; return true; },\n"
    @"  isSupersetOf(o) { const n = size.call(this); o = other(o); if (n < o.size) return false; for (const x of o.keys()) if (!has.call(this, x)) return false; return true; },\n"
    @"  isDisjointFrom(o) { const n = size.call(this); o = other(o); if (n <= o.size) { for (const x of [...this]) if (o.has(x)) return false; } else for (const x of o.keys()) if (has.call(this, x)) return false; return true; },\n"
    @"};\n"
    @"for (const k in sets) put(Set.prototype, k, sets[k]);\n"
    @"if (self.URL) {\n"
    @"  put(URL, 'canParse', { canParse(u, b) { try { new URL(u, b); return true; } catch (x) { return false; } } }.canParse);\n"
    @"  put(URL, 'parse', { parse(u, b) { try { return new URL(u, b); } catch (x) { return null; } } }.parse);\n"
    @"}\n"
    @"})();\n";
@interface NSObject (OKWebScripts)
+ (id)pageWorld;
+ (id)worldWithName:(NSString *)n;
- (id)initWithSource:(NSString *)s injectionTime:(NSInteger)t forMainFrameOnly:(BOOL)m inContentWorld:(id)w;
- (void)addUserScript:(id)s;
- (id)userContentController;
@end
static void addWebScripts(void) {
    Class v = NSClassFromString(@"WKWebView"), u = NSClassFromString(@"WKUserContentController"), k = NSClassFromString(@"WKUserScript"), w = NSClassFromString(@"WKContentWorld");
    SEL make = @selector(initWithFrame:configuration:), clear = @selector(removeAllUserScripts);
    Method m = class_getInstanceMethod(v, make), r = class_getInstanceMethod(u, clear);
    if (!m || !r || ![w respondsToSelector:@selector(worldWithName:)] || ![w respondsToSelector:@selector(pageWorld)] || ![u instancesRespondToSelector:@selector(addUserScript:)] ||
        ![k instancesRespondToSelector:@selector(initWithSource:injectionTime:forMainFrameOnly:inContentWorld:)]) return;
    if (strcmp(method_getTypeEncoding(m), "@56@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16@48") || strcmp(method_getTypeEncoding(r), "v16@0:8")) { NSLog(@"OKCompat web pop-ups unchanged"); return; }
    static char has;
    void (^put)(id) = ^(id c) {
        [c addUserScript:[[k alloc] initWithSource:newerJavaScript injectionTime:0 forMainFrameOnly:NO inContentWorld:[w pageWorld]]];
        [c addUserScript:[[k alloc] initWithSource:fixedPopups injectionTime:0 forMainFrameOnly:NO inContentWorld:[w worldWithName:@"OkasiKit"]]];
    };
    id (*made)(id, SEL, CGRect, id) = (void *)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^id(id me, CGRect f, id c) {
        id s = [c userContentController];   // web views can share one
        if (s && !objc_getAssociatedObject(s, &has)) { objc_setAssociatedObject(s, &has, @YES, OBJC_ASSOCIATION_RETAIN); put(s); }
        return made(me, make, f, c); }));
    void (*cleared)(id, SEL) = (void *)method_getImplementation(r);
    method_setImplementation(r, imp_implementationWithBlock(^(id me) { cleared(me, clear); if (objc_getAssociatedObject(me, &has)) put(me); }));
}

#pragma mark - Touch ID and Face ID

// iOS 18's LAContext.domainState: whether the enrolled fingers or face changed, which apps that lock compare with
// what they saw before. iOS 16 has the same value under another name, and only after asking what's possible.
@interface OKDomainState : NSObject
@property (nonatomic) NSInteger biometryType;
@property (nonatomic, copy) NSData *stateHash;
@property (nonatomic, readonly) OKDomainState *biometry, *companion;
@property (nonatomic, readonly) NSSet *availableCompanionTypes;
- (NSData *)stateHashForCompanionType:(NSInteger)type;
@end
@implementation OKDomainState
- (OKDomainState *)biometry { return self; }
- (OKDomainState *)companion { return [OKDomainState new]; }   // unlocking with a watch: not on an iPhone
- (NSSet *)availableCompanionTypes { return [NSSet set]; }
- (NSData *)stateHashForCompanionType:(NSInteger)type { return nil; }
@end
@interface NSObject (OKDomainState)
- (BOOL)canEvaluatePolicy:(NSInteger)policy error:(NSError **)error;
- (NSData *)evaluatedPolicyDomainState;
- (NSInteger)biometryType;
@end
static void addDomainState(void) {
    Class c = NSClassFromString(@"LAContext");
    if (![c instancesRespondToSelector:@selector(evaluatedPolicyDomainState)] || ![c instancesRespondToSelector:@selector(biometryType)]) return;
    add(c, @"domainState", "@16@0:8", ^id(id me) {
        NSObject *own = [c new];   // the app's context shouldn't look used
        OKDomainState *s = [OKDomainState new];
        // 1: with biometry. 2: or the passcode, which still answers while biometry is locked after wrong tries.
        if ([own canEvaluatePolicy:1 error:nil] || [own canEvaluatePolicy:2 error:nil]) s.stateHash = [own evaluatedPolicyDomainState];
        s.biometryType = [own biometryType];
        return s;
    });
}
// iOS 18 can also unlock with a nearby device: 3 is only that, 4 is that or biometry. iOS 16 throws at numbers it
// doesn't know, and an iPhone has no such device, so 4 is plain biometry and 3 isn't available.
static void addPolicies(void) {
    Class c = NSClassFromString(@"LAContext"); SEL can = @selector(canEvaluatePolicy:error:), go = NSSelectorFromString(@"evaluatePolicy:localizedReason:reply:");
    Method m = class_getInstanceMethod(c, can), n = class_getInstanceMethod(c, go);
    if (!m || !n || strcmp(method_getTypeEncoding(m), "B32@0:8q16^@24") || strcmp(method_getTypeEncoding(n), "v40@0:8q16@24@?32")) { NSLog(@"OKCompat policies unchanged"); return; }
    NSError *(^none)(void) = ^{ return [NSError errorWithDomain:@"com.apple.LocalAuthentication" code:-11 userInfo:@{ NSLocalizedDescriptionKey: @"No companion device is available." }]; };
    BOOL (*wasCan)(id, SEL, NSInteger, NSError **) = (void *)method_getImplementation(m);
    void (*wasGo)(id, SEL, NSInteger, id, void (^)(BOOL, NSError *)) = (void *)method_getImplementation(n);
    method_setImplementation(m, imp_implementationWithBlock(^BOOL(id me, NSInteger p, NSError **e) {
        if (p == 3) { if (e) *e = none(); return NO; }
        return wasCan(me, can, p == 4 ? 1 : p, e); }));
    method_setImplementation(n, imp_implementationWithBlock(^(id me, NSInteger p, id why, void (^reply)(BOOL, NSError *)) {
        if (p == 3) { if (reply) dispatch_async(dispatch_get_global_queue(0, 0), ^{ reply(NO, none()); }); return; }
        wasGo(me, go, p == 4 ? 1 : p, why, reply); }));
}

__attribute__((constructor)) static void init(void) {
    addOpus();
    addMethods();
    addDomainState(); addPolicies();
    if (!NSClassFromString(@"UIView")) return;
    addObserving();
    addFallback();
    addPasswordStore(); addGroups();
    addTextSizes();
    addSymbols();
    addTouchThrough();
    addShapePriority(); addFrameProposals(); addLinks(); addBarPictures(); addHiddenTabBar(); addForEach();
    addLineBreaks();
    addColors();
    addImageScale();
    addOverrides();
    addWebStores();
    addWebScripts();
}

// Asked to present while another sheet closes, UIKit waits for it. SwiftUI may ask again meanwhile, and iOS 16
// then presents the same sheet twice, which it treats as a mistake of the app's and ends it.
__attribute__((constructor)) static void presentOnce(void) {
    SEL s = NSSelectorFromString(@"_presentViewController:withAnimationController:completion:");
    Method m = class_getInstanceMethod(UIViewController.class, s);
    if (!m || strcmp(method_getTypeEncoding(m), "v40@0:8@16@24@?32")) { NSLog(@"OKCompat presenting unchanged"); return; }
    void (*was)(id, SEL, UIViewController *, id, dispatch_block_t) = (void *)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(id me, UIViewController *c, id animator, dispatch_block_t done) {
        if ([c isKindOfClass:UIViewController.class] && c.presentingViewController && !c.isBeingDismissed) { if (done) done(); return; }
        was(me, s, c, animator, done);
    }));
}

// iOS 16's lists don't tell their rows when the page around them moves (a side menu sliding away, say), so a row goes
// on expecting touches where it used to be. Rows do take notice of scrolling: when a touch finds the list in a new
// place, scroll it one point and back.
static char listPlace;
static id listHit(UICollectionView *v, SEL s, CGPoint p, UIEvent *e) {
    CGPoint o = [v convertPoint:v.contentOffset toView:nil];
    NSValue *was = objc_getAssociatedObject(v, &listPlace), *now = [NSValue valueWithCGPoint:o];
    if (v.window && ![was isEqual:now] && !v.isTracking && !v.isDecelerating) {
        objc_setAssociatedObject(v, &listPlace, now, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        CGPoint at = v.contentOffset; v.contentOffset = CGPointMake(at.x, at.y + 1); v.contentOffset = at;
    }
    struct objc_super up = { v, class_getSuperclass(objc_getClass("SwiftUI.UpdateCoalescingCollectionView")) };
    return ((id (*)(struct objc_super *, SEL, CGPoint, UIEvent *))objc_msgSendSuper)(&up, s, p, e);
}
__attribute__((constructor)) static void listsNoticeMoves(void) {
    Class c = objc_getClass("SwiftUI.UpdateCoalescingCollectionView"); SEL s = @selector(hitTest:withEvent:);
    Method m = c && [c isSubclassOfClass:UICollectionView.class] ? class_getInstanceMethod(c, s) : NULL;
    if (!m || !class_addMethod(c, s, (IMP)listHit, method_getTypeEncoding(m))) os_log(OS_LOG_DEFAULT, "OKCompat lists unchanged");
}
