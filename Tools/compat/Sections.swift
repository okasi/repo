// iOS 18's access to the sections and views inside other views, its tabs of several parts, and the smaller types that came with them.
import SwiftUI
import UniformTypeIdentifiers

// MARK: sections
/// iOS 16 can't say where a section ends, but the app's sections are ours (see Views.swift): inside such a group
/// they mark each of their views with the section and the part it belongs to. Views between them are a section too.
struct OKPart: Hashable { let section: Namespace.ID, part: Int }   // 0 header, 1 content, 2 footer
struct OKPartTrait: _ViewTraitKey { static var defaultValue: OKPart? { nil } }
struct OKInSections: EnvironmentKey { static var defaultValue: Bool { false } }
extension EnvironmentValues { var okInSections: Bool { get { self[OKInSections.self] } set { self[OKInSections.self] = newValue } } }
struct OKSectionBody<H: View, C: View, F: View>: View { let real: SwiftUI.Section<H, C, F>
  @Environment(\.okInSections) var inside; @Namespace var me
  var body: some View {
    let p = unsafeBitCast(real, to: (H, C, F).self)
    if inside {
      p.0.environment(\.okInSections, false)._trait(OKPartTrait.self, OKPart(section: me, part: 0))
      p.1.environment(\.okInSections, false)._trait(OKPartTrait.self, OKPart(section: me, part: 1))
      p.2.environment(\.okInSections, false)._trait(OKPartTrait.self, OKPart(section: me, part: 2)) }
    else if okPlainHeaders { SwiftUI.Section { p.1 } header: { p.0.textCase(nil) } footer: { p.2 } } else { real } } }
/// Lists don't write their headers in capitals any more for apps built with iOS 26's SDK.
@_silgen_name("dyld_get_program_sdk_version") func okSDKVersion() -> UInt32
let okPlainHeaders = okSDKVersion() >= 0x1a0000

public struct SectionConfiguration: Identifiable { public struct ID: Hashable { let n: AnyHashable }
  let n: AnyHashable; var parts: [[Subview]]
  init(n: AnyHashable, all: [Subview]) { self.n = n; parts = [[], all, []] }
  public var id: ID { ID(n: n) }; public var containerValues: ContainerValues { ContainerValues(child: parts.lazy.compactMap { $0.first?.child }.first) }
  public var header: SubviewsCollection { .init(all: parts[0]) }; public var footer: SubviewsCollection { .init(all: parts[2]) }; public var content: SubviewsCollection { .init(all: parts[1]) }
  static func split(_ all: SubviewsCollection) -> [SectionConfiguration] {
    var r: [SectionConfiguration] = []
    for v in all { let p = v.child?[OKPartTrait.self], id = p.map { AnyHashable($0.section) }
      if r.isEmpty || (id ?? AnyHashable("loose \(r.count - 1)")) != r[r.count - 1].n { r.append(SectionConfiguration(n: id ?? AnyHashable("loose \(r.count)"), all: [])) }
      r[r.count - 1].parts[p?.part ?? 1].append(v) }
    return r } }
public struct SectionCollection: RandomAccessCollection { let all: [SectionConfiguration]
  public var startIndex: Int { 0 }; public var endIndex: Int { all.count }; public subscript(i: Int) -> SectionConfiguration { all[i] } }
public struct GroupSectionsOfContent<Sections: View, Content: View>: View { let base: Sections, make: (SectionCollection) -> Content
  public var body: some View { GroupElementsOfContent(base: base.environment(\.okInSections, true)) { make(SectionCollection(all: SectionConfiguration.split($0))) } } }
extension Group { public init<B: View, R: View>(sections: B, @ViewBuilder transform: @escaping (SectionCollection) -> R) where Content == GroupSectionsOfContent<B, R> { self.init { GroupSectionsOfContent(base: sections, make: transform) } } }

/// ForEach has to know its views beforehand here, so this takes a view apart as far as its type tells.
@MainActor func okParts(_ v: Any) -> [AnyView] {
  if let g = v as? OKHasParts { return g.okParts }
  let name = String(describing: type(of: v))
  if name.hasPrefix("TupleView<") { let t = Mirror(reflecting: v).children.first!.value; return Mirror(reflecting: t).children.flatMap { okParts($0.value) } }
  if name.hasPrefix("Optional<") { return Mirror(reflecting: v).children.flatMap { okParts($0.value) } }
  if name.hasPrefix("_ConditionalContent<") || name.hasPrefix("Group<"), let s = Mirror(reflecting: v).children.first?.value { return name.hasPrefix("Group<") ? okParts(s) : Mirror(reflecting: s).children.flatMap { okParts($0.value) } }
  if v is EmptyView { return [] }
  return (v as? any View).map { [AnyView($0)] } ?? [] }
@MainActor protocol OKHasParts { var okParts: [AnyView] { get } }
extension ForEach: OKHasParts where Content: View { var okParts: [AnyView] { data.enumerated().flatMap { n, x in OKShim.okParts(content(x)).enumerated().map { AnyView($1.id("\(n).\($0)")) } } } }
public struct ForEachSubviewCollection<Content: View>: RandomAccessCollection { let base: AnyView, make: (Subview) -> Content, all: [Subview]
  public var startIndex: Int { 0 }; public var endIndex: Int { all.count }; public subscript(i: Int) -> Subview { all[i] } }
public struct ForEachSectionCollection<Content: View>: RandomAccessCollection { let base: AnyView, make: (SectionConfiguration) -> Content, all: [SectionConfiguration]
  public var startIndex: Int { 0 }; public var endIndex: Int { all.count }; public subscript(i: Int) -> SectionConfiguration { all[i] } }
extension ForEach {
  public init<V: View>(subviews v: V, @ViewBuilder content: @escaping (Subview) -> Content) where Data == ForEachSubviewCollection<Content>, ID == Subview.ID, Content: View {
    self.init(ForEachSubviewCollection(base: AnyView(v), make: content, all: Subview.of(v)), content: content) }
  public init<V: View>(sections v: V, @ViewBuilder content: @escaping (SectionConfiguration) -> Content) where Data == ForEachSectionCollection<Content>, ID == SectionConfiguration.ID, Content: View {
    self.init(ForEachSectionCollection(base: AnyView(v), make: content, all: [SectionConfiguration(n: 0, all: Subview.of(v))]), content: content) } }

// What an app's own views contain only shows once SwiftUI makes them. So where SwiftUI asks one of these two
// ForEach for its views (addForEach in newapi.m), it gets a view that takes them apart as they are made.
struct OKMadeSections<Content: View>: View { let data: ForEachSectionCollection<Content>
  var body: some View { Group(sections: data.base) { ForEach($0) { data.make($0) } } } }
struct OKMadeSubviews<Content: View>: View { let data: ForEachSubviewCollection<Content>
  var body: some View { Group(subviews: data.base) { ForEach($0) { data.make($0) } } } }
protocol OKMadeData { associatedtype Made: View; var okMade: Made { get } }
extension ForEachSectionCollection: OKMadeData { var okMade: OKMadeSections<Content> { OKMadeSections(data: self) } }
extension ForEachSubviewCollection: OKMadeData { var okMade: OKMadeSubviews<Content> { OKMadeSubviews(data: self) } }
protocol OKMadeForEach { static func okList(_ view: UnsafeRawPointer, _ inputs: _ViewListInputs) -> _ViewListOutputs }
extension ForEach: OKMadeForEach where Data: OKMadeData, Content: View {
  var okMade: Data.Made { data.okMade }
  static func okList(_ view: UnsafeRawPointer, _ inputs: _ViewListInputs) -> _ViewListOutputs {
    let v = view.load(as: _GraphValue<Self>.self)
    return Data.Made._makeViewList(view: v[\.okMade], inputs: inputs) } }
/// Takes the place of ForEach's own _makeViewList, and is called the way that is.
@_silgen_name("ok_foreach_list") func okForEachList(_ view: UnsafeRawPointer, _ inputs: _ViewListInputs, _ type: Any.Type) -> _ViewListOutputs { (type as! any OKMadeForEach.Type).okList(view, inputs) }
@_cdecl("ok_foreach_table") func okForEachTable(_ data: UnsafeMutablePointer<UnsafeRawPointer>) -> UnsafePointer<UnsafeRawPointer> {
  let raw = { (t: Any.Type) in unsafeBitCast(t, to: UnsafePointer<UnsafeRawPointer>.self) }
  data[0] = raw(ForEach<[Int], Int, EmptyView>.self)[1]; data[1] = raw(ForEachSectionCollection<EmptyView>.self)[1]; data[2] = raw(ForEachSubviewCollection<EmptyView>.self)[1]
  let a: any View = ForEach([Int](), id: \.self) { _ in EmptyView() }
  return withUnsafeBytes(of: a) { $0.load(fromByteOffset: 32, as: UnsafePointer<UnsafeRawPointer>.self) } }
extension Subview { static func of(_ v: any View) -> [Subview] { MainActor.assumeIsolatedOK { okParts(v).enumerated().map { Subview(child: nil, made: $1, n: $0) } } } }

// MARK: tabs
@MainActor @preconcurrency public struct _TupleTabContent<T: Hashable, U>: TabContent { public typealias TabValue = T; public typealias Body = OKNoTab<T>
  public let _identifiedView: TupleView<U>; public init(_ content: U) { _identifiedView = TupleView(content) } }
public struct DefaultTabLabel: View { let title: Text, icon: Image; public var body: some View { Label { title } icon: { icon } } }
extension Tab where Value: Hashable, Content: View, Label: View {
  nonisolated public init<S: StringProtocol>(_ t: S, systemImage: String, value: Value, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel { self.init(value: value, content: content, label: { DefaultTabLabel(title: Text(t), icon: Image(systemName: systemImage)) }) } }
extension Tab where Value: Hashable, Content: View, Label: View { nonisolated public init(value: Value, @ViewBuilder content: () -> Content) where Label == EmptyView { self.init(value: value, content: content, label: { EmptyView() }) } }
// The graph checks the type of what is read from it, so the value itself is changed. Neither style holds anything.
extension _TabViewValue where Style == TabBarOnlyTabViewStyle { var asDefault: _TabViewValue<DefaultTabViewStyle, SelectionValue> { unsafeBitCast(self, to: _TabViewValue<DefaultTabViewStyle, SelectionValue>.self) } }
public struct TabBarOnlyTabViewStyle: TabViewStyle { public init() { }
  public static func _makeView<S>(value: _GraphValue<_TabViewValue<TabBarOnlyTabViewStyle, S>>, inputs: _ViewInputs) -> _ViewOutputs { DefaultTabViewStyle._makeView(value: value[\.asDefault], inputs: inputs) }
  public static func _makeViewList<S>(value: _GraphValue<_TabViewValue<TabBarOnlyTabViewStyle, S>>, inputs: _ViewListInputs) -> _ViewListOutputs { DefaultTabViewStyle._makeViewList(value: value[\.asDefault], inputs: inputs) } }

// MARK: shapes and styles
@frozen public struct _ShapeSubtraction<T: Shape, U: Shape>: Shape { var lhs: T, rhs: U, eoFill: Bool
  public var layoutDirectionBehavior: SwiftUI.LayoutDirectionBehavior { .mirrors }
  public func path(in r: CGRect) -> Path { lhs.path(in: r).subtracting(rhs.path(in: r), eoFill: eoFill) }
  public func sizeThatFits(_ p: ProposedViewSize) -> CGSize { lhs.sizeThatFits(p) }
  public var animatableData: AnimatablePair<T.AnimatableData, U.AnimatableData> { get { .init(lhs.animatableData, rhs.animatableData) } set { lhs.animatableData = newValue.first; rhs.animatableData = newValue.second } } }
// Newer iOS lets views draw a button's shape. iOS 16's type isn't a view, so this one takes its place.
public struct OKAs_ButtonBorderShape: Hashable, Shape { enum Kind { case automatic, capsule, rounded, circle }
  let kind: Kind; var radius: CGFloat?
  public static var automatic: OKAs_ButtonBorderShape { .init(kind: .automatic) }; public static var capsule: OKAs_ButtonBorderShape { .init(kind: .capsule) }
  public static var roundedRectangle: OKAs_ButtonBorderShape { .init(kind: .rounded) }; public static func roundedRectangle(radius: CGFloat) -> OKAs_ButtonBorderShape { .init(kind: .rounded, radius: radius) }
  public static var circle: OKAs_ButtonBorderShape { .init(kind: .circle) }
  // iOS 16's own button styles have the name circle but draw a plain rounded button for it.
  var real: ButtonBorderShape { switch kind { case .automatic: return .automatic; case .capsule, .circle: return .capsule; case .rounded: return radius.map { .roundedRectangle(radius: $0) } ?? .roundedRectangle } }
  public var layoutDirectionBehavior: SwiftUI.LayoutDirectionBehavior { .mirrors }
  public func path(in r: CGRect) -> Path { let m = Swift.min(r.width, r.height) / 2
    if kind == .circle { return Path(ellipseIn: CGRect(x: r.midX - m, y: r.midY - m, width: m * 2, height: m * 2)) }
    return Path(roundedRect: r, cornerRadius: kind == .rounded ? Swift.min(m, radius ?? 8) : m, style: .continuous) } }
/// Sets iOS 16's own value, which isn't public and goes by the same name (newapi.m).
@_silgen_name("ok_set_border") func okSetBorder(_ shape: UnsafeRawPointer, _ values: UnsafeMutableRawPointer)
struct OKBorderShape: EnvironmentKey { static var defaultValue: OKAs_ButtonBorderShape { .automatic } }
extension EnvironmentValues { public var OKAs__buttonBorderShape: OKAs_ButtonBorderShape { get { self[OKBorderShape.self] } set { self[OKBorderShape.self] = newValue; 
  let p = UnsafeMutablePointer<ButtonBorderShape>.allocate(capacity: 1); p.initialize(to: newValue.real)   // the setter takes it over
  withUnsafeMutablePointer(to: &self) { okSetBorder(p, $0) }; p.deallocate() } } }
extension View { public func buttonBorderShape(_ s: OKAs_ButtonBorderShape) -> some View { environment(\.OKAs__buttonBorderShape, s) } }
extension Shape where Self == OKAs_ButtonBorderShape { public static var buttonBorder: OKAs_ButtonBorderShape { .init(kind: .automatic) } }
struct OKSized<S: Shape>: Shape { let shape: S, size: CGSize, anchor: UnitPoint; var layoutDirectionBehavior: SwiftUI.LayoutDirectionBehavior { .mirrors }
  func path(in r: CGRect) -> Path { shape.path(in: CGRect(x: r.minX + (r.width - size.width) * anchor.x, y: r.minY + (r.height - size.height) * anchor.y, width: size.width, height: size.height)) } }
extension Shape {
  public func size(_ s: CGSize, anchor: UnitPoint) -> some Shape { OKSized(shape: self, size: s, anchor: anchor) }
  public func size(width: CGFloat, height: CGFloat, anchor: UnitPoint) -> some Shape { OKSized(shape: self, size: CGSize(width: width, height: height), anchor: anchor) } }
@frozen public struct FillShapeStyle: ShapeStyle { public init() { }; public func _apply(to s: inout _ShapeStyle_Shape) { ForegroundStyle()._apply(to: &s) }; public static func _apply(to t: inout _ShapeStyle_ShapeType) { ForegroundStyle._apply(to: &t) } }
public struct LinkShapeStyle: ShapeStyle { public init() { }; public func _apply(to s: inout _ShapeStyle_Shape) { Color(uiColor: .link)._apply(to: &s) }; public static func _apply(to t: inout _ShapeStyle_ShapeType) { Color._apply(to: &t) } }
public struct PlaceholderTextShapeStyle: ShapeStyle { public init() { }; public func _apply(to s: inout _ShapeStyle_Shape) { Color(uiColor: .placeholderText)._apply(to: &s) }; public static func _apply(to t: inout _ShapeStyle_ShapeType) { Color._apply(to: &t) } }
@frozen public struct HierarchicalShapeStyleModifier<Base: ShapeStyle>: ShapeStyle { var base: Base, level: Int
  public func _apply(to s: inout _ShapeStyle_Shape) { base.opacity([1, 0.6, 0.3, 0.18, 0.12][Swift.min(Swift.max(level, 0), 4)])._apply(to: &s) }
  public static func _apply(to t: inout _ShapeStyle_ShapeType) { Base._apply(to: &t) } }
@frozen public struct _LayoutDirectionBehaviorEffect: ViewModifier { public var behavior: LayoutDirectionBehavior; public init(behavior: LayoutDirectionBehavior) { self.behavior = behavior }
  public func body(content: Content) -> some View { content.flipsForRightToLeftLayoutDirection(behavior == .mirrors) } }
public struct BackgroundProminence: Hashable, Sendable { let k: Int; public static let standard = BackgroundProminence(k: 0); public static let increased = BackgroundProminence(k: 1) }
struct OKProminenceKey: EnvironmentKey { static var defaultValue: BackgroundProminence { .standard } }
extension EnvironmentValues { public var backgroundProminence: BackgroundProminence { get { self[OKProminenceKey.self] } set { self[OKProminenceKey.self] = newValue } } }

// MARK: text
public struct TypesettingLanguage: Equatable, Sendable { let l: Locale.Language?; public static let automatic = TypesettingLanguage(l: nil); public static func explicit(_ l: Locale.Language) -> TypesettingLanguage { .init(l: l) } }
public struct TextEditorStyleConfiguration { }
@preconcurrency @MainActor public protocol TextEditorStyle { associatedtype Body: View; typealias Configuration = TextEditorStyleConfiguration; @ViewBuilder func makeBody(configuration: Configuration) -> Body }
public struct PlainTextEditorStyle: TextEditorStyle { nonisolated public init() { }; public func makeBody(configuration: Configuration) -> some View { EmptyView() } }
extension TextSelection { public init(insertionPoint i: String.Index) { self.init(range: i..<i) }
  public var isInsertion: Bool { if case .selection(let r) = indices { return r.isEmpty }; return false } }

// MARK: modifiers
public struct FittedPresentationSizing: PresentationSizing, Sendable { public func proposedSize(for r: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize { .unspecified } }
extension PresentationSizing where Self == FittedPresentationSizing { public static var fitted: FittedPresentationSizing { .init() } }
extension TimeDataSource { public static func durationOffset(to d: Date) -> TimeDataSource<Duration> { .init(now: { .seconds(Date().timeIntervalSince(d)) }) } }
extension Color.OKAs_Resolved { public func hash(into h: inout Hasher) { h.combine(linearRed); h.combine(linearGreen); h.combine(linearBlue); h.combine(opacity) } }
extension Shader.Argument { public static func data(_ d: Data) -> Shader.Argument { ._float(0) } }
struct OKExport<D: FileDocument>: ViewModifier { @Binding var shown: Bool; let document: D?, types: [UTType], name: String?, done: (Result<URL, any Error>) -> (), cancelled: () -> ()
  func body(content: Content) -> some View { content.fileExporter(isPresented: $shown, document: document, contentType: types.first ?? .data, defaultFilename: name, onCompletion: done) } }
extension View {
  public func textEditorStyle(_ s: some TextEditorStyle) -> some View { scrollContentBackground(s is PlainTextEditorStyle ? .hidden : .automatic) }
  public func typesettingLanguage(_ l: TypesettingLanguage, isEnabled: Bool = true) -> some View { self }
  public func onKeyPress(phases: KeyPress.Phases = [.down, .repeat], action: @escaping (KeyPress) -> KeyPress.Result) -> some View { self }
  public func sensoryFeedback<T: Equatable>(_ f: SensoryFeedback, trigger: T, condition: @escaping (T, T) -> Bool) -> some View { modifier(OKFeedback(trigger: trigger, f: { condition($0, $1) ? f : nil })) }
  public func fileExporter<D: FileDocument>(isPresented: Binding<Bool>, document: D?, contentTypes: [UTType] = [], defaultFilename: String? = nil, onCompletion: @escaping (Result<URL, any Error>) -> (), onCancellation: @escaping () -> () = { }) -> some View {
    modifier(OKExport(shown: isPresented, document: document, types: contentTypes, name: defaultFilename, done: onCompletion, cancelled: onCancellation)) }
  public func popover<C: View>(isPresented: Binding<Bool>, attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds), @ViewBuilder content: @escaping () -> C) -> some View { popover(isPresented: isPresented, attachmentAnchor: attachmentAnchor, arrowEdge: .top, content: content) }
  public func accessibilityHint<S: StringProtocol>(_ t: S, isEnabled: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { isEnabled ? accessibilityHint(t) : accessibilityAddTraits([]) } }
extension ModifiedContent where Modifier == AccessibilityAttachmentModifier {
  public func accessibilityHint<S: StringProtocol>(_ t: S, isEnabled: Bool) -> ModifiedContent<Content, Modifier> { isEnabled ? accessibilityHint(t) : self }
  public func accessibilityLabel<S: StringProtocol>(_ t: S, isEnabled: Bool) -> ModifiedContent<Content, Modifier> { isEnabled ? accessibilityLabel(t) : self }
  public func accessibilityValue<S: StringProtocol>(_ t: S, isEnabled: Bool) -> ModifiedContent<Content, Modifier> { isEnabled ? accessibilityValue(t) : self } }

// MARK: ranges
public struct DiscontiguousSlice<Base: Collection> { let base: Base, ranges: [Range<Base.Index>]
  public struct Index: Comparable { let n: Int; public let base: Base.Index; public static func < (a: Index, b: Index) -> Bool { a.base < b.base }; public static func == (a: Index, b: Index) -> Bool { a.base == b.base } } }
extension DiscontiguousSlice: Collection { public typealias Element = Base.Element
  public var startIndex: Index { ranges.first.map { Index(n: 0, base: $0.lowerBound) } ?? endIndex }; public var endIndex: Index { Index(n: ranges.count, base: base.endIndex) }
  public func index(after i: Index) -> Index { let j = base.index(after: i.base); if j < ranges[i.n].upperBound { return Index(n: i.n, base: j) }; return i.n + 1 < ranges.count ? Index(n: i.n + 1, base: ranges[i.n + 1].lowerBound) : endIndex }
  public subscript(i: Index) -> Base.Element { base[i.base] } }
extension Collection { public func removingSubranges(_ s: RangeSet<Index>) -> DiscontiguousSlice<Self> { DiscontiguousSlice(base: self, ranges: startIndex < endIndex ? RangeSet([startIndex..<endIndex]).subtracting(s).all : []) } }
