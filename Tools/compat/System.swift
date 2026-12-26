// iOS 17/18 additions to UIKit, StoreKit, PhotosUI, sign-in, networking, and frameworks with little of them.
import SwiftUI
import UIKit
import Accessibility
import AuthenticationServices
import AVKit
import CryptoKit
import LocalAuthentication
import Network
import PhotosUI
import StoreKit
import WebKit

// MARK: UIKit
extension UIWindowScene: UITraitChangeObservable {
  nonisolated public func registerForTraitChanges<T: UITraitEnvironment>(_ t: [any UITraitDefinition.Type], handler: @escaping (T, UITraitCollection) -> ()) -> any UITraitChangeRegistration { okWatch(self, t, handler) }
  public var traitOverrides: UITraitOverrides { get { UITraitOverrides(owner: self) } set { } } }
public struct UITraitActiveAppearance: OKSystemTrait { public static var defaultValue: UIUserInterfaceActiveAppearance { .unspecified }
  static func okRead(_ t: UITraitCollection) -> UIUserInterfaceActiveAppearance { t.activeAppearance }; static func okMake(_ v: UIUserInterfaceActiveAppearance) -> UITraitCollection { .init(activeAppearance: v) } }
public struct UITraitSceneCaptureState: UITraitDefinition { public static var defaultValue: UISceneCaptureState { .inactive } }
public struct UISceneSessionActivationRequest { var role: UISceneSession.Role, activity: NSUserActivity?, options: UIScene.ActivationRequestOptions?
  public init(role: UISceneSession.Role = .windowApplication, userActivity: NSUserActivity? = nil, options: UIScene.ActivationRequestOptions? = nil) { self.role = role; activity = userActivity; self.options = options } }
extension UIApplication { public func activateSceneSession(for r: UISceneSessionActivationRequest, errorHandler: ((any Error) -> Void)? = nil) { requestSceneSessionActivation(nil, userActivity: r.activity, options: r.options, errorHandler: errorHandler) } }
extension UITextItem.MenuConfiguration { public enum OKAs_Preview { case `default`; case view(UIView) } }

// MARK: StoreKit
extension StoreKit.Transaction { public struct OKAs_Reason: RawRepresentable, Hashable, Sendable { public let rawValue: String; public init(rawValue: String) { self.rawValue = rawValue }; public static let purchase = OKAs_Reason(rawValue: "PURCHASE"); public static let renewal = OKAs_Reason(rawValue: "RENEWAL") }
  public var reason: OKAs_Reason { productType == .autoRenewable && originalID != id ? .renewal : .purchase } }
extension Product.SubscriptionInfo.RenewalInfo { public var renewalDate: Date? { nil }
  var okJSON: [String: Any] { (try? JSONSerialization.jsonObject(with: jsonRepresentation)) as? [String: Any] ?? [:] }
  public var renewalPrice: Decimal? { (okJSON["renewalPrice"] as? NSNumber).map { $0.decimalValue / 1000 } }
  public var currency: Locale.Currency? { (okJSON["currency"] as? String).map { Locale.Currency($0) } } }
extension Product.SubscriptionInfo.Status { public static var all: AsyncStream<(groupID: String, statuses: [Product.SubscriptionInfo.Status])> { AsyncStream { $0.finish() } } }
extension AppStore { @MainActor public static func showManageSubscriptions(in s: UIWindowScene, subscriptionGroupID: String) async throws { try await showManageSubscriptions(in: s) } }
extension Product { @MainActor public func purchase(confirmIn s: some UIScene, options: Set<Product.PurchaseOption> = []) async throws -> Product.PurchaseResult { try await purchase(options: options) } }
extension View { public func manageSubscriptionsSheet(isPresented: Binding<Bool>, subscriptionGroupID: String) -> some View { manageSubscriptionsSheet(isPresented: isPresented) } }

// MARK: photos
extension PHPickerMode { public static let compact = PHPickerMode() }
extension PHPickerConfiguration { public struct OKAs_Update: Hashable, @unchecked Sendable { public var selectionLimit: Int?; public init() { } } }
extension PHPickerViewController { public func updatePicker(using u: PHPickerConfiguration.OKAs_Update) { } }

// MARK: sign-in
public struct ASAuthorizationPublicKeyCredentialPRFAssertionInput { public struct InputValues { public var saltInput1: Data, saltInput2: Data?; public init(saltInput1: Data, saltInput2: Data? = nil) { self.saltInput1 = saltInput1; self.saltInput2 = saltInput2 } }
  public static func inputValues(_ v: InputValues, perCredentialInputValues: [Data: InputValues]? = nil) -> Self { .init() } }
public struct ASAuthorizationPublicKeyCredentialPRFAssertionOutput { public let first: SymmetricKey, second: SymmetricKey? }
public struct ASAuthorizationPublicKeyCredentialPRFRegistrationInput { public static func inputValues(_ v: ASAuthorizationPublicKeyCredentialPRFAssertionInput.InputValues) -> Self { .init() }; public static var checkForSupport: Self { .init() } }
public struct ASAuthorizationPublicKeyCredentialPRFRegistrationOutput { public let isSupported: Bool }
extension ASAuthorizationPlatformPublicKeyCredentialAssertion { public var prf: ASAuthorizationPublicKeyCredentialPRFAssertionOutput? { nil } }
extension ASAuthorizationPlatformPublicKeyCredentialAssertionRequest { public var prf: ASAuthorizationPublicKeyCredentialPRFAssertionInput? { get { nil } set { } } }
extension ASAuthorizationPlatformPublicKeyCredentialRegistration { public var prf: ASAuthorizationPublicKeyCredentialPRFRegistrationOutput? { nil } }
extension ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest { public var prf: ASAuthorizationPublicKeyCredentialPRFRegistrationInput? { get { nil } set { } } }
final class OKAnchor: NSObject, ASWebAuthenticationPresentationContextProviding { var session: ASWebAuthenticationSession?
  func presentationAnchor(for s: ASWebAuthenticationSession) -> ASPresentationAnchor { UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first { $0.isKeyWindow } }.first ?? ASPresentationAnchor() } }
extension WebAuthenticationSession { @MainActor public func authenticate(using url: URL, callback: ASWebAuthenticationSession.Callback, preferredBrowserSession p: WebAuthenticationSession.BrowserSession? = nil, additionalHeaderFields: [String: String]) async throws -> URL { let a = OKAnchor()
  return try await withCheckedThrowingContinuation { (c: CheckedContinuation<URL, any Error>) in
    let s = ASWebAuthenticationSession(url: url, callbackURLScheme: (callback as NSObject).value(forKey: "scheme") as? String) { u, e in a.session = nil; if let u { c.resume(returning: u) } else { c.resume(throwing: (e ?? ASWebAuthenticationSessionError(.canceledLogin)) as any Error) } }
    s.presentationContextProvider = a; if let p { s.prefersEphemeralWebBrowserSession = String(describing: p).contains("phemeral") }; a.session = s; s.start() } } }
extension LADomainStateCompanion { public var availableCompanionTypes: Set<LACompanionType> { [] } }

// MARK: others
extension AccessibilitySettings { public static var animatedImagesEnabled: Bool { true }; public static var animatedImagesEnabledDidChangeNotification: Notification.Name { .init("OKAnimatedImages") } }
public struct ProxyConfiguration { public var allowFailover: Bool = false; public init(socksv5Proxy: NWEndpoint) { } }
extension WKWebsiteDataStore { public var proxyConfigurations: [ProxyConfiguration] { get { [] } set { } } }
extension View { public func onCameraCaptureEvent(isEnabled: Bool = true, action: @escaping (AVCaptureEvent) -> ()) -> some View { self } }

// Only changes the declared type, as builders did before iOS 17.
extension _RegexFactory { @_silgen_name("$s17_StringProcessing13_RegexFactoryV27ignoreCapturesInTypedOutputyAA0C0VySsGxAA0C9ComponentRzlF") public func okIgnoreCaptures<C: RegexComponent>(_ c: C) -> Regex<Substring> { unsafeBitCast(c.regex, to: Regex<Substring>.self) } }
