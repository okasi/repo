// More iOS 17 and 18 API of SwiftUI, UIKit, Charts, App Intents, StoreKit, Network and VisionKit.
import AppIntents
import Charts
import MapKit
import Network
import StoreKit
import SwiftUI
import UIKit
import VisionKit
import WidgetKit
import _MapKit_SwiftUI

// MARK: touches as a gesture
public struct SpatialEventCollection: Collection, Equatable { var all: [Event]
  public struct Event: Identifiable, Hashable { public struct ID: Hashable { let n: Int }
    public enum Kind: Hashable { case touch, pencil, pointer }
    public enum Phase: Hashable { case active, ended, cancelled }
    public var id: ID, timestamp: TimeInterval, kind: Kind, location: CGPoint, phase: Phase; public var modifierKeys: EventModifiers { [] }
    public static func == (a: Event, b: Event) -> Bool { a.id == b.id && a.timestamp == b.timestamp && a.location == b.location && a.phase == b.phase }
    public func hash(into h: inout Hasher) { h.combine(id); h.combine(timestamp) } }
  public struct Iterator: IteratorProtocol { var left: ArraySlice<Event>; public mutating func next() -> Event? { left.popFirst() } }
  public struct Index: Comparable { let n: Int; public static func < (a: Index, b: Index) -> Bool { a.n < b.n } }
  public func makeIterator() -> Iterator { Iterator(left: all[...]) }
  public var startIndex: Index { Index(n: 0) }; public var endIndex: Index { Index(n: all.count) }
  public subscript(i: Index) -> Event { all[i.n] }; public subscript(i: Event.ID) -> Event? { all.first { $0.id == i } }
  public func index(after i: Index) -> Index { Index(n: i.n + 1) } }
public struct SpatialEventGesture: Gesture { public let coordinateSpace: CoordinateSpace
  public init(coordinateSpace: any CoordinateSpaceProtocol = .local) { self.coordinateSpace = coordinateSpace.coordinateSpace }
  public var body: some Gesture<SpatialEventCollection> { DragGesture(minimumDistance: 0, coordinateSpace: coordinateSpace).map { d in
    SpatialEventCollection(all: [.init(id: .init(n: 0), timestamp: d.time.timeIntervalSinceReferenceDate, kind: .touch, location: d.location, phase: .active)]) } } }

// MARK: effects, keyframes, keys, scrolling
extension VisualEffect { public func scaleEffect(_ s: CGSize, anchor: UnitPoint = .center) -> some VisualEffect { scaleEffect(x: s.width, y: s.height, anchor: anchor) } }
extension KeyframesBuilder { public static func buildBlock() -> some KeyframeTrackContent<Value> where Value: Animatable { OKSegments<Value>(okSegments: []) } }
extension KeyframeTrackContentBuilder { public static func buildBlock() -> some KeyframeTrackContent<Value> { OKSegments<Value>(okSegments: []) }
  public static func buildArray(_ c: [some KeyframeTrackContent<Value>]) -> some KeyframeTrackContent<Value> { OKSegments<Value>(okSegments: c.flatMap(\.okSegments)) } }
extension KeyPress { public var characters: String { String(key.character) } }
@frozen public struct AnyScrollTargetBehavior: ScrollTargetBehavior { public var base: any ScrollTargetBehavior
  public init(_ base: some ScrollTargetBehavior) { self.base = base }
  public func updateTarget(_ t: inout ScrollTarget, context: ScrollTargetBehaviorContext) { base.updateTarget(&t, context: context) }
  public func _updateEnvironment(_ e: inout EnvironmentValues, context: _ScrollTargetBehaviorEnvironmentContext) { base._updateEnvironment(&e, context: context) } }

// MARK: tabs
public struct TabRole: Hashable, Sendable { public static var search: TabRole { .init() } }
public struct TabBarPlacement: Hashable, Sendable { let k: Int; public static var bottomBar: Self { .init(k: 0) }; public static var sidebar: Self { .init(k: 1) }; public static var topBar: Self { .init(k: 2) } }
extension EnvironmentValues { public var tabBarPlacement: TabBarPlacement? { nil } }
/// A tab whose view is already made.
public struct OKMadeTab<TabValue: Hashable, V: View>: TabContent { public typealias Body = OKNoTab<TabValue>; public let _identifiedView: V }
public struct AnyTabContent<TabValue: Hashable>: TabContent { public typealias Body = OKNoTab<TabValue>; public let _identifiedView: AnyView
  nonisolated public init<C: TabContent>(_ c: C) where C.TabValue == TabValue { _identifiedView = MainActor.assumeIsolatedOK { AnyView(c._identifiedView) } } }
extension TabContent { public func accessibilityIdentifier(_ id: String, isEnabled: Bool = true) -> some TabContent<TabValue> { OKMadeTab<TabValue, _>(_identifiedView: _identifiedView.accessibilityIdentifier(isEnabled ? id : "")) } }
extension _ConditionalContent: TabContent where TrueContent: TabContent, FalseContent: TabContent, TrueContent.TabValue == FalseContent.TabValue { public typealias TabValue = TrueContent.TabValue; public typealias Body = OKNoTab<TrueContent.TabValue>
  nonisolated public init(storage: Storage) { self = unsafeBitCast(storage, to: Self.self) }   // iOS 16 has just that in it
  @ViewBuilder public var _identifiedView: some View { switch unsafeBitCast(self, to: Storage.self) { case .trueContent(let c): c._identifiedView; case .falseContent(let c): c._identifiedView } } }
extension Tab where Value: Hashable, Content: View, Label: View {
  nonisolated public init(value: Value, role: TabRole?, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel {
    self.init(value: value, content: content, label: { DefaultTabLabel(title: Text(verbatim: role == nil ? "" : UIBarButtonItem.okSearch), icon: Image(systemName: "magnifyingglass")) }) } }
extension UIBarButtonItem { static var okSearch: String { Bundle(for: UIApplication.self).localizedString(forKey: "Search", value: "Search", table: nil) } }
extension ForEach where ID == Data.Element.ID, Content: TabContent, Data.Element: Identifiable {
  public init<T>(_ data: Data, @TabContentBuilder<T> content: @escaping (Data.Element) -> Content) where T == Content.TabValue {
    var f = unsafeBitCast(ForEach<Data, ID, EmptyView>(data) { _ in EmptyView() }, to: Self.self); f.content = content; self = f } }   // what differs is only what the function gives
extension _TabViewValue where Style == SidebarAdaptableTabViewStyle { var asDefault: _TabViewValue<DefaultTabViewStyle, SelectionValue> { unsafeBitCast(self, to: _TabViewValue<DefaultTabViewStyle, SelectionValue>.self) } }
public struct SidebarAdaptableTabViewStyle: TabViewStyle { public init() { }
  public static func _makeView<S>(value: _GraphValue<_TabViewValue<SidebarAdaptableTabViewStyle, S>>, inputs: _ViewInputs) -> _ViewOutputs { DefaultTabViewStyle._makeView(value: value[\.asDefault], inputs: inputs) }
  public static func _makeViewList<S>(value: _GraphValue<_TabViewValue<SidebarAdaptableTabViewStyle, S>>, inputs: _ViewListInputs) -> _ViewListOutputs { DefaultTabViewStyle._makeViewList(value: value[\.asDefault], inputs: inputs) } }

// MARK: views
public struct WindowBackgroundShapeStyle: ShapeStyle { public init() { }; public func _apply(to s: inout _ShapeStyle_Shape) { Color(uiColor: .systemBackground)._apply(to: &s) }; public static func _apply(to t: inout _ShapeStyle_ShapeType) { Color._apply(to: &t) } }
extension View {   // an iPhone has no sidebar, and shows an inspector as a sheet
  public func tabViewSidebarHeader<C: View>(@ViewBuilder content: () -> C) -> some View { self }
  public func tabViewSidebarBottomBar<C: View>(@ViewBuilder content: () -> C) -> some View { self }
  public func inspector<V: View>(isPresented: Binding<Bool>, @ViewBuilder content: () -> V) -> some View { let c = content(); return sheet(isPresented: isPresented) { c } }
  public func inspectorColumnWidth(min: CGFloat? = nil, ideal: CGFloat, max: CGFloat? = nil) -> some View { self }
  public func chartXSelection<P: Plottable>(value: Binding<P?>) -> some View { chartOverlay { p in GeometryReader { g in Color.clear.contentShape(Rectangle()).gesture(
    DragGesture(minimumDistance: 0).onChanged { d in value.wrappedValue = p.value(atX: d.location.x - g[p.plotAreaFrame].minX, as: P.self) }.onEnded { _ in value.wrappedValue = nil }) } } }
  public func chartAngleSelection<P: Plottable>(value: Binding<P?>) -> some View { self } }
extension EnvironmentValues { public var isActivityFullscreen: Bool { false } }
extension Map { @MainActor public init<C: MapContent>(initialPosition: MapCameraPosition, bounds: MapCameraBounds? = nil, interactionModes: MapInteractionModes = .all, scope: Namespace.ID? = nil, @MapContentBuilder content: () -> C) where Content == MapContentView<Never, C> {
  self = unsafeBitCast(MapContentView<Never, C>(position: .constant(initialPosition), modes: interactionModes, selection: .constant(nil), content: content(), first: true), to: Map<Content>.self) } }

// MARK: UIKit
extension UIView { public func registerForTraitChanges(_ t: [any UITraitDefinition.Type], target: Any, action: Selector) -> any UITraitChangeRegistration {
  unsafeBitCast(okRegisterAction(self, okNames(t), target as AnyObject, action).takeUnretainedValue(), to: (any UITraitChangeRegistration).self) } }
extension UIHoverStyle { @_silgen_name("$sSo12UIHoverStyleC5UIKitE5shapeAbC7UIShapeVSg_tcfC") public static func okShape(_ s: __owned UIShape?) -> UIHoverStyle { okHoverStyle().takeRetainedValue() } }
extension UIAction {
  @_silgen_name("$sSo8UIActionC5UIKitE5title8subtitle5image13selectedImage10identifier20discoverabilityTitle10attributes5state7handlerABSS_SSSgSo7UIImageCSgAPSo0A10IdentifieraSgAMSo23UIMenuElementAttributesVSo0pQ5StateVyABctcfC")
  public static func okMake(_ title: __owned String, _ subtitle: __owned String?, _ image: __owned UIImage?, _ selected: __owned UIImage?, _ id: __owned Identifier?, _ long: __owned String?, _ attributes: Attributes, _ state: State, _ handler: @escaping UIActionHandler) -> UIAction {
    UIAction(title: title, subtitle: subtitle, image: state == .on ? selected ?? image : image, identifier: id, discoverabilityTitle: long, attributes: attributes, state: state, handler: handler) } }

extension UICommand {
  @_silgen_name("$sSo9UICommandC5UIKitE5title8subtitle5image13selectedImage6action12propertyList10alternates20discoverabilityTitle10attributes5stateABSS_SSSgSo7UIImageCSgAQ10ObjectiveC8SelectorVypSgSaySo0A9AlternateCGANSo23UIMenuElementAttributesVSo0tU5StateVtcfC")
  public static func okMake(_ title: __owned String, _ subtitle: __owned String?, _ image: __owned UIImage?, _ selected: __owned UIImage?, _ action: Selector, _ list: __owned Any?, _ alternates: __owned [UICommandAlternate], _ long: __owned String?, _ attributes: UIMenuElement.Attributes, _ state: UIMenuElement.State) -> UICommand {
    UICommand(title: title, subtitle: subtitle, image: state == .on ? selected ?? image : image, action: action, propertyList: list, alternates: alternates, discoverabilityTitle: long, attributes: attributes, state: state) } }

// MARK: queues
@_silgen_name("dispatch_async_and_wait_f") func okAsyncAndWait(_ q: DispatchQueue, _ context: UnsafeMutableRawPointer?, _ work: @convention(c) (UnsafeMutableRawPointer?) -> ())
@_silgen_name("dispatch_barrier_async_and_wait_f") func okBarrierAsyncAndWait(_ q: DispatchQueue, _ context: UnsafeMutableRawPointer?, _ work: @convention(c) (UnsafeMutableRawPointer?) -> ())
extension DispatchQueue {
  public func asyncAndWait<T>(execute work: () throws -> T) rethrows -> T { try okWait(okAsyncAndWait, work) { throw $0 } }
  public func asyncAndWait<T>(flags: DispatchWorkItemFlags, execute work: () throws -> T) rethrows -> T { try okWait(flags.contains(.barrier) ? okBarrierAsyncAndWait : okAsyncAndWait, work) { throw $0 } }
  func okWait<T>(_ start: (DispatchQueue, UnsafeMutableRawPointer?, @convention(c) (UnsafeMutableRawPointer?) -> ()) -> (), _ work: () throws -> T, _ rescue: (any Error) throws -> T) rethrows -> T {
    var r: Result<T, any Error>?
    withoutActuallyEscaping(work) { w in
      var run: () -> () = { r = Result { try w() } }
      withUnsafeMutablePointer(to: &run) { start(self, $0) { $0!.assumingMemoryBound(to: (() -> ()).self).pointee() } } }
    switch r! { case .success(let v): return v; case .failure(let e): return try rescue(e) } }
  public func asyncUnsafe(group: DispatchGroup? = nil, qos: DispatchQoS = .unspecified, flags: DispatchWorkItemFlags = [], execute work: @escaping @convention(block) () -> Void) { nonisolated(unsafe) let w = work; async(group: group, qos: qos, flags: flags) { w() } }
  public func asyncAfterUnsafe(deadline: DispatchTime, qos: DispatchQoS = .unspecified, flags: DispatchWorkItemFlags = [], execute work: @escaping @convention(block) () -> Void) { nonisolated(unsafe) let w = work; asyncAfter(deadline: deadline, qos: qos, flags: flags) { w() } }
  public func asyncAfterUnsafe(wallDeadline: DispatchWallTime, qos: DispatchQoS = .unspecified, flags: DispatchWorkItemFlags = [], execute work: @escaping @convention(block) () -> Void) { nonisolated(unsafe) let w = work; asyncAfter(wallDeadline: wallDeadline, qos: qos, flags: flags) { w() } } }

// MARK: other frameworks
extension NWPathMonitor { public struct OKAs_Iterator: AsyncIteratorProtocol { var i: AsyncStream<NWPath>.Iterator; public mutating func next() async -> NWPath? { await i.next() } }
  public func makeAsyncIterator() -> OKAs_Iterator { OKAs_Iterator(i: AsyncStream { c in
    self.pathUpdateHandler = { c.yield($0) }; c.onTermination = { _ in self.cancel() }; self.start(queue: DispatchQueue(label: "okasikit.path")) }.makeAsyncIterator()) } }
extension ImageAnalysisInteractionDelegate { public func textSelectionDidChange(_ i: ImageAnalysisInteraction) { } }
extension StoreKit.Transaction {
  public struct OKAs_Offer: Hashable, Sendable { public struct OKAs_PaymentMode: RawRepresentable, Hashable, Sendable { public let rawValue: String; public init(rawValue: String) { self.rawValue = rawValue }
      public static var freeTrial: Self { .init(rawValue: "FREE_TRIAL") }; public static var payAsYouGo: Self { .init(rawValue: "PAY_AS_YOU_GO") }; public static var payUpFront: Self { .init(rawValue: "PAY_UP_FRONT") } }
    public let id: String?, type: StoreKit.Transaction.OfferType, paymentMode: OKAs_PaymentMode? }
  public var offer: OKAs_Offer? { let j = okJSON; guard let t = j["offerType"] as? Int else { return nil }
    return OKAs_Offer(id: j["offerIdentifier"] as? String, type: .init(rawValue: t), paymentMode: (j["offerDiscountType"] as? String).map { .init(rawValue: $0) }) } }

// MARK: shortcuts with a choice. iOS 16 shows them without.
public protocol AppShortcutOptionsCollectionProtocol { associatedtype Provider: DynamicOptionsProvider; var dynamicOptionsProvider: Provider { get }; var title: LocalizedStringResource { get }; var systemImageName: String? { get } }
public struct AppShortcutOptionsCollection<Provider: DynamicOptionsProvider>: AppShortcutOptionsCollectionProtocol { public let dynamicOptionsProvider: Provider, title: LocalizedStringResource, systemImageName: String?
  public init(_ p: Provider, title: LocalizedStringResource, systemImageName: String? = nil) { dynamicOptionsProvider = p; self.title = title; self.systemImageName = systemImageName } }
public protocol AppShortcutOptionsCollectionSpecification<Value>: Sendable, Sequence where Element == any AppShortcutOptionsCollectionProtocol { associatedtype Value: _IntentValue }
struct OKChoices<Value: _IntentValue>: AppShortcutOptionsCollectionSpecification, @unchecked Sendable { let all: [any AppShortcutOptionsCollectionProtocol]; func makeIterator() -> IndexingIterator<[any AppShortcutOptionsCollectionProtocol]> { all.makeIterator() } }
@resultBuilder public enum AppShortcutOptionsCollectionSpecificationBuilder<Value: _IntentValue> { public static func buildBlock<C: AppShortcutOptionsCollectionProtocol>(_ c: C) -> some AppShortcutOptionsCollectionSpecification<Value> { OKChoices<Value>(all: [c]) } }
public struct AppShortcutParameterPresentationSummaryString<Intent: AppIntent, Value: _IntentValue & Sendable, Parameter: IntentParameter<Value>, ParameterKeyPath: KeyPath<Intent, Parameter>>: ExpressibleByStringInterpolation {
  public init(_ v: String) { }; public init(stringLiteral v: String) { }; public init(stringInterpolation: StringInterpolation) { }
  public struct StringInterpolation: StringInterpolationProtocol { public init(literalCapacity: Int, interpolationCount: Int) { }; public mutating func appendLiteral(_ l: String) { }; public mutating func appendInterpolation(_ s: ParameterKeyPath) { } } }
public struct AppShortcutParameterPresentationSummary<Intent: AppIntent, Value: _IntentValue & Sendable, Parameter: IntentParameter<Value>, ParameterKeyPath: KeyPath<Intent, Parameter>> {
  public init(_ s: AppShortcutParameterPresentationSummaryString<Intent, Value, Parameter, ParameterKeyPath>, table: StaticString? = nil) { } }
public struct AppShortcutParameterPresentation<Intent: AppIntent, Value: _IntentValue & Sendable, Parameter: IntentParameter<Value>, ParameterKeyPath: KeyPath<Intent, Parameter>> {
  public init(for k: ParameterKeyPath, summary: AppShortcutParameterPresentationSummary<Intent, Value, Parameter, ParameterKeyPath>, optionsCollections: () -> some AppShortcutOptionsCollectionSpecification<Value.UnwrappedType>) { } }
extension AppShortcut {
  @_silgen_name("$s10AppIntents0A8ShortcutV6intent7phrases10shortTitle15systemImageName21parameterPresentationACx_SayAA0aC6PhraseVyxGG10Foundation23LocalizedStringResourceVSSYtAA0ac9ParameterL0Vyxq_q0_q1_GtcAA0A6IntentRzAA01_S5ValueR_s8SendableR_AA0sR0Cyq_GRb0_s7KeyPathCyxq0_GRb1_r2_lufC")
  public static func okChoice<I: AppIntent, V: _IntentValue & Sendable, P: IntentParameter<V>, K: KeyPath<I, P>>(intent: __owned I, phrases: __owned [AppShortcutPhrase<I>], shortTitle: __owned LocalizedStringResource, systemImageName: __owned String, parameterPresentation: __owned AppShortcutParameterPresentation<I, V, P, K>) -> AppShortcut {
    okOld(intent: intent, phrases: phrases, shortTitle: shortTitle, systemImageName: systemImageName) } }
