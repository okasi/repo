// iOS 17/18 additions to App Intents, WidgetKit, Charts, Vision and XPC.
import SwiftUI
import WidgetKit
import AppIntents
import Charts
import UIKit
import Vision
import ImageIO
import XPC

// MARK: App Intents
public protocol ControlConfigurationIntent: AppIntent { associatedtype NeverResult where NeverResult == Never }
extension ControlConfigurationIntent { public func perform() async throws -> NeverResult { throw CancellationError() } }
public protocol ProgressReportingIntent: AppIntent { }
private let okProgress = Progress(totalUnitCount: 100)
extension ProgressReportingIntent { public var progress: Progress { okProgress } }
public protocol AudioRecordingIntent: SystemIntent { }
public protocol CustomURLRepresentationParameterConvertible { var urlRepresentationParameter: String? { get } }
public struct EnumURLRepresentation<Enum: AppEnum>: ExpressibleByStringLiteral { let text: String; public init(stringLiteral v: String) { text = v } }
public protocol URLRepresentableEnum: AppEnum, CustomURLRepresentationParameterConvertible { static var urlRepresentation: EnumURLRepresentation<Self> { get } }
extension URLRepresentableEnum { public var urlRepresentationParameter: String? { String(describing: rawValue) } }
/// Nothing asks for these options on iOS 16, so there is never another parameter's value to depend on.
public final class IntentParameterDependency<Intent: AppIntent>: @unchecked Sendable { init(ok: Void) { }
  @_silgen_name("$s10AppIntents25IntentParameterDependencyCyACyxGs7KeyPathCyxqd_0_GcAA01_C5ValueRd__s8SendableRd__AA0cD0Cyqd__GRbd_0_r0_lufC") public static func okMake() -> IntentParameterDependency<Intent> { .init(ok: ()) }
  public var wrappedValue: IntentProjection<Intent>? { nil } }
@dynamicMemberLookup public final class IntentProjection<Intent: AppIntent> { let i: Intent; init(_ i: Intent) { self.i = i }
  public subscript<V: _IntentValue>(dynamicMember k: KeyPath<Intent, V>) -> V.UnwrappedType { fatalError() } }
public struct OpenURLIntent: AppIntent { public static var title: LocalizedStringResource { "Open URL" }; let url: URL?; public init() { url = nil }; public init(_ u: URL) { url = u }
  @MainActor public func perform() async throws -> some IntentResult { if let url { await UIApplication.shared.open(url) }; return .result() } }

extension IntentParameter where Value.ValueType == String {
  @_silgen_name("$s10AppIntents15IntentParameterCAASS9ValueTypeRtzrlE5title11description7default12inputOptions07requestE6Dialog0J18ConnectionBehaviorACyxG10Foundation23LocalizedStringResourceV_AOSg09UnwrappedF0QzSgYtSSAAE0c5InputK0VSgAA0cM0VSgAA0unO0OYttcfC") static func okOldText(title: __owned LocalizedStringResource, description: __owned LocalizedStringResource?, default: __owned Value.UnwrappedType?, inputOptions: __owned String.IntentInputOptions?, requestValueDialog: __owned IntentDialog?, inputConnectionBehavior: __owned InputConnectionBehavior) -> IntentParameter<Value>
  @_silgen_name("$s10AppIntents15IntentParameterCAASS9ValueTypeRtzrlE11description7default12inputOptions07requestE6Dialog0I18ConnectionBehaviorACyxG10Foundation23LocalizedStringResourceVSg_09UnwrappedF0QzSgYtSSAAE0c5InputJ0VSgAA0cL0VSgAA0tmN0OYttcfC") public static func okText(description: __owned LocalizedStringResource?, default d: __owned Value.UnwrappedType?, inputOptions: __owned String.IntentInputOptions?, requestValueDialog: __owned IntentDialog?, inputConnectionBehavior: __owned InputConnectionBehavior) -> IntentParameter<Value> {
    okOldText(title: "", description: description, default: d, inputOptions: inputOptions, requestValueDialog: requestValueDialog, inputConnectionBehavior: inputConnectionBehavior) } }
extension IntentParameter where Value.ValueType: AppEntity {
  @_silgen_name("$s10AppIntents15IntentParameterCA2A0A6Entity9ValueTypeRpzrlE5title11description07requestF6Dialog0j14DisambiguationK023inputConnectionBehavior15optionsProviderACyxG10Foundation23LocalizedStringResourceV_APSgAA0cK0VSgAtA05InputnO0OYtqd__tcAA014DynamicOptionsQ0Rd__07DefaultF0_AEQYd__AFRSlufC") static func okOldChoice<P: DynamicOptionsProvider>(title: __owned LocalizedStringResource, description: __owned LocalizedStringResource?, requestValueDialog: __owned IntentDialog?, requestDisambiguationDialog: __owned IntentDialog?, inputConnectionBehavior: __owned InputConnectionBehavior, optionsProvider: __owned P) -> IntentParameter<Value> where P.DefaultValue.ValueType == Value.ValueType
  @_silgen_name("$s10AppIntents15IntentParameterCA2A0A6Entity9ValueTypeRpzrlE5title11description7default07requestF6Dialog0k14DisambiguationL023inputConnectionBehavior15optionsProviderACyxG10Foundation23LocalizedStringResourceV_AQSg09UnwrappedG0QzSgAA0cL0VSgAxA05InputoP0OYtqd__tcAA014DynamicOptionsR0Rd__07DefaultF0_AEQYd__AFRSlufC") public static func okChoice<P: DynamicOptionsProvider>(title: __owned LocalizedStringResource, description: __owned LocalizedStringResource?, default d: __owned Value.UnwrappedType?, requestValueDialog: __owned IntentDialog?, requestDisambiguationDialog: __owned IntentDialog?, inputConnectionBehavior: __owned InputConnectionBehavior, optionsProvider: __owned P) -> IntentParameter<Value> where P.DefaultValue.ValueType == Value.ValueType {
    let p = okOldChoice(title: title, description: description, requestValueDialog: requestValueDialog, requestDisambiguationDialog: requestDisambiguationDialog, inputConnectionBehavior: inputConnectionBehavior, optionsProvider: optionsProvider)
    p.okStart(with: d) { await optionsProvider.defaultResult() }
    return p } }
extension IntentParameter where Value.ValueType: AppEntity {
  @_silgen_name("$s10AppIntents15IntentParameterCA2A0A6Entity9ValueTypeRpzrlE5title11description7default07requestF6Dialog0k14DisambiguationL023inputConnectionBehaviorACyxG10Foundation23LocalizedStringResourceV_APSg09UnwrappedG0QzSgYtAA0cL0VSgAwA05InputoP0OYttcfC") static func okOldEntity(title: __owned LocalizedStringResource, description: __owned LocalizedStringResource?, default: __owned Value.UnwrappedType?, requestValueDialog: __owned IntentDialog?, requestDisambiguationDialog: __owned IntentDialog?, inputConnectionBehavior: __owned InputConnectionBehavior) -> IntentParameter<Value>
  @_silgen_name("$s10AppIntents15IntentParameterCA2A0A6Entity9ValueTypeRpzrlE5title11description7default07requestF6Dialog0k14DisambiguationL023inputConnectionBehaviorACyxG10Foundation23LocalizedStringResourceV_APSg09UnwrappedG0QzSgAA0cL0VSgAwA05InputoP0OYttcfC") public static func okEntity(title: __owned LocalizedStringResource, description: __owned LocalizedStringResource?, default d: __owned Value.UnwrappedType?, requestValueDialog: __owned IntentDialog?, requestDisambiguationDialog: __owned IntentDialog?, inputConnectionBehavior: __owned InputConnectionBehavior) -> IntentParameter<Value> {
    okOldEntity(title: title, description: description, default: d, requestValueDialog: requestValueDialog, requestDisambiguationDialog: requestDisambiguationDialog, inputConnectionBehavior: inputConnectionBehavior) } }
// The value a parameter starts with: the app's default, or what its list of choices suggests. iOS 16 only knows defaults written
// into the app, so the others are set here. Suggestions take time and are looked up when a widget needs its settings.
final class OKSuggestion { let get: () async -> Any?; init(_ g: @escaping () async -> Any?) { get = g } }
nonisolated(unsafe) private var okSuggestionKey: UInt8 = 0
protocol OKFillable { func okFill() async }
extension AppEntity { static func okSuggestion() async -> Any? { await defaultQuery.defaultResult() } }
extension IntentParameter: OKFillable {
  func okStart(with d: Value.UnwrappedType?, or suggestion: @escaping () async -> Any?) {
    let given = d.flatMap { ($0 as Any) as? Value }; if let given { wrappedValue = given }
    objc_setAssociatedObject(self, &okSuggestionKey, OKSuggestion(given == nil ? suggestion : { nil }), .OBJC_ASSOCIATION_RETAIN) }
  func okFill() async {   // only for settings just made
    if defaultValue != nil { return }
    var v: Any?
    if let s = objc_getAssociatedObject(self, &okSuggestionKey) as? OKSuggestion { v = await s.get() }
    else if let e = Value.ValueType.self as? any AppEntity.Type { v = await e.okSuggestion() }
    if let v, let new = v as? Value { wrappedValue = new } } }
extension AppIntent {
  static func okFilled() async -> Self { let i = Self(); for c in Mirror(reflecting: i).children { if let p = c.value as? any OKFillable { await p.okFill() } }; return i } }

/// iOS 17 made Never an IntentResult; see build.py.
public struct OKAs_NeverResult: IntentResult { public var value: Never? { nil } }

// MARK: widgets
extension WidgetCenter { @_silgen_name("$s9WidgetKit0A6CenterC21currentConfigurationsSayAA0A4InfoVGyYaKFTj") public func okCurrent() async throws -> [WidgetInfo] { try await withCheckedThrowingContinuation { (c: CheckedContinuation<[WidgetInfo], any Error>) in getCurrentConfigurations { c.resume(with: $0) } } } }
extension EnvironmentValues { public struct OKAs_ShowsWidgetBackgroundKey: EnvironmentKey { public static var defaultValue: Bool { true } }
  public var widgetContentMargins: EdgeInsets { let m = OKWidgetKind.margin(widgetFamily); return EdgeInsets(top: m, leading: m, bottom: m, trailing: m) } }
public struct WidgetAccentedRenderingMode: Hashable, Sendable { let k: Int; public static let accented = Self(k: 0); public static let desaturated = Self(k: 1); public static let accentedDesaturated = Self(k: 2); public static let fullColor = Self(k: 3) }
extension Image { public func widgetAccentedRenderingMode(_ m: WidgetAccentedRenderingMode?) -> some View { self } }
public struct WidgetLocation: Hashable, Sendable { let k: Int; public static let homeScreen = Self(k: 0); public static let lockScreen = Self(k: 1); public static let standBy = Self(k: 2); public static let iPhoneWidgetsOnMac = Self(k: 3) }
extension WidgetConfiguration {
  @MainActor @preconcurrency public func disfavoredLocations(_ l: [WidgetLocation], for f: [WidgetFamily]) -> some WidgetConfiguration { self }
  @MainActor @preconcurrency public func promptsForUserConfiguration() -> some WidgetConfiguration { self } }
extension WidgetInfo { public func widgetConfigurationIntent<I: WidgetConfigurationIntent>(of: I.Type = I.self) -> I? { nil } }
public struct ControlInfo { public let kind: String; public func configurationIntent<I: ControlConfigurationIntent>(of: I.Type = I.self) -> I? { nil } }
public protocol AppIntentControlValueProvider { associatedtype Value; associatedtype Configuration: ControlConfigurationIntent
  func previewValue(configuration: Configuration) -> Value
  func currentValue(configuration: Configuration) async throws -> Value }
@MainActor @preconcurrency public struct AppIntentControlConfiguration<Configuration: ControlConfigurationIntent, Content: ControlWidgetTemplate>: ControlWidgetConfiguration {
  public init<P: AppIntentControlValueProvider>(kind: String, provider: P, content: @escaping (P.Value) -> Content) where Configuration == P.Configuration { }
  public init(kind: String, intent: Configuration.Type = Configuration.self, content: @escaping (Configuration) -> Content) { }
  public var body: some ControlWidgetConfiguration { OKNoControl() } }
extension ControlWidgetConfiguration { public func description(_ d: LocalizedStringResource) -> some ControlWidgetConfiguration { self }; public func promptsForUserConfiguration() -> some ControlWidgetConfiguration { self } }
extension ControlWidgetTemplate { public func privacySensitive(_ s: Bool = true) -> some ControlWidgetTemplate { self }; public func disabled(_ d: Bool) -> some ControlWidgetTemplate { self } }
extension View { @MainActor @preconcurrency public func controlWidgetActionHint(_ t: Text) -> some View { self } }
extension ControlWidgetButton {
  public init(action: Action, @ViewBuilder label: @escaping () -> Label) where ActionLabel == ControlWidgetButtonDefaultActionLabel, Action: OpenIntent { }
}
extension ControlWidgetButton where Label == Text { public init<S: StringProtocol>(_ t: S, action: Action, @ViewBuilder actionLabel: @escaping (Bool) -> ActionLabel) where Action: AppIntent { } }
extension Toggle { public init<I: AppIntent>(isOn: Bool, intent: I, @ViewBuilder label: () -> Label) { self.init(isOn: Binding(get: { isOn }, set: { _ in Task { _ = try? await intent.perform() } }), label: label) } }
extension View { public func accessibilityAction<I: AppIntent>(_ k: AccessibilityActionKind = .default, intent: I) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { accessibilityAction(k) { Task { _ = try? await intent.perform() } } } }

// MARK: Charts
public struct AnnotationOverflowResolution { let x: Strategy, y: Strategy; public init(x: Strategy = .automatic, y: Strategy = .automatic) { self.x = x; self.y = y }
  public struct Boundary { public static let plot = Boundary(); public static let chart = Boundary(); public static let automatic = Boundary() }
  public struct Strategy { public static let fit = Strategy(); public static func fit(to b: Boundary) -> Strategy { .init() }; public static let padScale = Strategy(); public static let disabled = Strategy(); public static let automatic = Strategy() } }
extension ChartContent {
  public func annotation<C: View>(position: AnnotationPosition = .automatic, alignment: Alignment = .center, spacing: CGFloat? = nil, overflowResolution: AnnotationOverflowResolution, @ViewBuilder content: () -> C) -> some ChartContent { annotation(position: position, alignment: alignment, spacing: spacing, content: content) }
  public func zIndex(_ z: Double) -> some ChartContent { self } }
extension View { public func chartGesture<G: Gesture>(_ g: @escaping (ChartProxy) -> G) -> some View { chartOverlay { p in Color.clear.contentShape(Rectangle()).gesture(g(p)) } } }

/// What a chart builder makes of several parts, joined pairwise the way iOS 16's builders do.
@frozen public struct BuilderTuple<each T> { var elements: (repeat each T); public init(elements: (repeat each T)) { self.elements = elements } }
extension BuilderTuple: ChartContent where repeat each T: ChartContent { public var body: some ChartContent { var a: AnyChartContent?
  func add<C: ChartContent>(_ c: C) { if let b = a { a = AnyChartContent(erasing: ChartContentBuilder.buildPartialBlock(accumulated: b, next: c)) } else { a = AnyChartContent(erasing: c) } }
  repeat add(each elements); return a! } }
extension BuilderTuple: AxisContent where repeat each T: AxisContent {
  public static func _makeAxisContent(_ t: Self, _ i: _AxisContentInputs) -> _AxisContentOutputs { var a: AnyAxisContent?
    func add<C: AxisContent>(_ c: C) { if let b = a { a = AnyAxisContent(erasing: AxisContentBuilder.buildPartialBlock(accumulated: b, next: c)) } else { a = AnyAxisContent(erasing: c) } }
    repeat add(each t.elements); return AnyAxisContent._makeAxisContent(a!, i) } }
extension BuilderTuple: AxisMark where repeat each T: AxisMark {
  static func one(_ t: Self) -> AnyAxisMark { var a: AnyAxisMark?
    func add<C: AxisMark>(_ c: C) { if let b = a { a = AnyAxisMark(erasing: AxisMarkBuilder.buildPartialBlock(accumulated: b, next: c)) } else { a = AnyAxisMark(erasing: c) } }
    repeat add(each t.elements); return a! }
  public static func _layoutAxisMark(_ t: Self, _ i: _AxisMarkLayoutInputs) { AnyAxisMark._layoutAxisMark(one(t), i) }
  public static func _renderAxisMark(_ t: Self, _ i: _AxisMarkRenderInputs) -> _AxisMarkRenderOutputs { AnyAxisMark._renderAxisMark(one(t), i) }
  public static func _collectAxisMark(_ t: Self, _ i: _AxisMarkCollectInputs) -> _AxisMarkCollectOutputs { fatalError() }   // only newer iOS asks
}

// MARK: XPC. Apps use Apple's newer classes for extensions iOS 16 doesn't run, so there is only the message type.
public struct XPCDictionary { let o: xpc_object_t; public init(_ o: xpc_object_t) { self.o = o }; public init() { o = xpc_dictionary_create(nil, nil, 0) }
  public func withUnsafeUnderlyingDictionary<R>(_ f: (xpc_object_t) throws -> R) rethrows -> R { try f(o) } }
public struct XPCRichError: Error { }
public protocol XPCPeerHandler { associatedtype Input; associatedtype Output; func handleIncomingRequest(_ m: Input) -> Output?; func handleCancellation(error: XPCRichError) }
