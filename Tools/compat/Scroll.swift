// iOS 17/18 scroll view APIs. SwiftUI's ScrollView is a UIScrollView on iOS 16,
// so these find it from a probe view and watch or move it directly.
import SwiftUI
import UIKit

public struct ScrollGeometry: Equatable, Sendable {
  public var contentOffset: CGPoint, contentSize: CGSize, contentInsets: EdgeInsets, containerSize: CGSize
  public var visibleRect: CGRect { CGRect(origin: contentOffset, size: containerSize) }
}
@frozen public enum ScrollPhase { case idle, tracking, interacting, decelerating, animating; public var isScrolling: Bool { self != .idle } }
public struct ScrollPhaseChangeContext { public var geometry: ScrollGeometry; public var velocity: CGVector? }

public struct ScrollPosition: Equatable, Sendable {
  enum Target: Equatable, @unchecked Sendable { case none, edge(Edge), x(CGFloat), y(CGFloat), point(CGPoint), id(AnyHashable, UnitPoint?) }
  var target = Target.none, serial = 0
  public internal(set) var isPositionedByUser = false
  public init<I: Hashable & Sendable>(idType: I.Type) { }
  public init<I: Hashable & Sendable>(idType: I.Type, edge: Edge) { target = .edge(edge) }
  public init<I: Hashable & Sendable>(idType: I.Type, y: CGFloat) { target = .y(y) }
  mutating func go(_ t: Target) { target = t; serial += 1; isPositionedByUser = false }
  public mutating func scrollTo(edge: Edge) { go(.edge(edge)) }
  public mutating func scrollTo(x: CGFloat) { go(.x(x)) }
  public mutating func scrollTo(y: CGFloat) { go(.y(y)) }
  public mutating func scrollTo(point: CGPoint) { go(.point(point)) }
  public mutating func scrollTo<I: Hashable & Sendable>(id: I, anchor: UnitPoint? = nil) { go(.id(AnyHashable(id), anchor)) }
  public var viewID: (any Hashable & Sendable)? { if !isPositionedByUser, case .id(let i, _) = target { return unsafeBitCast(i.base as? any Hashable, to: (any Hashable & Sendable)?.self) }; return nil }
  public func viewID<I: Hashable & Sendable>(type: I.Type) -> I? { if !isPositionedByUser, case .id(let i, _) = target { return i.base as? I }; return nil }
}

public struct ScrollTarget: Hashable { public var rect: CGRect; public var anchor: UnitPoint?
  public static func == (a: ScrollTarget, b: ScrollTarget) -> Bool { a.rect == b.rect && a.anchor == b.anchor }
  public func hash(into h: inout Hasher) { h.combine(rect.minX); h.combine(rect.minY) } }
public struct ScrollTargetBehaviorContext { public internal(set) var originalTarget: ScrollTarget, velocity: CGVector, contentSize: CGSize, containerSize: CGSize, axes: Axis.Set }
public struct _ScrollTargetBehaviorEnvironmentContext { }
public protocol ScrollTargetBehavior {
  func updateTarget(_ target: inout ScrollTarget, context: ScrollTargetBehaviorContext)
  static func _makeInputs(_ behavior: _GraphValue<Self>, inputs: inout _ViewInputs)
  func _updateEnvironment(_ env: inout EnvironmentValues, context: _ScrollTargetBehaviorEnvironmentContext)
}
extension ScrollTargetBehavior {
  public static func _makeInputs(_ behavior: _GraphValue<Self>, inputs: inout _ViewInputs) { }
  public func _updateEnvironment(_ env: inout EnvironmentValues, context: _ScrollTargetBehaviorEnvironmentContext) { }
}
public struct PagingScrollTargetBehavior: ScrollTargetBehavior { public init() { }
  public func updateTarget(_ t: inout ScrollTarget, context c: ScrollTargetBehaviorContext) {
    func page(_ v: CGFloat, _ from: CGFloat, _ n: CGFloat) -> CGFloat { n > 0 ? (Swift.min(Swift.max(v, from - n), from + n) / n).rounded() * n : v }
    if c.axes.contains(.horizontal) { t.rect.origin.x = page(t.rect.minX, c.originalTarget.rect.minX, c.containerSize.width) }
    if c.axes.contains(.vertical) { t.rect.origin.y = page(t.rect.minY, c.originalTarget.rect.minY, c.containerSize.height) } } }
public struct ViewAlignedScrollTargetBehavior: ScrollTargetBehavior {
  public struct LimitBehavior { public static var automatic: LimitBehavior { .init() } }
  public init(limitBehavior: LimitBehavior = .automatic) { }
  public func updateTarget(_ target: inout ScrollTarget, context: ScrollTargetBehaviorContext) { }
}

public struct ContentMarginPlacement { var k: Int
  public static var automatic: ContentMarginPlacement { .init(k: 0) }; public static var scrollContent: ContentMarginPlacement { .init(k: 1) }; public static var scrollIndicators: ContentMarginPlacement { .init(k: 2) } }

@frozen public enum ScrollTransitionPhase { case topLeading, identity, bottomTrailing; public var isIdentity: Bool { self == .identity } }
public struct ScrollTransitionConfiguration { public static var interactive: ScrollTransitionConfiguration { .init() } }

// MARK: finding and watching the UIScrollView
extension UIScrollView {
  var okGeometry: ScrollGeometry { let i = adjustedContentInset
    return ScrollGeometry(contentOffset: contentOffset, contentSize: contentSize, contentInsets: EdgeInsets(top: i.top, leading: i.left, bottom: i.bottom, trailing: i.right), containerSize: bounds.size) }
  var okPhase: ScrollPhase { isDragging ? .interacting : isTracking ? .tracking : isDecelerating ? .decelerating : .idle }
  var okTop: CGFloat { -adjustedContentInset.top }
  var okBottom: CGFloat { Swift.max(okTop, contentSize.height + adjustedContentInset.bottom - bounds.height) }
}
final class OKScrollWatch: NSObject {
  struct Handler { weak var owner: AnyObject?; var geometry: ((ScrollGeometry) -> ())?; var phase: ((ScrollPhase, ScrollPhase, ScrollPhaseChangeContext) -> ())? }
  static var key = 0
  unowned let sv: UIScrollView; var handlers: [ObjectIdentifier: Handler] = [:]; var seen: [NSKeyValueObservation] = []
  var phase = ScrollPhase.idle, last: ScrollGeometry, link: CADisplayLink?, anchor: UnitPoint?, atAnchor = true, placed = false, start = CGPoint.zero, behavior: (any ScrollTargetBehavior)?
  static func of(_ s: UIScrollView) -> OKScrollWatch {
    if let w = objc_getAssociatedObject(s, &key) as? OKScrollWatch { return w }
    let w = OKScrollWatch(s); objc_setAssociatedObject(s, &key, w, .OBJC_ASSOCIATION_RETAIN); return w }
  init(_ s: UIScrollView) { sv = s; last = s.okGeometry; super.init()
    seen = [s.observe(\.contentOffset) { [weak self] _, _ in self?.moved() }, s.observe(\.contentSize) { [weak self] _, _ in self?.resized() }, s.observe(\.bounds) { [weak self] _, _ in self?.moved() }]
    s.panGestureRecognizer.addTarget(self, action: #selector(pan(_:))) }
  deinit { link?.invalidate() }
  func resized() {
    align()
    if let a = anchor, atAnchor, !sv.isDragging, sv.contentSize.height > 0 { toAnchor(a) }
    moved() }
  // Content shorter than the scroll view goes where its anchor says, not always to the top. UIKit has no such
  // thing, so the space above it is an inset; SwiftUI sets the insets anew at times, which takes ours away.
  var place: UnitPoint?, placeSet = false, space: CGFloat = 0, insetSet: CGFloat = 0
  func align() {
    if place == nil && space == 0 { return }
    if sv.contentInset.top != insetSet { space = 0 }
    let i = sv.adjustedContentInset, free = sv.bounds.height - (i.top - space) - i.bottom - sv.contentSize.height
    let n = sv.contentSize.height > 0 ? Swift.max(0, free) * (place?.y ?? 0) : 0
    if abs(n - space) < 0.5 { return }
    let atTop = abs(sv.contentOffset.y - sv.okTop) < 1; insetSet = sv.contentInset.top + n - space; space = n
    sv.contentInset.top = insetSet; if atTop || n > 0 && !sv.isDragging { sv.contentOffset.y = sv.okTop } }
  func toAnchor(_ a: UnitPoint) { let y = sv.okTop + (sv.okBottom - sv.okTop) * a.y; if abs(y - sv.contentOffset.y) > 0.5 { sv.contentOffset.y = y } }
  func moved() {
    if !sv.isTracking && !sv.isDecelerating { align() }
    let g = sv.okGeometry; if g == last { return }
    if let a = anchor {
      if g.containerSize != last.containerSize && atAnchor && !sv.isDragging { last = g; toAnchor(a) } else if sv.okPhase != .idle { atAnchor = abs(sv.contentOffset.y - (sv.okTop + (sv.okBottom - sv.okTop) * a.y)) < 4 } }
    last = sv.okGeometry; publish(); tick() }
  func publish() { let g = last; let hs = handlers.values.filter { $0.owner != nil && $0.geometry != nil }; if hs.isEmpty { return }
    DispatchQueue.main.async { for h in hs { h.geometry?(g) } } }
  @objc func tick() {
    let p = sv.okPhase; if p == .idle { link?.invalidate(); link = nil }
    if p != .idle && link == nil { watch() }
    if p == phase { return }
    let old = phase, c = ScrollPhaseChangeContext(geometry: sv.okGeometry, velocity: nil); phase = p
    let hs = handlers.values.filter { $0.owner != nil && $0.phase != nil }
    DispatchQueue.main.async { for h in hs { h.phase?(old, p, c) } } }
  // A touch can move the content without a pan, and nothing tells when it ends.
  func watch() { link = CADisplayLink(target: OKWeakTick(self), selector: #selector(OKWeakTick.tick)); link?.add(to: .main, forMode: .common) }
  @objc func pan(_ g: UIPanGestureRecognizer) {
    if g.state == .began { start = sv.contentOffset }
    if link == nil { watch() }
    if g.state == .ended, let b = behavior, !(b is ViewAlignedScrollTargetBehavior) {
      let v = g.velocity(in: sv), o = sv.contentOffset, k = sv.decelerationRate.rawValue / (1 - sv.decelerationRate.rawValue) / 1000
      let wide = sv.contentSize.width > sv.bounds.width + 1, tall = sv.contentSize.height > sv.bounds.height + 1
      var t = ScrollTarget(rect: CGRect(x: wide ? o.x - v.x * k : o.x, y: tall ? o.y - v.y * k : o.y, width: sv.bounds.width, height: sv.bounds.height), anchor: nil)
      let from = t, c = ScrollTargetBehaviorContext(originalTarget: ScrollTarget(rect: CGRect(origin: start, size: sv.bounds.size), anchor: nil), velocity: CGVector(dx: -v.x, dy: -v.y), contentSize: sv.contentSize, containerSize: sv.bounds.size, axes: wide && tall ? [.horizontal, .vertical] : wide ? .horizontal : .vertical)
      b.updateTarget(&t, context: c)
      if t != from { let i = sv.adjustedContentInset
        let p = CGPoint(x: Swift.min(Swift.max(t.rect.minX, -i.left), Swift.max(-i.left, sv.contentSize.width + i.right - sv.bounds.width)), y: Swift.min(Swift.max(t.rect.minY, sv.okTop), sv.okBottom))
        DispatchQueue.main.async { [sv] in sv.setContentOffset(p, animated: true) } } }
    tick() }
  func go(_ t: ScrollPosition.Target, _ animated: Bool) {
    var p = sv.contentOffset; let i = sv.adjustedContentInset
    switch t { case .none, .id: return
    case .point(let q): p = CGPoint(x: q.x, y: Swift.min(Swift.max(q.y, sv.okTop), sv.okBottom))
    case .x(let x): p.x = x
    case .y(let y): p.y = Swift.min(Swift.max(y, sv.okTop), sv.okBottom)
    case .edge(.top): p.y = sv.okTop
    case .edge(.bottom): p.y = sv.okBottom
    case .edge(.leading): p.x = -i.left
    case .edge(.trailing): p.x = Swift.max(-i.left, sv.contentSize.width + i.right - sv.bounds.width) }
    if p != sv.contentOffset { sv.setContentOffset(p, animated: animated) } }
}
final class OKWeakTick: NSObject { weak var w: OKScrollWatch?; init(_ w: OKScrollWatch) { self.w = w }; @objc func tick() { w?.tick() } }

final class OKProbeView: UIView { var found: ((UIView, UIScrollView?) -> ())?, inside = false; weak var scroll: UIScrollView?
  override func didMoveToWindow() { super.didMoveToWindow(); if window != nil { look(3) } }
  override func hitTest(_ p: CGPoint, with e: UIEvent?) -> UIView? { nil }
  func look(_ tries: Int) {
    if window == nil { return }
    if scroll?.window == nil { scroll = inside ? enclosing() : nearby() }
    if scroll == nil && tries > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.look(tries - 1) }; if !inside { return } }
    found?(self, scroll) }
  func enclosing() -> UIScrollView? { var v = superview; while let u = v { if let s = u as? UIScrollView { return s }; v = u.superview }; return nil }
  // The probe sits behind the scroll view with the same frame.
  func nearby() -> UIScrollView? {
    let me = convert(bounds, to: nil).insetBy(dx: -2, dy: -2); var v = superview, depth = 0
    while let u = v, depth < 12 { var best: UIScrollView?
      var stack = [u]; var n = 0
      while let x = stack.popLast(), n < 400 { n += 1
        if let s = x as? UIScrollView, !(s is UITextView), me.contains(s.convert(s.bounds, to: nil)) || me.intersects(s.convert(s.bounds, to: nil)) && s.bounds.width >= me.width * 0.9 && s.bounds.height >= me.height * 0.6 {
          if best == nil || s.bounds.width * s.bounds.height > best!.bounds.width * best!.bounds.height { best = s } } else { stack += x.subviews } }
      if let b = best { return b }
      v = u.superview; depth += 1 }
    return nil }
}
struct OKScrollProbe: UIViewRepresentable { var inside = false; let found: (UIView, UIScrollView?, Transaction) -> ()
  func makeUIView(context: Context) -> OKProbeView { let v = OKProbeView(); v.isUserInteractionEnabled = false; v.inside = inside; return v }
  func updateUIView(_ v: OKProbeView, context: Context) { let t = context.transaction; v.found = { found($0, $1, t) }; if v.window != nil { DispatchQueue.main.async { v.look(3) } } }
}
extension View { func okScroll(_ f: @escaping (UIView, UIScrollView, Transaction) -> ()) -> some View { background(OKScrollProbe { v, s, t in if let s { f(v, s, t) } }) } }

struct OKScrollGeo<T: Equatable>: ViewModifier { let of: (ScrollGeometry) -> T, action: (T, T) -> ()
  final class Box: ObservableObject { var v: T? }; @StateObject var box = Box()
  func body(content: Content) -> some View { content.okScroll { p, s, _ in
    let f: (ScrollGeometry) -> () = { g in let n = of(g); let o = box.v; if o != n { box.v = n; action(o ?? n, n) } }
    let w = OKScrollWatch.of(s); w.handlers[ObjectIdentifier(p)] = .init(owner: p, geometry: f); f(s.okGeometry) } } }
struct OKScrollPos: ViewModifier { @Binding var pos: ScrollPosition; let anchor: UnitPoint?
  final class Box: ObservableObject { var serial = -1 }; @StateObject var box = Box()
  func body(content: Content) -> some View { let want = pos
    return ScrollViewReader { r in content.okScroll { p, s, t in let w = OKScrollWatch.of(s)
      w.handlers[ObjectIdentifier(p)] = .init(owner: p, phase: { _, n, _ in if n == .interacting, !pos.isPositionedByUser { pos.isPositionedByUser = true } })
      if box.serial != want.serial { let first = box.serial < 0; box.serial = want.serial
        if case .id(let i, let a) = want.target { if !first && t.animation != nil { withAnimation(t.animation) { r.scrollTo(i, anchor: a) } } else { r.scrollTo(i, anchor: a) } } else { w.go(want.target, !first && t.animation != nil) } } } } } }

extension View {
  public func onScrollGeometryChange<T: Equatable>(for type: T.Type, of transform: @escaping (ScrollGeometry) -> T, action: @escaping (T, T) -> ()) -> some View { modifier(OKScrollGeo(of: transform, action: action)) }
  public func onScrollPhaseChange(_ action: @escaping (ScrollPhase, ScrollPhase) -> ()) -> some View { okScroll { p, s, _ in OKScrollWatch.of(s).handlers[ObjectIdentifier(p)] = .init(owner: p, phase: { a, b, _ in action(a, b) }) } }
  public func onScrollPhaseChange(_ action: @escaping (ScrollPhase, ScrollPhase, ScrollPhaseChangeContext) -> ()) -> some View { okScroll { p, s, _ in OKScrollWatch.of(s).handlers[ObjectIdentifier(p)] = .init(owner: p, phase: action) } }
  public func scrollPosition(_ position: Binding<ScrollPosition>, anchor: UnitPoint? = nil) -> some View { modifier(OKScrollPos(pos: position, anchor: anchor)) }
  public func scrollPosition<I: Hashable>(id: Binding<I?>, anchor: UnitPoint? = nil) -> some View {
    ScrollViewReader { r in onChange(of: id.wrappedValue) { n in if let n { withAnimation { r.scrollTo(n, anchor: anchor) } } }.onAppear { if let n = id.wrappedValue { r.scrollTo(n, anchor: anchor) } } } }
  public func defaultScrollAnchor(_ anchor: UnitPoint?) -> some View { okScroll { _, s, _ in let w = OKScrollWatch.of(s); if !w.placeSet { w.place = anchor; w.align() }; if w.anchor != anchor { w.anchor = anchor; if let anchor { w.toAnchor(anchor) } } } }
  public func scrollTargetBehavior<B: ScrollTargetBehavior>(_ behavior: B) -> some View { okScroll { _, s, _ in OKScrollWatch.of(s).behavior = behavior; if behavior is PagingScrollTargetBehavior || behavior is ViewAlignedScrollTargetBehavior { s.decelerationRate = .fast } } }
  public func scrollTargetLayout(isEnabled: Bool = true) -> some View { self }
  public func scrollClipDisabled(_ disabled: Bool = true) -> some View { okScroll { _, s, _ in if s.clipsToBounds == disabled { s.clipsToBounds = !disabled } } }
  public func contentMargins(_ edges: Edge.Set = .all, _ length: CGFloat?, for placement: ContentMarginPlacement = .automatic) -> some View {
    modifier(SafeAreaPaddingModifier(edges: placement.k == 2 ? [] : edges, insets: length.map { EdgeInsets(top: $0, leading: $0, bottom: $0, trailing: $0) })) }
  public func onScrollVisibilityChange(threshold: Double = 0.5, _ action: @escaping (Bool) -> ()) -> some View {
    modifier(OKGeo(of: { p in let f = p.frame(in: .global), v = f.intersection(UIScreen.main.bounds); return !v.isNull && v.width * v.height >= threshold * f.width * f.height && f.width * f.height > 0 }, action: { o, n in if o != n || n { action(n) } })) }
  public func containerRelativeFrame(_ axes: Axis.Set, alignment: Alignment = .center) -> some View { modifier(OKContainerFrame(axes: axes, alignment: alignment)) }
}
struct OKContainerFrame: ViewModifier { let axes: Axis.Set, alignment: Alignment; var length: (CGFloat, Axis) -> CGFloat = { n, _ in n }; @State var size = UIScreen.main.bounds.size
  func body(content: Content) -> some View {
    content.frame(width: axes.contains(.horizontal) ? length(size.width, .horizontal) : nil, height: axes.contains(.vertical) ? length(size.height, .vertical) : nil, alignment: alignment)
      .background(OKScrollProbe(inside: true) { v, s, _ in
        guard let box = s ?? v.window?.rootViewController?.view else { return }
        let i = (box as? UIScrollView)?.adjustedContentInset ?? box.safeAreaInsets
        let n = CGSize(width: box.bounds.width - i.left - i.right, height: box.bounds.height - i.top - i.bottom); if n != size && n.width > 0 { size = n } }) } }
/// Runs an action when something derived from the view's geometry changes.
struct OKGeo<T: Equatable>: ViewModifier { let of: (GeometryProxy) -> T, action: (T, T) -> ()
  func body(content: Content) -> some View { content.background(GeometryReader { p in let v = of(p)
    Color.clear.onAppear { action(v, v) }.onChange(of: v) { [v] n in action(v, n) } }) } }

public struct SafeAreaPaddingModifier: ViewModifier { let edges: Edge.Set, insets: EdgeInsets
  public init(edges: Edge.Set, insets: EdgeInsets?) { self.edges = edges; self.insets = insets ?? EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16) }
  public func body(content: Content) -> some View {
    content.safeAreaInset(edge: .top, spacing: 0) { if edges.contains(.top) { Color.clear.frame(width: 0, height: insets.top) } }
      .safeAreaInset(edge: .bottom, spacing: 0) { if edges.contains(.bottom) { Color.clear.frame(width: 0, height: insets.bottom) } }
      .safeAreaInset(edge: .leading, spacing: 0) { if edges.contains(.leading) { Color.clear.frame(width: insets.leading, height: 0) } }
      .safeAreaInset(edge: .trailing, spacing: 0) { if edges.contains(.trailing) { Color.clear.frame(width: insets.trailing, height: 0) } } }
}
