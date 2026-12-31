// iOS 17/18 additions to App Intents' assistant side, StoreKit, UIKit and Charts, and frameworks that are new as a whole.
import SwiftUI
import PassKit
import Accessibility
import UIKit
import AppIntents
import Charts
import CoreSpotlight
import CoreTransferable
import Network
import StoreKit
import UniformTypeIdentifiers

// MARK: App Intents. Apple's assistant doesn't use these on iOS 16; Shortcuts still runs the intents.
public protocol AssistantEnum: AppEnum { }
public protocol AssistantEntity: AppEntity { }
public protocol AssistantIntent: AppIntent { }
public protocol AssistantSchemaEnum: AssistantEnum { static var isAssistantOnly: Bool { get } }
public protocol AssistantSchemaEntity: AssistantEntity { static var isAssistantOnly: Bool { get } }
public protocol AssistantSchemaIntent: AssistantIntent { static var isAssistantOnly: Bool { get } }
extension AssistantSchemaEnum { public static var isAssistantOnly: Bool { false }; public static var typeDisplayRepresentation: TypeDisplayRepresentation { .init(name: "\(String(describing: Self.self))") } }
extension AssistantSchemaEntity { public static var isAssistantOnly: Bool { false }; public static var typeDisplayRepresentation: TypeDisplayRepresentation { .init(name: "\(String(describing: Self.self))") } }
extension AssistantSchemaIntent { public static var isAssistantOnly: Bool { false }; public static var title: LocalizedStringResource { "\(String(describing: Self.self))" } }
public protocol AudioPlaybackIntent: SystemIntent { }
public protocol IndexedEntity: AppEntity { var attributeSet: CSSearchableItemAttributeSet { get }; var hideInSpotlight: Bool { get } }
extension IndexedEntity { public var defaultAttributeSet: CSSearchableItemAttributeSet { let a = CSSearchableItemAttributeSet(contentType: .content); a.displayName = String(localized: displayRepresentation.title); return a }
  public var attributeSet: CSSearchableItemAttributeSet { defaultAttributeSet }; public var hideInSpotlight: Bool { false } }
extension CSSearchableIndex { public func indexAppEntities<E: IndexedEntity>(_ e: [E], priority: Int = 0) async throws { }; public func deleteAppEntities<E: IndexedEntity>(ofType: E.Type) async throws { } }
public protocol _IntentValueRepresentable: _IntentValue { var asIntentValue: any _IntentValue { get }; static var allIntentValueTypes: [any _IntentValue.Type] { get } }
extension DisplayRepresentation { public init(title: LocalizedStringResource, subtitle: LocalizedStringResource? = nil, image: DisplayRepresentation.Image? = nil, synonyms: [LocalizedStringResource]) { self.init(title: title, subtitle: subtitle, image: image) } }
extension IntentFile {
  public var availableContentTypes: [UTType] { [type ?? .data] }
  public func withFile<R>(contentType: UTType, allowOpenInPlace: Bool = false, fileHandler: @escaping (URL, Bool) async throws -> R) async throws -> R {
    if let u = fileURL { return try await fileHandler(u, true) }
    let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: d) }
    let u = d.appendingPathComponent((filename as NSString).lastPathComponent); try data.write(to: u); return try await fileHandler(u, false) } }
extension EntityProperty where Value.ValueType == IntentPerson {
  @_silgen_name("$s10AppIntents14EntityPropertyCA2A12IntentPersonV9ValueTypeRtzrlE5titleACyxG10Foundation23LocalizedStringResourceV_tcfC") static func okOld(title: __owned LocalizedStringResource) -> EntityProperty<Value>
  @_silgen_name("$s10AppIntents14EntityPropertyCA2A12IntentPersonV9ValueTypeRtzrlEACyxGycfC") public static func okNew() -> EntityProperty<Value> { okOld(title: "") } }
extension IntentParameter where Value.ValueType: AppEnum {
  @_silgen_name("$s10AppIntents15IntentParameterCA2A0A4Enum9ValueTypeRpzrlE5title11description7default07requestF6Dialog0k14DisambiguationL023inputConnectionBehavior15supportedValuesACyxG10Foundation23LocalizedStringResourceV_AQSg09UnwrappedG0QzSgYtAA0cL0VSgAxA05InputoP0OYtSayAFGtcfC") static func okOldEnum(title: __owned LocalizedStringResource, description: __owned LocalizedStringResource?, default: __owned Value.UnwrappedType?, requestValueDialog: __owned IntentDialog?, requestDisambiguationDialog: __owned IntentDialog?, inputConnectionBehavior: __owned InputConnectionBehavior, supportedValues: __owned [Value.ValueType]) -> IntentParameter<Value>
  @_silgen_name("$s10AppIntents15IntentParameterCA2A0A4Enum9ValueTypeRpzrlE11description7default07requestF6Dialog0j14DisambiguationK023inputConnectionBehavior15supportedValuesACyxG10Foundation23LocalizedStringResourceVSg_09UnwrappedG0QzSgYtAA0cK0VSgAwA05InputnO0OYtSayAFGtcfC") public static func okEnum(description: __owned LocalizedStringResource?, default d: __owned Value.UnwrappedType?, requestValueDialog: __owned IntentDialog?, requestDisambiguationDialog: __owned IntentDialog?, inputConnectionBehavior: __owned InputConnectionBehavior, supportedValues: __owned [Value.ValueType]) -> IntentParameter<Value> {
    okOldEnum(title: "", description: description, default: d, requestValueDialog: requestValueDialog, requestDisambiguationDialog: requestDisambiguationDialog, inputConnectionBehavior: inputConnectionBehavior, supportedValues: supportedValues) } }
extension IntentParameter where Value.ValueType: AppEntity {
  @_silgen_name("$s10AppIntents15IntentParameterCA2A0A6Entity9ValueTypeRpzrlE5title11description7default07requestF6Dialog0k14DisambiguationL023inputConnectionBehavior5queryACyxG10Foundation23LocalizedStringResourceV_AQSg09UnwrappedG0QzSgAA0cL0VSgAxA05InputoP0OYtqd__tcAA0E5QueryRd__0E0Qyd__AFRSlufC") public static func okQuery<Q: EntityQuery>(title: __owned LocalizedStringResource, description: __owned LocalizedStringResource?, default d: __owned Value.UnwrappedType?, requestValueDialog: __owned IntentDialog?, requestDisambiguationDialog: __owned IntentDialog?, inputConnectionBehavior: __owned InputConnectionBehavior, query: __owned Q) -> IntentParameter<Value> where Q.Entity == Value.ValueType {
    let p = okEntity(title: title, description: description, default: d, requestValueDialog: requestValueDialog, requestDisambiguationDialog: requestDisambiguationDialog, inputConnectionBehavior: inputConnectionBehavior)
    p.okStart(with: d) { await query.defaultResult() }
    return p } }
extension ResolverSpecificationBuilder {
  public struct OKAs_Specification<Output: _IntentValue, each R: Resolver>: ResolverSpecification, @unchecked Sendable { let all: [any Resolver]
    public static func == (a: Self, b: Self) -> Bool { a.all.count == b.all.count }; public func hash(into h: inout Hasher) { h.combine(all.count) }
    public func makeIterator() -> IndexingIterator<[any Resolver]> { all.makeIterator() } }
  public static func buildExpression<R: Resolver>(_ r: R) -> R where R.Output == Property { r }
  public static func buildPartialBlock<R: Resolver>(first r: R) -> OKAs_Specification<Property, R> { .init(all: [r]) } }

// Searching inside an app from Siri or Shortcuts. iOS 16's Siri doesn't ask for it; as a parameter in Shortcuts it is text.
public protocol SearchCriteria: _IntentValue, Hashable, Sendable { associatedtype SearchScopes = Void }
public enum StringSearchScope: String, AppEnum { case general, movies, tv, freeformVideo
  public static var typeDisplayRepresentation: TypeDisplayRepresentation { "Search Scope" }
  public static var caseDisplayRepresentations: [StringSearchScope: DisplayRepresentation] { [.general: "General", .movies: "Movies", .tv: "TV", .freeformVideo: "Video"] } }
public struct StringSearchCriteriaFromStringResolverSpecificification: Resolver {
  public func resolve(from input: String, context: IntentParameterContext<StringSearchCriteria>) async throws -> StringSearchCriteria? { StringSearchCriteria(term: input) } }
public struct StringSearchCriteria: SearchCriteria, Sendable { public typealias SearchScopes = [StringSearchScope]
  public var term: String; public init(term: String) { self.term = term }
  public static var defaultResolverSpecification: some ResolverSpecification { ResolverSpecificationBuilder<StringSearchCriteria>.OKAs_Specification<StringSearchCriteria, StringSearchCriteriaFromStringResolverSpecificification>(all: [StringSearchCriteriaFromStringResolverSpecificification()]) } }
public protocol ShowInAppSearchResultsIntent: SystemIntent { associatedtype Criteria: SearchCriteria; static var searchScopes: Criteria.SearchScopes { get }; var criteria: Criteria { get set } }
extension ShowInAppSearchResultsIntent { public static var openAppWhenRun: Bool { true } }
extension ShowInAppSearchResultsIntent where Criteria.SearchScopes == () { public static var searchScopes: Void { } }
extension ShowInAppSearchResultsIntent where Criteria == StringSearchCriteria { public static var searchScopes: [StringSearchScope] { [.general] } }
extension IntentParameter where Value.ValueType == StringSearchCriteria {   // iOS 16 makes parameters for kinds of values it knows; the one for a payment method takes nothing but texts, and uses nothing of the kind
  @_silgen_name("$s10AppIntents15IntentParameterCA2A0C13PaymentMethodV9ValueTypeRtzrlE5title11description07requestG6Dialog23inputConnectionBehaviorACyxG10Foundation23LocalizedStringResourceV_AOSgAA0cL0VSgAA05InputnO0OYttcfC") static func okPlain(title: __owned LocalizedStringResource, description: __owned LocalizedStringResource?, requestValueDialog: __owned IntentDialog?, inputConnectionBehavior: __owned InputConnectionBehavior) -> IntentParameter<Value>
  @_silgen_name("$s10AppIntents15IntentParameterCA2A20StringSearchCriteriaV9ValueTypeRtzrlE5title11description07requestH6Dialog23inputConnectionBehaviorACyxG10Foundation09LocalizedE8ResourceV_AOSgAA0cM0VSgAA05InputoP0OYttcfC") public static func okCriteria(title: __owned LocalizedStringResource, description: __owned LocalizedStringResource?, requestValueDialog: __owned IntentDialog?, inputConnectionBehavior: __owned InputConnectionBehavior) -> IntentParameter<Value> { okPlain(title: title, description: description, requestValueDialog: requestValueDialog, inputConnectionBehavior: inputConnectionBehavior) }
  @_silgen_name("$s10AppIntents15IntentParameterCA2A20StringSearchCriteriaV9ValueTypeRtzrlE11description07requestH6Dialog23inputConnectionBehaviorACyxG10Foundation09LocalizedE8ResourceVSg_AA0cL0VSgAA05InputnO0OYttcfC") public static func okCriteria(description: __owned LocalizedStringResource?, requestValueDialog: __owned IntentDialog?, inputConnectionBehavior: __owned InputConnectionBehavior) -> IntentParameter<Value> { okPlain(title: "", description: description, requestValueDialog: requestValueDialog, inputConnectionBehavior: inputConnectionBehavior) } }

// MARK: frameworks iOS 16 doesn't have
public final class FinanceStore: @unchecked Sendable { public enum DataType: Hashable, Sendable { case financialData, orders }; public static let shared = FinanceStore()
  public static func isDataAvailable(_ t: DataType) -> Bool { false }
  public enum SaveOrderResult: CaseIterable, Hashable, Sendable { case added, cancelled, newerExisting }
  public func saveOrder(signedArchive: Data) async throws -> SaveOrderResult { .cancelled }
  public func authorizationStatus() async throws -> AuthorizationStatus { .denied }; public func requestAuthorization() async throws -> AuthorizationStatus { .denied } }
public enum AuthorizationStatus: Hashable, Codable, Sendable { case notDetermined, denied, authorized }
public enum AppDistributor: Hashable, Sendable { case appStore, testFlight, marketplace(String), web, other; public static var current: AppDistributor { get async throws { .appStore } } }

// MARK: StoreKit
extension StoreKit.Transaction { var okJSON: [String: Any] { (try? JSONSerialization.jsonObject(with: jsonRepresentation)) as? [String: Any] ?? [:] }
  public var price: Decimal? { (okJSON["price"] as? NSNumber).map { $0.decimalValue / 1000 } }
  public var currency: Locale.Currency? { (okJSON["currency"] as? String).map { Locale.Currency($0) } }
  public var storefront: Storefront { precondition(MemoryLayout<Storefront>.size == 32, "StoreKit changed"); let j = okJSON
    return unsafeBitCast((j["storefront"] as? String ?? "", j["storefrontId"] as? String ?? ""), to: Storefront.self) } }
extension Storefront { public var localeStorage: Locale { Locale(identifier: "en_" + (Locale.Region(countryCode).identifier)) } }
extension Product.SubscriptionPeriod { static func ok(_ n: Int, _ u: Unit) -> Product.SubscriptionPeriod { precondition(MemoryLayout<Product.SubscriptionPeriod>.size == 16, "StoreKit changed"); return unsafeBitCast((u, n), to: Product.SubscriptionPeriod.self) }
  public static var monthly: Self { ok(1, .month) }; public static var yearly: Self { ok(1, .year) }; public static var everyTwoMonths: Self { ok(2, .month) }; public static var everyThreeMonths: Self { ok(3, .month) }; public static var everySixMonths: Self { ok(6, .month) } }
extension Product.SubscriptionOffer.OfferType { public static var winBack: Self { .init(rawValue: "winBack") } }
extension Product.PurchaseOption { public static func winBackOffer(_ o: Product.SubscriptionOffer) -> Product.PurchaseOption { .custom(key: "winBackOffer", value: o.id ?? "") } }

// MARK: UIKit
public struct UITraitDisplayGamut: OKSystemTrait { public static var defaultValue: UIDisplayGamut { .unspecified }
  static func okRead(_ t: UITraitCollection) -> UIDisplayGamut { t.displayGamut }; static func okMake(_ v: UIDisplayGamut) -> UITraitCollection { .init(displayGamut: v) } }
public struct UITraitUserInterfaceLevel: OKSystemTrait { public static var defaultValue: UIUserInterfaceLevel { .unspecified }
  static func okRead(_ t: UITraitCollection) -> UIUserInterfaceLevel { t.userInterfaceLevel }; static func okMake(_ v: UIUserInterfaceLevel) -> UITraitCollection { .init(userInterfaceLevel: v) } }
extension UIMutableTraits {
  public var displayGamut: UIDisplayGamut { get { okGet(UITraitDisplayGamut.self) } set { okSet(UITraitDisplayGamut.self, newValue) } }
  public var userInterfaceLevel: UIUserInterfaceLevel { get { okGet(UITraitUserInterfaceLevel.self) } set { okSet(UITraitUserInterfaceLevel.self, newValue) } }
  public var activeAppearance: UIUserInterfaceActiveAppearance { get { .active } set { } }
  public var imageDynamicRange: UIImage.DynamicRange { get { .standard } set { } }
  public var typesettingLanguage: Locale.Language? { get { nil } set { } } }
public struct UIContentUnavailableConfiguration: UIContentConfiguration, Hashable { public var text: String?, secondaryText: String?, image: UIImage?; public static func empty() -> Self { .init() }; public static func loading() -> Self { .init() }; public static func search() -> Self { .init(text: "No Results", image: UIImage(systemName: "magnifyingglass")) }
  init(text: String? = nil, image: UIImage? = nil) { self.text = text; self.image = image }
  public func updated(for state: any UIConfigurationState) -> Self { self }
  @MainActor public func makeContentView() -> any UIView & UIContentView { OKUnavailable(self) } }
final class OKUnavailable: UIView, UIContentView { var configuration: any UIContentConfiguration { didSet { show() } }; let host = UIHostingController(rootView: AnyView(EmptyView()))
  init(_ c: UIContentUnavailableConfiguration) { configuration = c; super.init(frame: .zero); host.view.backgroundColor = .clear; host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]; host.view.frame = bounds; addSubview(host.view); show() }
  required init?(coder: NSCoder) { nil }
  func show() { guard let c = configuration as? UIContentUnavailableConfiguration else { return }
    host.rootView = AnyView(VStack(spacing: 12) { if let i = c.image { Image(uiImage: i).font(.system(size: 48)).foregroundColor(.secondary) }; if let t = c.text { Text(t).font(.title2.bold()) }; if let t = c.secondaryText { Text(t).font(.subheadline).foregroundColor(.secondary) } }.multilineTextAlignment(.center).padding()) } }

// MARK: Charts and sharing
public struct SectorMark: ChartContent { let part: Double
  public init(angle: PlottableValue<some Plottable>, innerRadius: MarkDimension = .automatic, outerRadius: MarkDimension = .automatic, angularInset: CGFloat? = nil) { part = 0 }
  public var body: some ChartContent { PointMark(x: .value("", 0), y: .value("", 0)).opacity(part) } }   // iOS 16 has no round charts
extension ChartProxy { public var plotSize: CGSize { plotAreaSize }
  public func angle(at p: CGPoint) -> Angle { let s = plotAreaSize; let a = atan2(p.y - s.height / 2, p.x - s.width / 2) + .pi / 2; return Angle(radians: a < 0 ? a + 2 * .pi : a) }
  public func value<P: Plottable>(atAngle a: Angle, as: P.Type = P.self) -> P? { nil } }
extension TransferRepresentation { public func suggestedFileName(_ f: @escaping @Sendable (Item) -> String?) -> some TransferRepresentation<Item> { self } }

extension UIViewController { public var contentUnavailableConfiguration: (any UIContentConfiguration)? { get { nil }
  set { view.viewWithTag(0x0C0FFEE)?.removeFromSuperview(); guard let c = newValue else { return }
    let v = c.makeContentView(); v.tag = 0x0C0FFEE; v.frame = view.bounds; v.autoresizingMask = [.flexibleWidth, .flexibleHeight]; view.addSubview(v) } } }
extension UITraitCollection { public var typesettingLanguage: Locale.Language? { nil } }
extension PurchaseIntent { public var offer: Product.SubscriptionOffer? { nil } }
extension Message.Reason { public static let winBackOffer = Self(rawValue: 3) }
extension AccessibilitySettings { public static var prefersNonBlinkingTextInsertionIndicator: Bool { false } }
extension PKMerchantCapability { public static var capability3DS: PKMerchantCapability { .init(rawValue: 1) } }
/// Links that install apps from other stores: browsers compare every link with it. iOS 16 has no such stores.
public let MarketplaceKitURIScheme: String = "marketplace-kit"
