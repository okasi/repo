// Smaller iOS 17/18 additions to other frameworks.
import SwiftUI
import UIKit
import Accessibility
import AppIntents
import ActivityKit
import Charts
import Combine
import CryptoKit
import PhotosUI
import StoreKit
import UniformTypeIdentifiers

// MARK: Foundation
extension URL { public init?(string: __shared String, encodingInvalidCharacters: Bool) {
  if let u = NSURL(string: string) { self = u as URL; return }
  guard encodingInvalidCharacters, let s = okEncoded(string), let u = NSURL(string: s) else { return nil }; self = u as URL } }
extension URLComponents { public init?(string: __shared String, encodingInvalidCharacters: Bool) {
  if let c = NSURLComponents(string: string) { self = c as URLComponents; return }
  guard encodingInvalidCharacters, let s = okEncoded(string), let c = NSURLComponents(string: s) else { return nil }; self = c as URLComponents } }
func okEncoded(_ s: String) -> String? { var a = CharacterSet.urlQueryAllowed; a.insert(charactersIn: "#%[]"); return (s as NSString).addingPercentEncoding(withAllowedCharacters: a) }
extension String {
  public func data(using e: String.Encoding, allowLossyConversion: Bool = false) -> Data? { NSString(string: self).data(using: e.rawValue, allowLossyConversion: allowLossyConversion) }
  public init(_characters c: AttributedString.CharacterView) { var s = ""; for x in c { s.append(x) }; self = s } }
extension AttributedString.CharacterView {
  public var _count: Int { var n = 0; for _ in self { n += 1 }; return n }
  public func _index(_ i: AttributedString.Index, offsetBy n: Int) -> AttributedString.Index { var i = i; if n > 0 { for _ in 0..<n { i = index(after: i) } } else { for _ in 0..<(-n) { i = index(before: i) } }; return i } }

// MARK: Accessibility
public protocol _AccessibilityNotifications { var ok: (UIAccessibility.Notification, Any?) { get } }
extension _AccessibilityNotifications { public func post() { UIAccessibility.post(notification: ok.0, argument: ok.1) } }
public enum AccessibilityNotification {
  public struct Announcement: _AccessibilityNotifications { let text: Any; public init(_ s: String) { text = s }; public init(_ s: AttributedString) { text = NSAttributedString(s) }; public var ok: (UIAccessibility.Notification, Any?) { (.announcement, text) } }
  public struct LayoutChanged: _AccessibilityNotifications { let e: Any?; public init(_ e: Any? = nil) { self.e = e }; public var ok: (UIAccessibility.Notification, Any?) { (.layoutChanged, e) } }
  public struct ScreenChanged: _AccessibilityNotifications { let e: Any?; public init(_ e: Any? = nil) { self.e = e }; public var ok: (UIAccessibility.Notification, Any?) { (.screenChanged, e) } } }
extension AttributeScopes.AccessibilityAttributes { @frozen public enum OKAs_AnnouncementPriorityAttribute: AttributedStringKey {
  public enum AnnouncementPriority: String, Codable, Sendable { case low, `default`, high }
  public typealias Value = AnnouncementPriority; public static var name: String { "OKAnnouncementPriority" } }
  public var accessibilitySpeechAnnouncementPriority: OKAs_AnnouncementPriorityAttribute { fatalError() } }   // only its name is ever used

// MARK: previews, never run outside Xcode
@MainActor public struct Preview { public enum ViewTraits { } }
@MainActor public struct PreviewTrait<T> { }
extension Preview { public init(_ name: String? = nil, traits: PreviewTrait<Preview.ViewTraits>..., body: @escaping @MainActor () -> any View) { } }
public protocol PreviewRegistry { static var fileID: String { get }; static var line: Int { get }; static var column: Int { get }
  @MainActor static func makePreview() throws -> Preview
  static var preview: Preview { get } }
extension PreviewRegistry { public static var preview: Preview { unsafeBitCast((), to: Preview.self) } }

// MARK: App Intents
extension AppIntent { public static var isDiscoverable: Bool { true } }
extension AppShortcutsBuilder { public static func buildBlock(_ c: [AppShortcut]...) -> [AppShortcut] { c.flatMap { $0 } }
  public static func buildExpression(_ e: AppShortcut) -> [AppShortcut] { [e] } }
extension AppShortcut {
  @_silgen_name("$s10AppIntents0A8ShortcutV6intent7phrases10shortTitle15systemImageNameACx_SayAA0aC6PhraseVyxGG10Foundation23LocalizedStringResourceVSgSSSgYttcAA0A6IntentRzlufC") static func okOld<I: AppIntent>(intent: __owned I, phrases: __owned [AppShortcutPhrase<I>], shortTitle: __owned LocalizedStringResource?, systemImageName: __owned String?) -> AppShortcut
  @_silgen_name("$s10AppIntents0A8ShortcutV6intent7phrases10shortTitle15systemImageNameACx_SayAA0aC6PhraseVyxGG10Foundation23LocalizedStringResourceVSSYttcAA0A6IntentRzlufC") public static func okNew<I: AppIntent>(intent: __owned I, phrases: __owned [AppShortcutPhrase<I>], shortTitle: __owned LocalizedStringResource, systemImageName: __owned String) -> AppShortcut { okOld(intent: intent, phrases: phrases, shortTitle: shortTitle, systemImageName: systemImageName) } }
extension IntentParameter where Value.ValueType == IntentFile {
  @_silgen_name("$s10AppIntents15IntentParameterCA2A0C4FileV9ValueTypeRtzrlE5title11description7default09supportedG11Identifiers07requestF6Dialog23inputConnectionBehaviorACyxG10Foundation23LocalizedStringResourceV_AQSg09UnwrappedG0QzSgYtSaySSGYtAA0cN0VSgAA05InputpQ0OYttcfC") static func okOld(title: __owned LocalizedStringResource, description: __owned LocalizedStringResource?, default: __owned Value.UnwrappedType?, supportedTypeIdentifiers: __owned [String], requestValueDialog: __owned IntentDialog?, inputConnectionBehavior: __owned InputConnectionBehavior) -> IntentParameter<Value>
  @_silgen_name("$s10AppIntents15IntentParameterCA2A0C4FileV9ValueTypeRtzrlE5title11description7default21supportedContentTypes07requestF6Dialog23inputConnectionBehaviorACyxG10Foundation23LocalizedStringResourceV_AQSg09UnwrappedG0QzSgSay07UniformG11Identifiers6UTTypeVGAA0cO0VSgAA05InputqR0OYttcfC") public static func okNew(title: __owned LocalizedStringResource, description: __owned LocalizedStringResource?, default d: __owned Value.UnwrappedType?, supportedContentTypes: __owned [UTType], requestValueDialog: __owned IntentDialog?, inputConnectionBehavior: __owned InputConnectionBehavior) -> IntentParameter<Value> {
    okOld(title: title, description: description, default: d, supportedTypeIdentifiers: supportedContentTypes.map(\.identifier), requestValueDialog: requestValueDialog, inputConnectionBehavior: inputConnectionBehavior) } }
public protocol LiveActivityIntent: SystemIntent { }

// MARK: others
extension Activity { public static var pushToStartToken: Data? { nil }
  // On iOS 16 this sequence is a struct around one AnyPublisher<Data, Never>; this one never sends.
  public static var pushToStartTokenUpdates: PushTokenUpdates { let p = Empty<Data, Never>(completeImmediately: false).eraseToAnyPublisher()
    guard MemoryLayout<PushTokenUpdates>.size == MemoryLayout.size(ofValue: p) else { fatalError("ActivityKit changed") }
    return withUnsafeBytes(of: p) { b in let r = b.load(as: PushTokenUpdates.self); return r } } }
extension ChartProxy { public var plotFrame: Anchor<CGRect>? { plotAreaFrame } }
extension P256.KeyAgreement.PrivateKey { public init() { self.init(compactRepresentable: true) } }
public struct PHPickerMode: Hashable, Sendable { public static let `default` = PHPickerMode() }
extension PHPickerConfiguration {
  public var mode: PHPickerMode { get { .default } set { } }
  public var disabledCapabilities: PHPickerCapabilities { get { [] } set { } }
  public var edgesWithoutContentMargins: NSDirectionalRectEdge { get { [] } set { } } }
extension StoreKit.Transaction { public var subscriptionStatus: Product.SubscriptionInfo.Status? { get async {
  guard let g = subscriptionGroupID else { return nil }; return try? await Product.SubscriptionInfo.status(for: g).first } } }
