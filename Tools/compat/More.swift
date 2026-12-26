// More iOS 17/18 SwiftUI: observable objects in the environment, container values, tabs, and smaller modifiers.
import SwiftUI
import UIKit
import DeveloperToolsSupport
import UniformTypeIdentifiers

// MARK: observable objects in the environment
struct OKObjectKey<T: AnyObject>: EnvironmentKey { static var defaultValue: T? { nil } }
struct OKObject<T: AnyObject>: Hashable { }
extension EnvironmentValues { public subscript<T: AnyObject & Observable>(t: T.Type) -> T? { get { self[OKObjectKey<T>.self] } set { self[OKObjectKey<T>.self] = newValue } }
  subscript<T: AnyObject>(ok k: OKObject<T>) -> T? { get { self[OKObjectKey<T>.self] } set { self[OKObjectKey<T>.self] = newValue } }
  subscript<T: AnyObject>(okNeeded k: OKObject<T>) -> T { guard let v = self[ok: k] else { fatalError("No Observable object of type \(T.self) found") }; return v } }
extension View { public func environment<T: AnyObject & Observable>(_ o: T?) -> some View { environment(\.[ok: OKObject<T>()], o) } }
extension Environment {
  public init(_ t: Value.Type) where Value: AnyObject, Value: Observable { self.init(\.[okNeeded: OKObject<Value>()]) }
  public init<T: AnyObject & Observable>(_ t: T.Type) where Value == T? { self.init(\.[ok: OKObject<T>()]) } }
extension Bindable where Value: AnyObject, Value: Observable { public init(_ v: Value) { self = Bindable(ok: v) } }

// MARK: images and colours by resource
public struct ImageResource: Hashable, Sendable { let name: String, bundle: OKBundle; public init(name: String, bundle: Bundle) { self.name = name; self.bundle = OKBundle(b: bundle) } }
public struct ColorResource: Hashable, Sendable { let name: String, bundle: OKBundle; public init(name: String, bundle: Bundle) { self.name = name; self.bundle = OKBundle(b: bundle) } }
struct OKBundle: Hashable, @unchecked Sendable { let b: Bundle }
extension Image { public init(_ r: ImageResource) { self.init(r.name, bundle: r.bundle.b) } }
extension Color { public init(_ r: ColorResource) { self.init(r.name, bundle: r.bundle.b) } }
extension Label where Title == Text, Icon == Image { public init(_ k: LocalizedStringKey, image r: ImageResource) { self.init(title: { Text(k) }, icon: { Image(r) }) } }
extension UIColor { public convenience init(resource r: ColorResource) { let c = UIColor(named: r.name, in: r.bundle.b, compatibleWith: nil) ?? .label; self.init { c.resolvedColor(with: $0) } } }
extension UIImage { public convenience init(resource r: ImageResource) { self.init(named: r.name, in: r.bundle.b, compatibleWith: nil)! } }

// MARK: container values
public protocol ContainerValueKey { associatedtype Value; static var defaultValue: Value { get } }
struct OKContainerTrait<K: ContainerValueKey>: _ViewTraitKey { static var defaultValue: K.Value? { nil } }
public struct ContainerValues { var child: _VariadicView_Children.Element?, write: (AnyView) -> AnyView = { $0 }
  public subscript<K: ContainerValueKey>(k: K.Type) -> K.Value { get { child?[OKContainerTrait<K>.self] ?? K.defaultValue }
    set { let w = write; write = { AnyView(w($0)._trait(OKContainerTrait<K>.self, newValue)) } } } }
@frozen public struct _ContainerValueWritingModifier<Value>: ViewModifier { public var keyPath: WritableKeyPath<ContainerValues, Value>, value: Value
  public func body(content: Content) -> some View { var c = ContainerValues(); c[keyPath: keyPath] = value; return c.write(AnyView(content)) } }
extension Subview { public var containerValues: ContainerValues { ContainerValues(child: child) } }
public struct SubviewsCollectionSlice: RandomAccessCollection, View { let all: ArraySlice<Subview>
  public var startIndex: Int { all.startIndex }; public var endIndex: Int { all.endIndex }; public subscript(i: Int) -> Subview { all[i] }; public subscript(r: Range<Int>) -> SubviewsCollectionSlice { .init(all: all[r]) }
  public var body: some View { ForEach(Array(all)) { $0 } } }
public struct IsSelectionEnabledTraitKey: _ViewTraitKey { public static var defaultValue: Bool { true } }

// MARK: transactions
public protocol TransactionKey { associatedtype Value; static var defaultValue: Value { get }; static func _valuesEqual(_ a: Value, _ b: Value) -> Bool }
extension TransactionKey { public static func _valuesEqual(_ a: Value, _ b: Value) -> Bool { false } }
extension TransactionKey where Value: Equatable { public static func _valuesEqual(_ a: Value, _ b: Value) -> Bool { a == b } }
/// iOS 16's transactions take no values of others, so this keeps them for the length of the update they are set in.
enum OKTransactionValues { static var all: [ObjectIdentifier: Any] = [:] }
extension Transaction { public subscript<K: TransactionKey>(k: K.Type) -> K.Value { get { OKTransactionValues.all[ObjectIdentifier(k)] as? K.Value ?? K.defaultValue }
  set { let i = ObjectIdentifier(k); OKTransactionValues.all[i] = newValue; DispatchQueue.main.async { OKTransactionValues.all[i] = nil } } } }
final class OKLast<V> { var v: V?; init() { } }
@frozen public struct _ValueTransactionModifier<Value: Equatable>: ViewModifier { public var value: Value, transform: (inout Transaction) -> Void
  public init(value: Value, transform: @escaping (inout Transaction) -> Void) { self.value = value; self.transform = transform }
  public func body(content: Content) -> some View { content.modifier(OKValueTransaction(value: value, transform: transform)) } }
struct OKValueTransaction<V: Equatable>: ViewModifier { let value: V, transform: (inout Transaction) -> Void; @State var last = OKLast<V>()
  func body(content: Content) -> some View { let changed = last.v != nil && last.v != value; last.v = value; return content.transaction { if changed { transform(&$0) } } } }

// MARK: tabs
@MainActor @preconcurrency public protocol TabContent<TabValue> { associatedtype TabValue: Hashable; associatedtype _IdentifiedView: View = OKTabBody<Self>; @MainActor var _identifiedView: _IdentifiedView { get }; associatedtype Body: TabContent; @MainActor var body: Body { get } }
public struct OKTabBody<C: TabContent>: View { let c: C; public var body: some View { c.body._identifiedView } }
extension TabContent where _IdentifiedView == OKTabBody<Self> { public var _identifiedView: OKTabBody<Self> { .init(c: self) } }
/// The body of those that have none.
public struct OKNoTab<TabValue: Hashable>: TabContent { public var body: OKNoTab<TabValue> { self }; public var _identifiedView: EmptyView { EmptyView() } }
extension TabContent where Body == OKNoTab<TabValue> { public var body: OKNoTab<TabValue> { .init() } }
public struct Tab<Value, Content, Label> { let value: Value, content: Content, label: Label }
extension Tab: TabContent where Value: Hashable, Content: View, Label: View { public typealias TabValue = Value
  nonisolated public init(value: Value, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) { self.value = value; self.content = content(); self.label = label() }
  public typealias Body = OKNoTab<Value>; public var _identifiedView: some View { content.tabItem { label }.tag(value) } }
extension ForEach: TabContent where Content: TabContent { public typealias TabValue = Content.TabValue; public typealias Body = OKNoTab<Content.TabValue>
  public var _identifiedView: some View { ForEach<[Int], Int, Content._IdentifiedView>(Array(0..<data.count), id: \.self) { content(data[data.index(data.startIndex, offsetBy: $0)])._identifiedView } } }
@resultBuilder public struct TabContentBuilder<TabValue: Hashable> { public static func buildBlock<C: TabContent>(_ c: C) -> C { c }
  public struct Content<C: TabContent>: View { let c: C; public var body: some View { c._identifiedView } } }
extension TabView { public init<C: TabContent>(selection: Binding<SelectionValue>, @TabContentBuilder<SelectionValue> content: () -> C) where Content == TabContentBuilder<SelectionValue>.Content<C> {
  let c = content(); self.init(selection: selection) { TabContentBuilder<SelectionValue>.Content(c: c) } } }

// MARK: shapes
public protocol ShapeView<Content>: View { associatedtype Content: Shape; var shape: Content { get } }
extension _ShapeView: ShapeView { }
@frozen public struct FillShapeView<Content: Shape, Style: ShapeStyle, Background: View>: ShapeView {
  var view: ModifiedContent<_ShapeView<Content, Style>, _BackgroundModifier<Background>>
  public var shape: Content { view.content.shape }; public var body: some View { view } }
extension Path {
  public func union(_ o: Path, eoFill: Bool = false) -> Path { Path(cgPath.union(o.cgPath, using: eoFill ? .evenOdd : .winding)) }
  public func intersection(_ o: Path, eoFill: Bool = false) -> Path { Path(cgPath.intersection(o.cgPath, using: eoFill ? .evenOdd : .winding)) }
  public func subtracting(_ o: Path, eoFill: Bool = false) -> Path { Path(cgPath.subtracting(o.cgPath, using: eoFill ? .evenOdd : .winding)) }
  public func normalized(eoFill: Bool = true) -> Path { Path(cgPath.normalized(using: eoFill ? .evenOdd : .winding)) } }

// MARK: colours
extension Color.OKAs_Resolved { public init(colorSpace: Color.RGBColorSpace = .sRGB, red: Float, green: Float, blue: Float, opacity: Float = 1) {
  if colorSpace == .sRGBLinear { self.init(linearRed: red, linearGreen: green, linearBlue: blue, opacity: opacity); return }
  var c = [red, green, blue].map { Self.linear($0) }
  if colorSpace == .displayP3 { let (r, g, b) = (c[0], c[1], c[2]); c = [1.2249 * r - 0.2247 * g, -0.0420 * r + 1.0419 * g, -0.0196 * r - 0.0786 * g + 1.0979 * b] }
  self.init(linearRed: c[0], linearGreen: c[1], linearBlue: c[2], opacity: opacity) } }
extension Color { public func mix(with o: Color, by f: Double, in space: Gradient.ColorSpace = .perceptual) -> Color { let t = CGFloat(Swift.min(Swift.max(f, 0), 1))
  return Color(uiColor: UIColor { [self] c in func parts(_ k: Color) -> [CGFloat] { var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0; UIColor(k).resolvedColor(with: c).getRed(&r, green: &g, blue: &b, alpha: &a); return [r, g, b, a] }
    let a = parts(self), b = parts(o)
    return UIColor(red: a[0] + (b[0] - a[0]) * t, green: a[1] + (b[1] - a[1]) * t, blue: a[2] + (b[2] - a[2]) * t, alpha: a[3] + (b[3] - a[3]) * t) }) } }

// MARK: motion
@MainActor public struct BlurReplaceTransition: Transition { public struct Configuration: Equatable, Sendable { let down: Bool; public static let downUp = Configuration(down: true); public static let upUp = Configuration(down: false) }
  public var configuration: Configuration; public init(configuration: Configuration) { self.configuration = configuration }
  public func body(content: Content, phase: TransitionPhase) -> some View { content.blur(radius: phase.isIdentity ? 0 : 8).opacity(phase.isIdentity ? 1 : 0).scaleEffect(phase.isIdentity ? 1 : phase == .willAppear || configuration.down ? 0.8 : 1.2) } }
extension Transition { public func apply<V: View>(content: V, phase: TransitionPhase) -> some View { body(content: PlaceholderContentView(view: AnyView(content)), phase: phase) } }
public struct CubicKeyframe<Value: Animatable>: KeyframeTrackContent { public typealias Body = Never; public let okSegments: [OKSegment<Value>]
  public init(_ to: Value, duration: Double, startVelocity: Value? = nil, endVelocity: Value? = nil) { okSegments = [OKSegment(to: to, duration: duration, curve: { $0 * $0 * (3 - 2 * $0) })] } }
public struct MoveKeyframe<Value: Animatable>: KeyframeTrackContent { public typealias Body = Never; public let okSegments: [OKSegment<Value>]; public init(_ to: Value) { okSegments = [OKSegment(to: to, duration: 0, curve: { _ in 1 })] } }
extension KeyframesBuilder {
  public static func buildExpression<K: KeyframeTrackContent>(_ k: K) -> K where K.Value == Value { k }
  public static func buildPartialBlock<K: KeyframeTrackContent>(first k: K) -> K where K.Value == Value { k }
  public static func buildPartialBlock(accumulated a: some KeyframeTrackContent<Value>, next b: some KeyframeTrackContent<Value>) -> some KeyframeTrackContent<Value> { OKSegments(okSegments: a.okSegments + b.okSegments) }
  public static func buildFinalResult<K: KeyframeTrackContent>(_ k: K) -> KeyframeTrack<Value, Value, K> where K.Value == Value { KeyframeTrack(content: { k }) } }
public struct OKAs_CGFloat: Animatable { var v: CGFloat; public var animatableData: CGFloat { get { v } set { v = newValue } } }
extension Spring {
  public func velocity<V: VectorArithmetic>(target: V, initialVelocity: V = .zero, time t: Double) -> V { let h = 1e-4, a = value(target: target, initialVelocity: initialVelocity, time: t + h), b = value(target: target, initialVelocity: initialVelocity, time: Swift.max(0, t - h)); var d = a - b; d.scale(by: 1 / (t + h - Swift.max(0, t - h))); return d }
  public func update<V: VectorArithmetic>(value v: inout V, velocity s: inout V, target: V, deltaTime: Double) { let d = target - v, n = value(target: d, initialVelocity: s, time: deltaTime), w = velocity(target: d, initialVelocity: s, time: deltaTime); v += n; s = w } }

// MARK: gestures and scrolling
public struct MagnifyGesture: Gesture {
  public struct Value: Equatable, Sendable { public var time: Date, magnification: CGFloat, velocity: CGFloat, startAnchor: UnitPoint, startLocation: CGPoint }
  public var minimumScaleDelta: CGFloat; public init(minimumScaleDelta: CGFloat = 0.01) { self.minimumScaleDelta = minimumScaleDelta }
  public var body: some Gesture<Value> { MagnificationGesture(minimumScaleDelta: minimumScaleDelta).map { Value(time: Date(), magnification: $0, velocity: 0, startAnchor: .center, startLocation: .zero) } } }
extension ScrollTransitionPhase { public var value: Double { self == .topLeading ? -1 : self == .identity ? 0 : 1 } }
public struct ScrollAnchorRole: Hashable, Sendable { let k: Int; public static var initialOffset: Self { .init(k: 0) }; public static var sizeChanges: Self { .init(k: 1) }; public static var alignment: Self { .init(k: 2) } }
extension ViewAlignedScrollTargetBehavior.LimitBehavior { public static var always: Self { .init() }; public static var alwaysByOne: Self { .init() }; public static var never: Self { .init() } }
extension View {
  public func defaultScrollAnchor(_ a: UnitPoint?, for role: ScrollAnchorRole) -> some View { okScroll { _, s, _ in let w = OKScrollWatch.of(s)
    if role == .alignment { w.placeSet = true; w.place = a; w.align() } else if role == .sizeChanges { w.anchor = a } else if role == .initialOffset, !w.placed, let a { w.placed = true; let old = w.anchor; w.anchor = a; w.toAnchor(a); DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { if w.anchor == a { w.anchor = old } } } } }
  public func containerRelativeFrame(_ axes: Axis.Set, alignment: Alignment = .center, _ length: @escaping (CGFloat, Axis) -> CGFloat) -> some View { modifier(OKContainerFrame(axes: axes, alignment: alignment, length: length)) }
  public func containerRelativeFrame(_ axes: Axis.Set, count: Int, span: Int = 1, spacing: CGFloat, alignment: Alignment = .center) -> some View {
    modifier(OKContainerFrame(axes: axes, alignment: alignment, length: { n, _ in (n - spacing * CGFloat(count - 1)) / CGFloat(count) * CGFloat(span) + spacing * CGFloat(span - 1) })) }
  public func contentMargins(_ edges: Edge.Set = .all, _ i: EdgeInsets, for p: ContentMarginPlacement = .automatic) -> some View { modifier(SafeAreaPaddingModifier(edges: p.k == 2 ? [] : edges, insets: i)) }
  public func onScrollTargetVisibilityChange<I: Hashable>(idType: I.Type, threshold: Double = 0.5, _ action: @escaping ([I]) -> ()) -> some View { self }
  public func OKAs_highPriorityGesture<G: Gesture>(_ g: G, including m: GestureMask = .all) -> some View { modifier(OKHighPriority(gesture: g, mask: m)) }
  @ViewBuilder public func OKAs_gesture<G: Gesture>(_ g: G, including m: GestureMask = .all) -> some View {
    if m == .all, G.self == _EndedGesture<LongPressGesture>.self, let l = OKLongPress(g) { gesture(l) } else { gesture(g, including: m) } }
  public func simultaneousGesture<G: Gesture>(_ g: G, name: String, isEnabled: Bool = true) -> some View { simultaneousGesture(g, including: isEnabled ? .all : .subviews) }
}

// A long press that comes before a button (Claude's + button) takes its short taps too on iOS 16. So it runs
// along with the button instead, and the button is off from when the press has lasted long enough until it's let go.
struct OKHighPriority<G: Gesture>: ViewModifier {
  let gesture: G, mask: GestureMask
  @State private var held = false
  @GestureState private var down = false
  private static var long: Bool { String(reflecting: G.self).contains("SwiftUI.LongPressGesture") }
  @ViewBuilder func body(content: Content) -> some View {
    if Self.long {
      content.allowsHitTesting(!held).simultaneousGesture(gesture.onEnded { _ in held = true }, including: mask)
        .simultaneousGesture(LongPressGesture(minimumDuration: 3600, maximumDistance: 10000).updating($down) { v, s, _ in s = v }, including: mask)
        .onChange(of: down) { if !$0 { held = false } }
    } else { content.highPriorityGesture(gesture, including: mask) }
  }
}

/// A long press inside a button's label (Claude's settings button) also keeps short taps from the button on iOS 16.
/// UIKit's doesn't, and the button doesn't get a touch it has taken.
struct OKLongPress: UIGestureRecognizerRepresentable {
  var press: LongPressGesture?, done: ((Bool) -> ())?
  init?(_ g: Any) { find(g, 0); if press == nil || done == nil { return nil } }
  private mutating func find(_ v: Any, _ depth: Int) {
    if let p = v as? LongPressGesture { press = p } else if let d = v as? (Bool) -> () { done = d } else if depth < 6 { for c in Mirror(reflecting: v).children { find(c.value, depth + 1) } } }
  func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer { UILongPressGestureRecognizer() }
  func updateUIGestureRecognizer(_ r: UILongPressGestureRecognizer, context: Context) { r.minimumPressDuration = press!.minimumDuration; r.allowableMovement = press!.maximumDistance }
  func handleUIGestureRecognizerAction(_ r: UILongPressGestureRecognizer, context: Context) { if r.state == .began { done?(true) } }
}

// MARK: visual effects
extension VisualEffect {
  public func blur(radius: CGFloat, opaque: Bool = false) -> some VisualEffect { var e = okEffect; e.blur += radius; return e }
  public func offset(x: CGFloat = 0, y: CGFloat = 0) -> some VisualEffect { var e = okEffect; e.move.width += x; e.move.height += y; return e }
  public func scaleEffect(x: CGFloat = 1, y: CGFloat = 1, anchor: UnitPoint = .center) -> some VisualEffect { var e = okEffect; e.scale *= x; e.scaleY *= y / Swift.max(x, 0.0001); e.anchor = anchor; return e }
  public func rotationEffect(_ a: Angle, anchor: UnitPoint = .center) -> some VisualEffect { var e = okEffect; e.turn += a.degrees; e.anchor = anchor; return e }
  public func rotation3DEffect(_ a: Angle, axis: (x: CGFloat, y: CGFloat, z: CGFloat), anchor: UnitPoint = .center, anchorZ: CGFloat = 0, perspective: CGFloat = 1) -> some VisualEffect { var e = okEffect; e.tilt = a.degrees; e.axis = [axis.x, axis.y, axis.z]; e.anchor = anchor; e.perspective = perspective; return e }
  public func transformEffect(_ t: CGAffineTransform) -> some VisualEffect { var e = okEffect; e.move.width += t.tx; e.move.height += t.ty; e.scale *= t.a; e.scaleY *= t.d / (t.a == 0 ? 1 : t.a); e.anchor = .topLeading; return e }
  public func colorEffect(_ s: Shader, isEnabled: Bool = true) -> some VisualEffect { okEffect }
  public func layerEffect(_ s: Shader, maxSampleOffset: CGSize, isEnabled: Bool = true) -> some VisualEffect { okEffect } }

// MARK: small types
public struct ToolbarDefaultItemKind { let k: Int; public static let sidebarToggle = ToolbarDefaultItemKind(k: 0); public static let title = ToolbarDefaultItemKind(k: 1); public static let search = ToolbarDefaultItemKind(k: 2) }
public struct ToolbarTitleDisplayMode { let k: Int; public static var automatic: Self { .init(k: 0) }; public static var large: Self { .init(k: 1) }; public static var inline: Self { .init(k: 2) }; public static var inlineLarge: Self { .init(k: 1) } }
public struct SearchPresentationToolbarBehavior { public static var automatic: Self { .init() }; public static var avoidHidingContent: Self { .init() } }
public struct ButtonRepeatBehavior: Hashable, Sendable { let k: Int; public static let automatic = Self(k: 0); public static let enabled = Self(k: 1); public static let disabled = Self(k: 2) }
public struct AccessibilityDirectTouchOptions: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }; public static let silentOnTouch = Self(rawValue: 1); public static let requiresActivation = Self(rawValue: 2) }
public struct PaletteControlGroupStyle: ControlGroupStyle { public init() { }; public func makeBody(configuration c: Configuration) -> some View { HStack { c.content } } }
public struct HighlightHoverEffect: CustomHoverEffect { }
extension CustomHoverEffect where Self == HighlightHoverEffect { public static var highlight: HighlightHoverEffect { .init() } }
public struct PresentationSizingRoot { }
public struct PresentationSizingContext { }
public protocol PresentationSizing { func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize }
extension PresentationSizing { public func fitted(horizontal: Bool, vertical: Bool) -> some PresentationSizing { self }; public func sticky(horizontal: Bool = false, vertical: Bool = false) -> some PresentationSizing { self } }
public struct AutomaticPresentationSizing: PresentationSizing { public func proposedSize(for r: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize { .unspecified } }
public struct FormPresentationSizing: PresentationSizing { public func proposedSize(for r: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize { .unspecified } }
public struct PagePresentationSizing: PresentationSizing { public func proposedSize(for r: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize { .unspecified } }
extension PresentationSizing where Self == AutomaticPresentationSizing { public static var automatic: Self { .init() } }
extension PresentationSizing where Self == FormPresentationSizing { public static var form: Self { .init() } }
extension PresentationSizing where Self == PagePresentationSizing { public static var page: Self { .init() } }
extension RedactionReasons { public static var invalidated: RedactionReasons { .init(rawValue: 1 << 2) } }
extension ContainerBackgroundPlacement { public static var navigation: Self { .init(k: 1) } }
extension MatchedTransitionSourceConfiguration { public func clipShape(_ s: RoundedRectangle) -> some MatchedTransitionSourceConfiguration { self } }
extension SensoryFeedback { public struct Flexibility: Equatable, Sendable { let k: Int; public static let rigid = Self(k: 0); public static let solid = Self(k: 1); public static let soft = Self(k: 2) }
  public static let warning = SensoryFeedback(kind: 3); public static let error = SensoryFeedback(kind: 4); public static let impact = SensoryFeedback(kind: 2)
  public static func impact(flexibility f: Flexibility, intensity: Double = 1) -> SensoryFeedback { .init(kind: 5 + f.k, intensity: intensity) } }
public struct TimeDataSource<Value> { let now: () -> Value }
extension TimeDataSource { public static var currentDate: TimeDataSource<Date> { .init(now: { Date() }) } }
extension Text { public init<V, F: DiscreteFormatStyle>(_ s: TimeDataSource<V>, format: F) where F.FormatInput == V, F.FormatOutput == String { self.init(verbatim: format.format(s.now())) }
  public func typesettingLanguage(_ l: Locale.Language, isEnabled: Bool = true) -> Text { self } }
extension Text.OKAs_Layout { public var isTruncated: Bool { false } }
extension Text.OKAs_Layout.Line { public var origin: CGPoint { .zero } }

struct OKLabelsKey: EnvironmentKey { static var defaultValue: Visibility { .automatic } }
struct OKIndicatorKey: EnvironmentKey { static var defaultValue: Visibility { .automatic } }
struct OKActiveKey: EnvironmentKey { static var defaultValue: Bool { true } }
struct OKCapturedKey: EnvironmentKey { static var defaultValue: Bool { false } }
extension EnvironmentValues {
  public var labelsVisibility: Visibility { get { self[OKLabelsKey.self] } set { self[OKLabelsKey.self] = newValue } }
  public var navigationIndicatorVisibility: Visibility { get { self[OKIndicatorKey.self] } set { self[OKIndicatorKey.self] = newValue } }
  public var appearsActive: Bool { get { self[OKActiveKey.self] } set { self[OKActiveKey.self] = newValue } }
  public var isSceneCaptured: Bool { get { self[OKCapturedKey.self] } set { self[OKCapturedKey.self] = newValue } }
  // iOS 16 only lets its own scrollIndicators(_:) write these.
  public var OKAs_horizontalScrollIndicatorVisibility: ScrollIndicatorVisibility { get { horizontalScrollIndicatorVisibility } set { } }
  public var OKAs_verticalScrollIndicatorVisibility: ScrollIndicatorVisibility { get { verticalScrollIndicatorVisibility } set { } }
  public var accessibilityPlayAnimatedImages: Bool { true } }

// MARK: controls
extension TextField { public init(text: Binding<String>, selection: Binding<TextSelection?>, prompt: Text? = nil, axis: Axis? = nil, @ViewBuilder label: () -> Label) { self.init(text: text, prompt: prompt, axis: axis ?? .horizontal, label: label) } }
extension Picker { public init<V: View>(selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label, @ViewBuilder currentValueLabel: () -> V) { self.init(selection: selection, content: content, label: label) } }
extension WindowGroup { public init(id: String?, title: Text?, @ViewBuilder lazyContent: @escaping () -> Content) { if let id { self.init(id: id, content: lazyContent) } else { self.init(content: lazyContent) } } }

struct OKToolbarTitle: ViewModifier { let mode: ToolbarTitleDisplayMode; func body(content: Content) -> some View { content.navigationBarTitleDisplayMode(mode.k == 1 ? .large : mode.k == 2 ? .inline : .automatic) } }
extension View {
  public func toolbarTitleDisplayMode(_ m: ToolbarTitleDisplayMode) -> some View { modifier(OKToolbarTitle(mode: m)) }
  public func toolbar(removing k: ToolbarDefaultItemKind?) -> some View { self }
  public func searchable(text: Binding<String>, isPresented: Binding<Bool>, placement: SearchFieldPlacement = .automatic, prompt: Text? = nil) -> some View { searchable(text: text, placement: placement, prompt: prompt).modifier(OKSearchShown(shown: isPresented)) }
  public func searchPresentationToolbarBehavior(_ b: SearchPresentationToolbarBehavior) -> some View { self }
  public func buttonRepeatBehavior(_ b: ButtonRepeatBehavior) -> some View { self }
  public func presentationSizing(_ s: some PresentationSizing) -> some View { self }
  public func labelsVisibility(_ v: Visibility) -> some View { environment(\.labelsVisibility, v) }
  // Inlinable in Apple's SDK, so apps rely on exactly this type.
  public func listSectionSpacing(_ s: ListSectionSpacing) -> some View { modifier(_TraitWritingModifier<ListSectionSpacingTraitKey>(value: s)).environment(\.listSectionSpacing, s) }
  public func listSectionSpacing(_ s: CGFloat) -> some View { modifier(_TraitWritingModifier<ListSectionSpacingTraitKey>(value: .custom(s))).environment(\.listSectionSpacing, .custom(s)) }
  public func invalidatableContent(_ on: Bool = true) -> some View { self }
  public func typesettingLanguage(_ l: Locale.Language, isEnabled: Bool = true) -> some View { self }
  public func matchedTransitionSource(id: some Hashable, in namespace: Namespace.ID) -> some View { self }
  public func popover<I: Identifiable, C: View>(item: Binding<I?>, attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds), @ViewBuilder content: @escaping (I) -> C) -> some View { popover(item: item, attachmentAnchor: attachmentAnchor, arrowEdge: .top, content: content) }
  public func fileImporter(isPresented: Binding<Bool>, allowedContentTypes: [UTType], allowsMultipleSelection: Bool, onCompletion: @escaping (Result<[URL], any Error>) -> (), onCancellation: @escaping () -> ()) -> some View {
    modifier(OKImporter(shown: isPresented, types: allowedContentTypes, many: allowsMultipleSelection, done: onCompletion, cancelled: onCancellation)) }
  public func transaction<V: View>(_ t: @escaping (inout Transaction) -> (), @ViewBuilder body: (PlaceholderContentView<Self>) -> V) -> some View { body(PlaceholderContentView(view: AnyView(self))).transaction(t) }
  public func accessibilityLabel<V: View>(@ViewBuilder content: (PlaceholderContentView<Self>) -> V) -> some View { let c = content(PlaceholderContentView(view: AnyView(self))); return accessibilityElement(children: .ignore).accessibilityRepresentation { c } }
  public func accessibilityHint(_ t: Text, isEnabled: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { isEnabled ? accessibilityHint(t) : accessibilityAddTraits([]) }
  public func accessibilityLabel(_ t: Text, isEnabled: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { isEnabled ? accessibilityLabel(t) : accessibilityAddTraits([]) }
  public func accessibilityLabel<S: StringProtocol>(_ t: S, isEnabled: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { isEnabled ? accessibilityLabel(t) : accessibilityAddTraits([]) }
  public func accessibilityValue(_ t: Text, isEnabled: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { isEnabled ? accessibilityValue(t) : accessibilityAddTraits([]) }
  public func accessibilityIdentifier(_ s: String, isEnabled: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { isEnabled ? accessibilityIdentifier(s) : accessibilityAddTraits([]) }
  public func accessibilityInputLabels(_ l: [Text], isEnabled: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { isEnabled ? accessibilityInputLabels(l) : accessibilityAddTraits([]) }
  public func accessibilityActivationPoint(_ p: UnitPoint, isEnabled: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { isEnabled ? accessibilityActivationPoint(p) : accessibilityAddTraits([]) }
  public func accessibilityRespondsToUserInteraction(_ r: Bool, isEnabled: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { isEnabled ? accessibilityRespondsToUserInteraction(r) : accessibilityAddTraits([]) }
}
extension ModifiedContent where Modifier == AccessibilityAttachmentModifier {
  public func accessibilityHint(_ t: Text, isEnabled: Bool) -> ModifiedContent<Content, Modifier> { isEnabled ? accessibilityHint(t) : self }
  public func accessibilityLabel(_ t: Text, isEnabled: Bool) -> ModifiedContent<Content, Modifier> { isEnabled ? accessibilityLabel(t) : self }
  public func accessibilityValue(_ t: Text, isEnabled: Bool) -> ModifiedContent<Content, Modifier> { isEnabled ? accessibilityValue(t) : self }
  public func accessibilityHidden(_ h: Bool, isEnabled: Bool) -> ModifiedContent<Content, Modifier> { isEnabled ? accessibilityHidden(h) : self }
  public func accessibilityIdentifier(_ s: String, isEnabled: Bool) -> ModifiedContent<Content, Modifier> { isEnabled ? accessibilityIdentifier(s) : self }
  public func accessibilityInputLabels(_ l: [Text], isEnabled: Bool) -> ModifiedContent<Content, Modifier> { isEnabled ? accessibilityInputLabels(l) : self }
  public func accessibilityRespondsToUserInteraction(_ r: Bool, isEnabled: Bool) -> ModifiedContent<Content, Modifier> { isEnabled ? accessibilityRespondsToUserInteraction(r) : self }
  public func accessibilityDirectTouch(_ on: Bool, options: AccessibilityDirectTouchOptions = []) -> ModifiedContent<Content, Modifier> { on ? accessibilityAddTraits(.allowsDirectInteraction) : accessibilityRemoveTraits(.allowsDirectInteraction) }
}

/// Opens and closes the search field the app's flag says, and tells the flag when the user does.
struct OKSearchShown: ViewModifier { @Binding var shown: Bool
  final class Box: ObservableObject { weak var sc: UISearchController?; var seen: NSKeyValueObservation? }; @StateObject var box = Box()
  func body(content: Content) -> some View { let want = shown
    return content.background(OKScrollProbe(inside: true) { v, _, _ in
      if box.sc == nil { var r: UIResponder? = v; while let n = r?.next { r = n; if let c = n as? UIViewController, let s = c.navigationItem.searchController ?? c.navigationController?.topViewController?.navigationItem.searchController { box.sc = s; break } }
        box.seen = box.sc?.observe(\.isActive) { s, _ in DispatchQueue.main.async { if shown != s.isActive { shown = s.isActive } } } }
      guard let s = box.sc, s.isActive != want else { return }; s.isActive = want; if want { DispatchQueue.main.async { s.searchBar.becomeFirstResponder() } } }) } }

struct OKImporter: ViewModifier { @Binding var shown: Bool; let types: [UTType], many: Bool, done: (Result<[URL], any Error>) -> (), cancelled: () -> (); @State var got = false
  func body(content: Content) -> some View { content.fileImporter(isPresented: $shown, allowedContentTypes: types, allowsMultipleSelection: many) { got = true; done($0) }
    .onChange(of: shown) { s in if s { got = false } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { if !got { cancelled() } } } } } }
