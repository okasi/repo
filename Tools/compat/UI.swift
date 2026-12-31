import SwiftUI
import UIKit
import WidgetKit

// MARK: coordinate spaces
public protocol CoordinateSpaceProtocol { var coordinateSpace: CoordinateSpace { get } }
public struct LocalCoordinateSpace: CoordinateSpaceProtocol { public init() {}; public var coordinateSpace: CoordinateSpace { .local } }
public struct GlobalCoordinateSpace: CoordinateSpaceProtocol { public init() {}; public var coordinateSpace: CoordinateSpace { .global } }
public struct NamedCoordinateSpace: CoordinateSpaceProtocol, Equatable { var name: AnyHashable; public var coordinateSpace: CoordinateSpace { .named(name) } }
extension CoordinateSpaceProtocol where Self == LocalCoordinateSpace { public static var local: LocalCoordinateSpace { .init() } }
extension CoordinateSpaceProtocol where Self == GlobalCoordinateSpace { public static var global: GlobalCoordinateSpace { .init() } }
extension CoordinateSpaceProtocol where Self == NamedCoordinateSpace { public static func named<H: Hashable>(_ name: H) -> NamedCoordinateSpace { .init(name: AnyHashable(name)) } }
extension GeometryProxy { public func frame<C: CoordinateSpaceProtocol>(in s: C) -> CGRect { let c: CoordinateSpace = s.coordinateSpace; return frame(in: c) } }
extension DragGesture { public init<C: CoordinateSpaceProtocol>(minimumDistance: CGFloat, coordinateSpace: C) { let c: CoordinateSpace = coordinateSpace.coordinateSpace; self.init(minimumDistance: minimumDistance, coordinateSpace: c) } }

// MARK: animation completion
public struct AnimationCompletionCriteria: Hashable { var k: Int; public static var logicallyComplete: AnimationCompletionCriteria { .init(k: 0) }; public static var removed: AnimationCompletionCriteria { .init(k: 1) } }
func okDuration(_ a: Animation?) -> Double {
  guard let a = a else { return 0 }
  let s = String(describing: a)
  for key in ["duration: ", "response: "] { if let r = s.range(of: key), let d = Double(s[r.upperBound...].prefix(while: { "0123456789.".contains($0) })), d < 10 { return d } }
  return 0.5 }
public func withAnimation<R>(_ animation: Animation?, completionCriteria: AnimationCompletionCriteria, _ body: () throws -> R, completion: @escaping () -> ()) rethrows -> R {
  let r = try SwiftUI.withAnimation(animation, body)
  DispatchQueue.main.asyncAfter(deadline: .now() + okDuration(animation)) { completion() }
  return r }

// MARK: view modifiers
// iOS 16 runs the action the view had before the change, which sees the old view's values; the newer
// onChange runs the one made along with the new value. So the newest is kept where both can reach it.
final class OKNewest<V> { var action: ((V, V) -> ())? }
struct OKChange<V: Equatable>: ViewModifier { let value: V; let initial: Bool; let action: (V, V) -> ()
  @State private var newest = OKNewest<V>()
  func body(content: Content) -> some View {
    let newest = newest; newest.action = action
    return content.onAppear { if initial { action(value, value) } }.onChange(of: value, perform: { [value] n in newest.action?(value, n) }) } }
extension View {
  public func onChange<V: Equatable>(of value: V, initial: Bool, _ action: @escaping (V, V) -> ()) -> some View { modifier(OKChange(value: value, initial: initial, action: action)) }
  public func onChange<V: Equatable>(of value: V, initial: Bool, _ action: @escaping () -> ()) -> some View { modifier(OKChange(value: value, initial: initial, action: { _, _ in action() })) }
  public func scrollIndicatorsFlash<V: Equatable>(trigger: V) -> some View { self }
  public func scrollIndicatorsFlash(onAppear: Bool) -> some View { self }
}
extension Text { public func foregroundStyle<S: ShapeStyle>(_ s: S) -> Text {
  if let c = s as? Color { return foregroundColor(c) }
  if s is HierarchicalShapeStyle { return String(describing: s).contains("0") ? self : foregroundColor(.secondary) }
  return self } }
extension AccessibilityTraits { public static var isToggle: AccessibilityTraits { .isButton } }
extension ToolbarItemPlacement { public static var topBarTrailing: ToolbarItemPlacement { .navigationBarTrailing } }

@frozen public struct StrokeShapeView<Content: Shape, Style: ShapeStyle, Background: View>: View {
  var view: ModifiedContent<_ShapeView<_StrokedShape<Content>, Style>, _BackgroundModifier<Background>>
  public var body: some View { view }
}

// MARK: widgets
public struct ContainerBackgroundPlacement { var k = 0; public static var widget: ContainerBackgroundPlacement { .init() } }
/// A widget has one background, behind everything in it. Parts inside that name one too get none, or it would cover what's beside them.
struct OKInWidget: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { var okInWidget: Bool { get { self[OKInWidget.self] } set { self[OKInWidget.self] = newValue } } }
struct OKWidgetBackground<B: View>: ViewModifier { let alignment: Alignment; let background: B
  @Environment(\.widgetFamily) var family
  @Environment(\.okInWidget) var inner
  // The Lock Screen shows widgets without their background.
  var shown: Bool { if inner { return false }; switch family { case .systemSmall, .systemMedium, .systemLarge, .systemExtraLarge: return true; default: return false } }
  var fill: CGFloat? { shown && OKWidgetKind.drawn != nil ? .infinity : nil }
  var margin: CGFloat { !inner && OKWidgetKind.drawn.map { !OKWidgetKind.flush.contains($0) } == true ? OKWidgetKind.margin(family) : 0 }
  func body(content: Content) -> some View { content.environment(\.okInWidget, true).padding(margin).frame(maxWidth: fill, maxHeight: fill).background(alignment: alignment) { if fill != nil {
      // It covers the whole widget, also behind content that is smaller (and in the middle).
      GeometryReader { g in let f = g.frame(in: .global); background.frame(width: max(f.width, f.minX + f.maxX), height: max(f.height, f.minY + f.maxY), alignment: alignment).offset(x: -max(f.minX, 0), y: -max(f.minY, 0)) }
    } else if shown { background } } } }
extension View { public func containerBackground<V: View>(for container: ContainerBackgroundPlacement, alignment: Alignment, @ViewBuilder content: () -> V) -> some View {
  modifier(OKWidgetBackground(alignment: alignment, background: content())) } }
