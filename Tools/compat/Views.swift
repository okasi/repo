// iOS 17/18 SwiftUI views, modifiers and environment values. What iOS 16 can draw
// is drawn; what it can't (zoom transitions) leaves the view as it is.
import SwiftUI
import Charts
import UIKit

// MARK: visual effects
public protocol VisualEffect: Sendable, Animatable { var okEffect: OKEffect { get } }
public struct OKEffect: VisualEffect, Equatable { var opacity = 1.0, scale: CGFloat = 1, scaleY: CGFloat = 1, anchor = UnitPoint.center, blur: CGFloat = 0, move = CGSize.zero, turn = 0.0, tilt = 0.0, axis: [CGFloat] = [0, 0, 1], perspective: CGFloat = 1
  func draw<V: View>(_ v: V) -> some View { v.blur(radius: blur).scaleEffect(x: scale, y: scale * scaleY, anchor: anchor).rotationEffect(.degrees(turn), anchor: anchor).rotation3DEffect(.degrees(tilt), axis: (axis[0], axis[1], axis[2]), anchor: anchor, perspective: perspective).offset(move).opacity(self.opacity as Double) }
  public var okEffect: OKEffect { self } }
public struct EmptyVisualEffect: VisualEffect { public init() { }; public var okEffect: OKEffect { OKEffect() } }
extension VisualEffect {
  public func scaleEffect(_ s: CGFloat, anchor: UnitPoint = .center) -> some VisualEffect { var e = okEffect; e.scale *= s; e.anchor = anchor; return e }
  public func opacity(_ o: Double) -> some VisualEffect { var e = okEffect; e.opacity *= o; return e }
}
struct OKVisual<E: VisualEffect>: ViewModifier { let make: (EmptyVisualEffect, GeometryProxy) -> E; @State var fx = OKEffect()
  func body(content: Content) -> some View { fx.draw(content)
    .background(GeometryReader { p in let e = make(EmptyVisualEffect(), p).okEffect
      Color.clear.onAppear { fx = e }.onChange(of: e) { fx = $0 } }) } }
extension View {
  public func visualEffect<E: VisualEffect>(_ effect: @escaping @Sendable (EmptyVisualEffect, GeometryProxy) -> E) -> some View { modifier(OKVisual(make: effect)) }
  public func scrollTransition<E: VisualEffect>(_ c: ScrollTransitionConfiguration = .interactive, axis: Axis? = nil, transition: @escaping @Sendable (EmptyVisualEffect, ScrollTransitionPhase) -> E) -> some View {
    let e = transition(EmptyVisualEffect(), .identity).okEffect; return e.draw(self) }
}
@frozen public struct _GeometryGroupEffect: ViewModifier { public init() { }; public func body(content: Content) -> some View { content } }

// MARK: colours
extension Color {
  @frozen public struct OKAs_Resolved: Hashable, Sendable, ShapeStyle { public func _apply(to s: inout _ShapeStyle_Shape) { Color(self)._apply(to: &s) }; public static func _apply(to t: inout _ShapeStyle_ShapeType) { Color._apply(to: &t) }
    public var linearRed: Float, linearGreen: Float, linearBlue: Float, opacity: Float
    static func gamma(_ v: Float) -> Float { let a = abs(v), r = a <= 0.0031308 ? 12.92 * a : 1.055 * pow(a, 1 / 2.4) - 0.055; return v < 0 ? -r : r }
    static func linear(_ v: Float) -> Float { let a = abs(v), r = a <= 0.04045 ? a / 12.92 : pow((a + 0.055) / 1.055, 2.4); return v < 0 ? -r : r }
    public var red: Float { Self.gamma(linearRed) }
    public var green: Float { Self.gamma(linearGreen) }
    public var blue: Float { Self.gamma(linearBlue) }
    var ui: UIColor { UIColor(red: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(opacity)) }
    public var cgColor: CGColor { ui.cgColor } }
  public init(_ r: OKAs_Resolved) { self.init(uiColor: r.ui) }
  public func resolve(in env: EnvironmentValues) -> OKAs_Resolved {
    let t = UITraitCollection(traitsFrom: [UITraitCollection.current, env.okTraits?.traits ?? UITraitCollection(), UITraitCollection(userInterfaceStyle: env.colorScheme == .dark ? .dark : .light)])
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0; UIColor(self).resolvedColor(with: t).getRed(&r, green: &g, blue: &b, alpha: &a)
    return OKAs_Resolved(linearRed: OKAs_Resolved.linear(Float(r)), linearGreen: OKAs_Resolved.linear(Float(g)), linearBlue: OKAs_Resolved.linear(Float(b)), opacity: Float(a)) }
  public init<T: Hashable & ShapeStyle>(_ style: T) where T.Resolved == Color.OKAs_Resolved {
    self.init(uiColor: UIColor { t in var e = EnvironmentValues(); e.colorScheme = t.userInterfaceStyle == .dark ? .dark : .light
      e.colorSchemeContrastOK(t); return okResolve(style, e)?.ui ?? .label }) }
}
extension EnvironmentValues { mutating func colorSchemeContrastOK(_ t: UITraitCollection) { okTraits = OKTraitsBox(t) } }
/// iOS 16's ShapeStyle has no resolve(in:), so the app's is found in its conformance record.
@_silgen_name("ok_style_resolve") func okStyleResolve(_ out: UnsafeMutableRawPointer, _ env: UnsafeRawPointer, _ value: UnsafeRawPointer, _ type: UnsafeRawPointer, _ witness: UnsafeRawPointer) -> Bool
func okResolve<T: ShapeStyle>(_ s: T, _ env: EnvironmentValues) -> Color.OKAs_Resolved? {
  if let c = s as? Color { return c.resolve(in: env) }   // iOS 16's own type: nothing to find in its record
  if let r = s as? Color.OKAs_Resolved { return r }
  var r = Color.OKAs_Resolved(linearRed: 0, linearGreen: 0, linearBlue: 0, opacity: 0)
  let any: any ShapeStyle = s, wt = withUnsafeBytes(of: any) { $0.load(fromByteOffset: 32, as: UnsafeRawPointer.self) }
  let ok = withUnsafePointer(to: s) { s in withUnsafePointer(to: env) { e in withUnsafeMutablePointer(to: &r) { okStyleResolve($0, e, s, unsafeBitCast(T.self as Any.Type, to: UnsafeRawPointer.self), wt) } } }
  return ok ? r : nil }

// MARK: UIColor(Color). iOS 16's ignores whether it is asked for light or dark: it takes that from the
// SwiftUI environment that came with the traits, and without one it is always light. This gives it one.
@_silgen_name("ok_uicolor_real") func okUIColorReal(_ c: __owned Color) -> UIColor
@_silgen_name("ok_env_traits") func okEnvTraits(_ env: AnyObject) -> Unmanaged<UITraitCollection>?
private let okPlainBox: AnyClass = type(of: unsafeBitCast(Color(uiColor: .red), to: AnyObject.self))
private let okWrapper = NSClassFromString("SwiftUIEnvironmentWrapper")
private let okWrapperAt = okWrapper.flatMap { class_getInstanceVariable($0, "environment") }.map(ivar_getOffset)
private func okStyled(_ t: UITraitCollection) -> UITraitCollection {
  guard t.userInterfaceStyle != .unspecified, let c = okWrapper, let at = okWrapperAt else { return t }
  let dark: ColorScheme = t.userInterfaceStyle == .dark ? .dark : .light, contrast: ColorSchemeContrast = t.accessibilityContrast == .high ? .increased : .standard
  var e = EnvironmentValues()
  if let w = okTraitEnv(t)?.takeUnretainedValue(), type(of: w) == c {
    e = Unmanaged.passUnretained(w).toOpaque().load(fromByteOffset: at, as: EnvironmentValues.self)
    if e.colorScheme == dark && e.colorSchemeContrast == contrast { return t } }
  e.colorScheme = dark; e._colorSchemeContrast = contrast
  guard let n = class_createInstance(c, 0) as AnyObject? else { return t }
  Unmanaged.passUnretained(n).toOpaque().advanced(by: at).initializeMemory(as: EnvironmentValues.self, repeating: e, count: 1)
  return okEnvTraits(n).map { UITraitCollection(traitsFrom: [t, $0.takeUnretainedValue()]) } ?? t }
@_silgen_name("ok_uicolor") func okUIColor(_ c: __owned Color) -> UIColor {
  let b = unsafeBitCast(c, to: AnyObject.self)
  if type(of: b) == okPlainBox, let u = Mirror(reflecting: b).children.first?.value as? UIColor { return u }   // it only wraps one
  let r = okUIColorReal(c)
  return NSStringFromClass(type(of: r)) == "UIDynamicProviderColor" ? UIColor { r.resolvedColor(with: okStyled($0)) } : r }

public struct MeshGradient: ShapeStyle, Equatable, Sendable {
  public enum Locations: Equatable, Sendable { case points([SIMD2<Float>]) }
  public enum Colors: Equatable, Sendable { case colors([Color]) }
  var width: Int, height: Int, colors: Colors
  public init(width: Int, height: Int, locations: Locations, colors: Colors, background: Color = .clear, smoothsColors: Bool = true, colorSpace: Gradient.ColorSpace = .device) { self.width = width; self.height = height; self.colors = colors }
  // The mesh's diagonal, which keeps its colours and direction.
  var flat: LinearGradient { guard case .colors(let c) = colors else { return LinearGradient(colors: [], startPoint: .top, endPoint: .bottom) }
    let n = Swift.max(width, height, 2), d = (0..<n).compactMap { i -> Color? in let k = (i * (height - 1) / (n - 1)) * width + i * (width - 1) / (n - 1); return c.indices.contains(k) ? c[k] : nil }
    return LinearGradient(colors: d, startPoint: .topLeading, endPoint: .bottomTrailing) }
  public func _apply(to shape: inout _ShapeStyle_Shape) { flat._apply(to: &shape) }
  public static func _apply(to type: inout _ShapeStyle_ShapeType) { LinearGradient._apply(to: &type) }
}

// MARK: shapes
@frozen public struct StrokeBorderShapeView<Content: InsettableShape, Style: ShapeStyle, Background: View>: View {
  public var shape: Content
  var view: ModifiedContent<_ShapeView<_StrokedShape<Content.InsetShape>, Style>, _BackgroundModifier<Background>>
  public var body: some View { view }
}
public enum LayoutDirectionBehavior: Hashable, Sendable { case fixed, mirrors(in: LayoutDirection); public static var mirrors: LayoutDirectionBehavior { .mirrors(in: .rightToLeft) } }
extension Shape { @_silgen_name("$s7SwiftUI5ShapeP23layoutDirectionBehaviorAA06LayouteF0OvgTj") public func okBehavior() -> LayoutDirectionBehavior { .mirrors }
  public var layoutDirectionBehavior: LayoutDirectionBehavior { .mirrors } }

// MARK: containers
public struct Subview: View, Identifiable { public struct ID: Hashable { let v: AnyHashable }
  let child: _VariadicView_Children.Element?; var made: AnyView?, n = 0; public var id: ID { ID(v: child?.id ?? AnyHashable(n)) }; public var body: some View { if let child { child } else { made } } }
public struct SubviewsCollection: RandomAccessCollection, View { let all: [Subview]
  public var startIndex: Int { 0 }; public var endIndex: Int { all.count }; public subscript(i: Int) -> Subview { all[i] }; public subscript(r: Range<Int>) -> SubviewsCollectionSlice { .init(all: all[r]) }
  public var body: some View { ForEach(all) { $0 } } }
struct OKSubviewsRoot<R: View>: _VariadicView_MultiViewRoot { let make: (SubviewsCollection) -> R
  func body(children: _VariadicView.Children) -> some View { make(SubviewsCollection(all: children.map { Subview(child: $0) })) } }
public struct GroupElementsOfContent<Subviews: View, Content: View>: View { let base: Subviews, make: (SubviewsCollection) -> Content
  public var body: some View { _VariadicView.Tree(OKSubviewsRoot(make: make)) { base } } }
extension Group { public init<B: View, R: View>(subviews: B, @ViewBuilder transform: @escaping (SubviewsCollection) -> R) where Content == GroupElementsOfContent<B, R> { self.init { GroupElementsOfContent(base: subviews, make: transform) } } }

public struct ContentUnavailableView<Label: View, Description: View, Actions: View>: View { let label: Label, description: Description, actions: Actions
  public init(@ViewBuilder label: () -> Label, @ViewBuilder description: () -> Description, @ViewBuilder actions: () -> Actions) { self.label = label(); self.description = description(); self.actions = actions() }
  public var body: some View { VStack(spacing: 16) {
    VStack(spacing: 6) { label.labelStyle(OKBigLabel()).font(.title2.bold()); description.font(.subheadline).foregroundColor(.secondary) }.multilineTextAlignment(.center)
    actions }.padding().frame(maxWidth: .infinity, maxHeight: .infinity) } }
struct OKBigLabel: LabelStyle { func makeBody(configuration c: Configuration) -> some View { VStack(spacing: 12) { c.icon.font(.system(size: 48)).foregroundColor(.secondary); c.title } } }
public struct SearchUnavailableContent {
  public struct Label: View { let text: String; public var body: some View { SwiftUI.Label(text.isEmpty ? "No Results" : "No Results for “\(text)”", systemImage: "magnifyingglass") } }
  public struct Description: View { public var body: some View { Text("Check the spelling or try a new search.") } }
  public struct Actions: View { public var body: some View { EmptyView() } } }
extension ContentUnavailableView where Label == SearchUnavailableContent.Label, Description == SearchUnavailableContent.Description, Actions == SearchUnavailableContent.Actions {
  public static func search(text: String) -> ContentUnavailableView<SearchUnavailableContent.Label, SearchUnavailableContent.Description, SearchUnavailableContent.Actions> { .init(label: { SearchUnavailableContent.Label(text: text) }, description: { SearchUnavailableContent.Description() }, actions: { SearchUnavailableContent.Actions() }) } }

@frozen public struct LimitedAvailabilityToolbarContent: ToolbarContent, CustomizableToolbarContent { let storage: AnyObject
  @usableFromInline init<C: ToolbarContent>(erasing: C) { storage = NSNull() }
  public var body: some CustomizableToolbarContent { ToolbarItem(id: "ok.empty", placement: .automatic) { EmptyView() } } }

// MARK: text
public protocol TextAttribute: Hashable { }
public protocol TextRenderer: Animatable {
  func draw(layout: Text.OKAs_Layout, in ctx: inout GraphicsContext)
  func sizeThatFits(proposal: ProposedViewSize, text: TextProxy) -> CGSize
  var displayPadding: EdgeInsets { get } }
public struct TextProxy { public func sizeThatFits(_ p: ProposedViewSize) -> CGSize { p.replacingUnspecifiedDimensions() } }
@frozen public struct _TextRendererViewModifier<Renderer: TextRenderer>: ViewModifier { public var renderer: Renderer; public func body(content: Content) -> some View { content } }
extension Text {
  public func customAttribute<T: TextAttribute>(_ v: T) -> Text { self }
  public struct OKAs_Layout: RandomAccessCollection, Equatable {
    @frozen public struct CharacterIndex: Hashable, Sendable { var value: Int }
    @frozen public struct TypographicBounds: Equatable, Sendable { public var origin = CGPoint.zero, width: CGFloat = 0, ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0 }
    @frozen public struct DrawingOptions: OptionSet { public let rawValue: UInt32; public init(rawValue: UInt32) { self.rawValue = rawValue } }
    public struct Line: RandomAccessCollection, Equatable { public var startIndex: Int { 0 }; public var endIndex: Int { 0 }; public subscript(i: Int) -> Run { Run() }; public var typographicBounds: TypographicBounds { .init() } }
    public struct Run: RandomAccessCollection, Equatable { public var startIndex: Int { 0 }; public var endIndex: Int { 0 }; public subscript(i: Int) -> RunSlice { RunSlice(run: self, indices: i..<i + 1) }
      public var typographicBounds: TypographicBounds { .init() }; public subscript<T: TextAttribute>(key: T.Type) -> T? { nil } }
    public struct RunSlice: Equatable { public var run: Run; public var indices: Range<Int>; public var characterIndices: [CharacterIndex] { [] }; public var typographicBounds: TypographicBounds { .init() } }
    public var startIndex: Int { 0 }; public var endIndex: Int { 0 }; public subscript(i: Int) -> Line { Line() } }
  public struct OKAs_LayoutKey: PreferenceKey { public struct AnchoredLayout { public var origin: Anchor<CGPoint>; public var layout: Text.OKAs_Layout }
    public static var defaultValue: [AnchoredLayout] { [] }; public static func reduce(value: inout [AnchoredLayout], nextValue: () -> [AnchoredLayout]) { value += nextValue() } }
}
extension GraphicsContext {
  public func draw(_ r: Text.OKAs_Layout.Run, options: Text.OKAs_Layout.DrawingOptions) { }
  public func draw(_ r: Text.OKAs_Layout.Line, options: Text.OKAs_Layout.DrawingOptions) { }
  public func draw(_ r: Text.OKAs_Layout.RunSlice, options: Text.OKAs_Layout.DrawingOptions) { } }
public struct TextSelection: Hashable { public enum Indices: Hashable { case selection(Range<String.Index>), multiSelection(RangeSet<String.Index>) }
  public var indices: Indices
  public init(range: Range<String.Index>) { indices = .selection(range) }
  public init(ranges: RangeSet<String.Index>) { indices = .multiSelection(ranges) } }
extension TextField where Label == Text { public init<S: StringProtocol>(_ title: S, text: Binding<String>, selection: Binding<TextSelection?>, prompt: Text? = nil, axis: Axis? = nil) { self.init(title, text: text, prompt: prompt, axis: axis ?? .horizontal) } }

// MARK: small types
extension Image { public struct OKAs_DynamicRange: Hashable, Sendable { var k: Int; public static let standard = OKAs_DynamicRange(k: 0); public static let high = OKAs_DynamicRange(k: 1) } }
// iOS 16 has this type without custom(_:), so all of it is replaced.
public struct ListSectionSpacing: Sendable { var v: CGFloat; public static let `default` = ListSectionSpacing(v: 35), compact = ListSectionSpacing(v: 16); public static func custom(_ s: CGFloat) -> ListSectionSpacing { .init(v: s) } }
public struct ListSectionSpacingTraitKey: _ViewTraitKey { public static var defaultValue: ListSectionSpacing? { nil } }
struct OKSpacingKey: EnvironmentKey { static var defaultValue: ListSectionSpacing? { nil } }
struct OKRangeKey: EnvironmentKey { static var defaultValue: Image.OKAs_DynamicRange? { nil } }
extension EnvironmentValues {
  public var listSectionSpacing: ListSectionSpacing? { get { self[OKSpacingKey.self] } set { self[OKSpacingKey.self] = newValue } }
  public var allowedDynamicRange: Image.OKAs_DynamicRange? { get { self[OKRangeKey.self] } set { self[OKRangeKey.self] = newValue } } }
public struct FocusInteractions: OptionSet, Sendable { public var rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let activate = FocusInteractions(rawValue: 1) }
public struct SensoryFeedback: Equatable, Sendable {
  public struct Weight: Equatable, Sendable { let k: Int; public static let light = Weight(k: 0); public static let medium = Weight(k: 1); public static let heavy = Weight(k: 2) }
  var kind: Int, weight = Weight.medium, intensity = 1.0
  public static let success = SensoryFeedback(kind: 0); public static let selection = SensoryFeedback(kind: 1)
  public static func impact(weight: Weight = .medium, intensity: Double = 1) -> SensoryFeedback { .init(kind: 2, weight: weight, intensity: intensity) }
  func play() { DispatchQueue.main.async { switch kind { case 0: UINotificationFeedbackGenerator().notificationOccurred(.success); case 1: UISelectionFeedbackGenerator().selectionChanged(); case 3: UINotificationFeedbackGenerator().notificationOccurred(.warning); case 4: UINotificationFeedbackGenerator().notificationOccurred(.error)
    case 5: UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: intensity); case 7: UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: intensity)
    default: UIImpactFeedbackGenerator(style: weight.k == 0 ? .light : weight.k == 1 ? .medium : .heavy).impactOccurred(intensity: intensity) } } } }
public struct KeyPress: Sendable {
  public struct Phases: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let down = Phases(rawValue: 1); public static let `repeat` = Phases(rawValue: 2) }
  public enum Result: Sendable { case handled, ignored }
  public let key: KeyEquivalent, modifiers: EventModifiers, phase: Phases }
public struct OKAs_KeyEquivalent: Hashable { let character: Character }

public protocol CustomHoverEffect { }
public struct AutomaticHoverEffect: CustomHoverEffect { }
extension CustomHoverEffect where Self == AutomaticHoverEffect { public static var automatic: AutomaticHoverEffect { .init() } }
public protocol NavigationTransition { }
public struct ZoomNavigationTransition: NavigationTransition { }
extension NavigationTransition where Self == ZoomNavigationTransition { public static func zoom<I: Hashable>(sourceID: I, in namespace: Namespace.ID) -> ZoomNavigationTransition { .init() } }
public protocol MatchedTransitionSourceConfiguration: Sendable { }
public struct EmptyMatchedTransitionSourceConfiguration: MatchedTransitionSourceConfiguration { }
extension MatchedTransitionSourceConfiguration { public func background(_ c: Color) -> some MatchedTransitionSourceConfiguration { self } }

extension CoordinateSpaceProtocol where Self == NamedCoordinateSpace {
  public static var scrollView: NamedCoordinateSpace { .init(name: "OKScrollView") }
  public static func scrollView(axis: Axis) -> NamedCoordinateSpace { .init(name: "OKScrollView") } }
extension GeometryProxy { public func bounds(of space: NamedCoordinateSpace) -> CGRect? { let c: CoordinateSpace = space.coordinateSpace, f = frame(in: c); return CGRect(origin: CGPoint(x: -f.minX, y: -f.minY), size: UIScreen.main.bounds.size) } }
extension SpatialTapGesture { public init<C: CoordinateSpaceProtocol>(count: Int = 1, coordinateSpace: C) { let c: CoordinateSpace = coordinateSpace.coordinateSpace; self.init(count: count, coordinateSpace: c) } }
extension AccessibilityTraits { public static var isTabBar: AccessibilityTraits { [] } }
extension ToolbarItemPlacement { public static var topBarLeading: ToolbarItemPlacement { .navigationBarLeading } }
/// A kind iOS 16 doesn't look at: as `.interaction`, areas meant for VoiceOver would take the touches of what is next to them.
extension ContentShapeKinds { public static var accessibility: ContentShapeKinds { .init(rawValue: 1 << 20) } }
extension ContentTransition { public static func numericText(value: Double) -> ContentTransition { .numericText(countsDown: false) } }

// MARK: modifiers
struct OKFeedback<T: Equatable>: ViewModifier { let trigger: T, f: (T, T) -> SensoryFeedback?
  func body(content: Content) -> some View { content.onChange(of: trigger) { [trigger] n in f(trigger, n)?.play() } } }
final class OKAnimBox { var a: Animation? }
extension View {
  public func onGeometryChange<T: Equatable>(for type: T.Type, of transform: @escaping (GeometryProxy) -> T, action: @escaping (T, T) -> ()) -> some View { modifier(OKGeo(of: transform, action: action)) }
  public func sensoryFeedback<T: Equatable>(_ feedback: SensoryFeedback, trigger: T) -> some View { modifier(OKFeedback(trigger: trigger, f: { _, _ in feedback })) }
  public func sensoryFeedback<T: Equatable>(trigger: T, _ feedback: @escaping (T, T) -> SensoryFeedback?) -> some View { modifier(OKFeedback(trigger: trigger, f: feedback)) }
  public func onKeyPress(_ key: KeyEquivalent, action: @escaping () -> KeyPress.Result) -> some View { self }
  public func onKeyPress(_ key: KeyEquivalent, phases: KeyPress.Phases, action: @escaping (KeyPress) -> KeyPress.Result) -> some View { self }
  public func onKeyPress(keys: Set<KeyEquivalent>, phases: KeyPress.Phases = [.down, .repeat], action: @escaping (KeyPress) -> KeyPress.Result) -> some View { self }
  public func hoverEffect<E: CustomHoverEffect>(_ effect: E, isEnabled: Bool = true) -> some View { self }
  public func navigationTransition<T: NavigationTransition>(_ t: T) -> some View { self }
  public func matchedTransitionSource<I: Hashable, C: MatchedTransitionSourceConfiguration>(id: I, in namespace: Namespace.ID, configuration: (EmptyMatchedTransitionSourceConfiguration) -> C) -> some View { self }
  public func focusEffectDisabled(_ disabled: Bool = true) -> some View { self }
  public func focusable(_ on: Bool = true, interactions: FocusInteractions) -> some View { self }
  public func coordinateSpace(_ name: NamedCoordinateSpace) -> some View { coordinateSpace(name: name.name) }
  public func onTapGesture<C: CoordinateSpaceProtocol>(count: Int = 1, coordinateSpace: C, perform action: @escaping (CGPoint) -> ()) -> some View { let c: CoordinateSpace = coordinateSpace.coordinateSpace
    return gesture(SpatialTapGesture(count: count, coordinateSpace: c).onEnded { action($0.location) }) }
  public func onContinuousHover<C: CoordinateSpaceProtocol>(coordinateSpace: C, perform action: @escaping (HoverPhase) -> ()) -> some View { let c: CoordinateSpace = coordinateSpace.coordinateSpace; return onContinuousHover(coordinateSpace: c, perform: action) }
  public func toolbarVisibility(_ v: Visibility, for bars: ToolbarPlacement...) -> some View { let a = bars.first ?? .automatic; return toolbar(v, for: a).toolbar(v, for: bars.count > 1 ? bars[1] : a).toolbar(v, for: bars.count > 2 ? bars[2] : a) }
  public func toolbarBackgroundVisibility(_ v: Visibility, for bars: ToolbarPlacement...) -> some View { let a = bars.first ?? .automatic; return toolbarBackground(v, for: a).toolbarBackground(v, for: bars.count > 1 ? bars[1] : a) }
  public func accessibilityValue<S: StringProtocol>(_ v: S, isEnabled: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { isEnabled ? accessibilityValue(v) : accessibilityAddTraits([]) }
  public func accessibilityHidden(_ h: Bool, isEnabled: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { isEnabled ? accessibilityHidden(h) : accessibilityAddTraits([]) }
  public func navigationDestination<D: Hashable, C: View>(item: Binding<D?>, @ViewBuilder destination: @escaping (D) -> C) -> some View {
    navigationDestination(isPresented: Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })) { if let v = item.wrappedValue { destination(v) } } }
  public func popoverCore<C: View>(isPresented: Binding<Bool>, attachmentAnchor: PopoverAttachmentAnchor, arrowEdges: Edge.Set?, isDetachable: Bool, @ViewBuilder content: @escaping () -> C) -> some View { popover(isPresented: isPresented, attachmentAnchor: attachmentAnchor, arrowEdge: okEdge(arrowEdges), content: content) }
  public func popoverCore<I: Identifiable, C: View>(item: Binding<I?>, attachmentAnchor: PopoverAttachmentAnchor, arrowEdges: Edge.Set?, @ViewBuilder content: @escaping (I) -> C) -> some View { popover(item: item, attachmentAnchor: attachmentAnchor, arrowEdge: okEdge(arrowEdges), content: content) }
  // Animates what the closure adds, not the view it was applied to.
  public func animation<V: View>(_ animation: Animation?, @ViewBuilder body: (PlaceholderContentView<Self>) -> V) -> some View { let b = OKAnimBox()
    return body(PlaceholderContentView(view: AnyView(transaction { $0.animation = b.a }))).transaction { b.a = $0.animation; $0.animation = animation } }
  public func gesture<R: UIGestureRecognizerRepresentable>(_ r: R) -> some View { modifier(OKGestureModifier(rep: r)) }
}
func okEdge(_ s: Edge.Set?) -> Edge { guard let s else { return .top }; return s.contains(.top) ? .top : s.contains(.bottom) ? .bottom : s.contains(.leading) ? .leading : .trailing }

// MARK: UIKit gesture recognisers in SwiftUI
public struct UIGestureRecognizerRepresentableCoordinateSpaceConverter { weak var g: UIGestureRecognizer?; weak var v: UIView?
  func space<C: CoordinateSpaceProtocol>(_ c: C) -> UIView? { let k: CoordinateSpace = c.coordinateSpace; return k == .local ? v : v?.window }
  public func location<C: CoordinateSpaceProtocol>(in c: C) -> CGPoint { g?.location(in: space(c)) ?? .zero }
  public func translation<C: CoordinateSpaceProtocol>(in c: C) -> CGPoint? { (g as? UIPanGestureRecognizer)?.translation(in: space(c)) }
  public func velocity<C: CoordinateSpaceProtocol>(in c: C) -> CGPoint? { (g as? UIPanGestureRecognizer)?.velocity(in: space(c)) } }
public struct UIGestureRecognizerRepresentableContext<R: UIGestureRecognizerRepresentable> { public let coordinator: R.Coordinator; public let converter: UIGestureRecognizerRepresentableCoordinateSpaceConverter }
@preconcurrency @MainActor public protocol UIGestureRecognizerRepresentable {
  associatedtype UIGestureRecognizerType: UIGestureRecognizer
  associatedtype Coordinator = Void
  typealias Context = UIGestureRecognizerRepresentableContext<Self>
  func makeCoordinator(converter: UIGestureRecognizerRepresentableCoordinateSpaceConverter) -> Coordinator
  func makeUIGestureRecognizer(context: Context) -> UIGestureRecognizerType
  func updateUIGestureRecognizer(_ r: UIGestureRecognizerType, context: Context)
  func handleUIGestureRecognizerAction(_ r: UIGestureRecognizerType, context: Context) }
extension UIGestureRecognizerRepresentable { public func updateUIGestureRecognizer(_ r: UIGestureRecognizerType, context: Context) { }; public func handleUIGestureRecognizerAction(_ r: UIGestureRecognizerType, context: Context) { } }
extension UIGestureRecognizerRepresentable where Coordinator == Void { public func makeCoordinator(converter: UIGestureRecognizerRepresentableCoordinateSpaceConverter) { } }
/// The recogniser goes on the hosting view and only takes touches of what it was applied to: views drawn
/// after this one (its background) and before `end` (its overlay). A tap on something above isn't one.
final class OKGestureEnd { weak var view: UIView? }
struct OKGestureModifier<R: UIGestureRecognizerRepresentable>: ViewModifier { let rep: R; @State var end = OKGestureEnd()
  // Both are only markers: an app may move its content away from under them.
  func body(content: Content) -> some View { content.background(OKGestureHost(rep: rep, end: end).allowsHitTesting(false)).overlay(OKGestureEndHost(end: end).allowsHitTesting(false)) } }
final class OKGestureEndView: UIView {}
struct OKGestureEndHost: UIViewRepresentable { let end: OKGestureEnd
  func makeUIView(context: Context) -> UIView { let v = OKGestureEndView(); v.isUserInteractionEnabled = false; end.view = v; return v }
  func updateUIView(_ v: UIView, context: Context) { end.view = v } }
extension UIView {
  /// Whether this one is drawn after `o`. Nil when one contains the other.
  func okIsAbove(_ o: UIView) -> Bool? {
    func path(_ v: UIView) -> [UIView] { var p = [v]; while let s = p.last!.superview { p.append(s) }; return p.reversed() }
    let a = path(self), b = path(o); guard a[0] === b[0], let i = zip(a, b).enumerated().first(where: { $0.element.0 !== $0.element.1 })?.offset else { return nil }
    let all = a[i - 1].subviews; guard let x = all.firstIndex(of: a[i]), let y = all.firstIndex(of: b[i]) else { return nil }; return x > y } }
final class OKGestureView: UIView, UIGestureRecognizerDelegate { var g: UIGestureRecognizer?, fire: (() -> ())?, end: OKGestureEnd?; weak var inner: UIGestureRecognizerDelegate?
  override func hitTest(_ p: CGPoint, with e: UIEvent?) -> UIView? { nil }
  override func didMoveToWindow() { super.didMoveToWindow(); guard let g else { return }
    if window == nil { g.view?.removeGestureRecognizer(g); return }
    var v = superview; while let u = v, !NSStringFromClass(type(of: u)).contains("HostingView") { v = u.superview }
    if let h = v ?? window, g.view !== h { h.addGestureRecognizer(g); if g.delegate !== self { inner = g.delegate; g.delegate = self } } }
  @objc func act() { fire?() }
  func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive t: UITouch) -> Bool {
    if let hit = t.view, hit.okIsAbove(self) == false || end?.view.flatMap({ hit.okIsAbove($0) }) == true { return false }
    return bounds.contains(t.location(in: self)) && (inner?.gestureRecognizer?(g, shouldReceive: t) ?? true)
  }
  override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool { inner?.gestureRecognizerShouldBegin?(g) ?? true }
  func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { inner?.gestureRecognizer?(g, shouldRecognizeSimultaneouslyWith: o) ?? false }
  func gestureRecognizer(_ g: UIGestureRecognizer, shouldRequireFailureOf o: UIGestureRecognizer) -> Bool { inner?.gestureRecognizer?(g, shouldRequireFailureOf: o) ?? false }
  func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy o: UIGestureRecognizer) -> Bool { inner?.gestureRecognizer?(g, shouldBeRequiredToFailBy: o) ?? false }
}
struct OKGestureHost<R: UIGestureRecognizerRepresentable>: UIViewRepresentable { let rep: R, end: OKGestureEnd
  final class C { var context: UIGestureRecognizerRepresentableContext<R>?; var g: R.UIGestureRecognizerType? }
  func makeCoordinator() -> C { C() }
  func makeUIView(context: Context) -> OKGestureView { let v = OKGestureView(), c = context.coordinator
    var conv = UIGestureRecognizerRepresentableCoordinateSpaceConverter(g: nil, v: v)
    let coord = rep.makeCoordinator(converter: conv), g = rep.makeUIGestureRecognizer(context: .init(coordinator: coord, converter: conv))
    conv.g = g; c.context = .init(coordinator: coord, converter: conv); c.g = g; v.g = g; g.addTarget(v, action: #selector(OKGestureView.act)); return v }
  func updateUIView(_ v: OKGestureView, context: Context) { let c = context.coordinator; guard let g = c.g, let x = c.context else { return }
    v.end = end; v.fire = { rep.handleUIGestureRecognizerAction(g, context: x) }; rep.updateUIGestureRecognizer(g, context: x) } }

// MARK: UIKit bridges
public struct _PlatformViewRepresentableLayoutOptions: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue } }
extension UIViewRepresentable { public static func _layoutOptions(_ v: UIViewType) -> _PlatformViewRepresentableLayoutOptions { [] } }
extension UIViewControllerRepresentable { public static func _layoutOptions(_ v: UIViewControllerType) -> _PlatformViewRepresentableLayoutOptions { [] } }
extension UIViewRepresentableContext { public func animate(changes: () -> (), completion: (() -> ())? = nil) { okAnimate(transaction.animation, changes, completion) } }
extension UIView { public static func animate(_ a: Animation, changes: () -> (), completion: (() -> ())? = nil) { okAnimate(a, changes, completion) } }
func okAnimate(_ a: Animation?, _ changes: () -> (), _ completion: (() -> ())?) {
  guard let a else { changes(); completion?(); return }
  withoutActuallyEscaping(changes) { c in UIView.animate(withDuration: okDuration(a), delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0, options: [.allowUserInteraction, .beginFromCurrentState], animations: c, completion: { _ in completion?() }) } }

@_silgen_name("ok_error_type") func okErrorType() -> UnsafeRawPointer { unsafeBitCast((any Error).self as Any.Type, to: UnsafeRawPointer.self) }
@_silgen_name("ok_resolved_type") func okResolvedType() -> UnsafeRawPointer { unsafeBitCast(Color.OKAs_Resolved.self as Any.Type, to: UnsafeRawPointer.self) }
@_silgen_name("ok_resolved_style") func okResolvedStyle() -> UnsafeRawPointer { let s: any ShapeStyle = Color.OKAs_Resolved(linearRed: 0, linearGreen: 0, linearBlue: 0, opacity: 0); return withUnsafeBytes(of: s) { $0.load(fromByteOffset: 32, as: UnsafeRawPointer.self) } }

// Apple's binaries use these conformances' tables directly; runtime.m fills them in at launch.
@_silgen_name("ok_toolbar_table") func okToolbarTable(_ custom: Bool) -> UnsafePointer<UnsafeRawPointer?> {
  let v = LimitedAvailabilityToolbarContent(erasing: ToolbarItem(placement: .automatic) { EmptyView() })
  if custom { let a: any CustomizableToolbarContent = v; return withUnsafeBytes(of: a) { $0.load(fromByteOffset: 32, as: UnsafePointer<UnsafeRawPointer?>.self) } }
  let a: any ToolbarContent = v; return withUnsafeBytes(of: a) { $0.load(fromByteOffset: 32, as: UnsafePointer<UnsafeRawPointer?>.self) } }

// MARK: Section. iOS 17 made it one field (isExpanded) longer, and apps built for 17 and later lay it
// out themselves. So they get this one, which is that long and shows the real one.
public struct OKAs_Section<Parent, Content, Footer> {
  var real: SwiftUI.Section<Parent, Content, Footer>; var isExpanded: Binding<Bool>?
  init(_ h: Parent, _ c: Content, _ f: Footer, _ e: Binding<Bool>? = nil) { real = unsafeBitCast((h, c, f), to: SwiftUI.Section<Parent, Content, Footer>.self); isExpanded = e }
  public static func create(isExpanded: Binding<Bool>?, content: Content, header: Parent, footer: Footer) -> OKAs_Section<Parent, Content, Footer> { .init(header, content, footer, isExpanded) } }
extension OKAs_Section: View where Parent: View, Content: View, Footer: View {
  public var body: some View { OKSectionBody(real: real) }
  public init(header: Parent, footer: Footer, content: () -> Content) { self.init(header, content(), footer) }
  public func collapsible(_ c: Bool) -> some View { self } }
extension OKAs_Section where Parent == EmptyView, Content: View, Footer: View { public init(footer: Footer, content: () -> Content) { self.init(EmptyView(), content(), footer) } }
extension OKAs_Section where Parent: View, Content: View, Footer == EmptyView {
  public init(header: Parent, content: () -> Content) { self.init(header, content(), EmptyView()) }
  public init(isExpanded: Binding<Bool>, content: () -> Content, header: () -> Parent) { self.init(header(), content(), EmptyView(), isExpanded) } }
extension OKAs_Section where Parent == EmptyView, Content: View, Footer == EmptyView { public init(content: () -> Content) { self.init(EmptyView(), content(), EmptyView()) } }
extension OKAs_Section where Parent == Text, Content: View, Footer == EmptyView {
  public init(_ k: LocalizedStringKey, content: () -> Content) { self.init(Text(k), content(), EmptyView()) }
  public init<S: StringProtocol>(_ t: S, content: () -> Content) { self.init(Text(t), content(), EmptyView()) }
  public init(_ k: LocalizedStringKey, isExpanded: Binding<Bool>, content: () -> Content) { self.init(Text(k), content(), EmptyView(), isExpanded) }
  public init<S: StringProtocol>(_ t: S, isExpanded: Binding<Bool>, content: () -> Content) { self.init(Text(t), content(), EmptyView(), isExpanded) } }

/// More tables Apple's binaries use directly: see runtime.m.
@_silgen_name("ok_table") func okTable(_ n: Int) -> UnsafePointer<UnsafeRawPointer?> {
  switch n { case 0: let a: any Animatable = OKAs_Double(v: 0); return withUnsafeBytes(of: a) { $0.load(fromByteOffset: 32, as: UnsafePointer<UnsafeRawPointer?>.self) }
  case 1: let a: any ViewModifier = _GeometryGroupEffect(); return withUnsafeBytes(of: a) { $0.load(fromByteOffset: 32, as: UnsafePointer<UnsafeRawPointer?>.self) }
  case 2: let a: any PreferenceKey.Type = Text.OKAs_LayoutKey.self; return withUnsafeBytes(of: a) { $0.load(fromByteOffset: 8, as: UnsafePointer<UnsafeRawPointer?>.self) }
  case 3: let a: any Decodable.Type = OKAs_Never.self; return withUnsafeBytes(of: a) { $0.load(fromByteOffset: 8, as: UnsafePointer<UnsafeRawPointer?>.self) }
  case 5: let a: any TabViewStyle.Type = TabBarOnlyTabViewStyle.self; return withUnsafeBytes(of: a) { $0.load(fromByteOffset: 8, as: UnsafePointer<UnsafeRawPointer?>.self) }
  case 6: let a: any UIContentConfiguration.Type = UIContentUnavailableConfiguration.self; return withUnsafeBytes(of: a) { $0.load(fromByteOffset: 8, as: UnsafePointer<UnsafeRawPointer?>.self) }
  case 7: let a: any ChartContent.Type = SectorMark.self; return withUnsafeBytes(of: a) { $0.load(fromByteOffset: 8, as: UnsafePointer<UnsafeRawPointer?>.self) }
  case 8: let a: any TabViewStyle.Type = SidebarAdaptableTabViewStyle.self; return withUnsafeBytes(of: a) { $0.load(fromByteOffset: 8, as: UnsafePointer<UnsafeRawPointer?>.self) }
  case 9: let a: any ShapeStyle.Type = Color.OKAs_Resolved.self; return withUnsafeBytes(of: a) { $0.load(fromByteOffset: 8, as: UnsafePointer<UnsafeRawPointer?>.self) }
  case 10: let a: any View.Type = Subview.self; return withUnsafeBytes(of: a) { $0.load(fromByteOffset: 8, as: UnsafePointer<UnsafeRawPointer?>.self) }
  default: let a: any Encodable.Type = OKAs_Never.self; return withUnsafeBytes(of: a) { $0.load(fromByteOffset: 8, as: UnsafePointer<UnsafeRawPointer?>.self) } } }

/// One link of the kind SwiftUI's inputs, environment and transactions are chains of, see addLinks in newapi.m.
@_cdecl("ok_a_link") func okALink(_ use: @convention(block) (UnsafeRawPointer?) -> Void) {
  var t = Transaction(); t.disablesAnimations = true; withExtendedLifetime(t) { use(withUnsafeBytes(of: t) { $0.load(as: UnsafeRawPointer?.self) }) } }
