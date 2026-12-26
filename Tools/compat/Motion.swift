// iOS 17 transitions, springs, curves, keyframes and phase animators.
import SwiftUI

// MARK: placeholder
/// Stands for "the view this was applied to" in APIs that hand it to a closure.
public struct PlaceholderContentView<Value>: View {
  let view: AnyView
  public var body: some View { view }
}

// MARK: transitions
@frozen public enum TransitionPhase { case willAppear, identity, didDisappear
  public var isIdentity: Bool { self == .identity }
  public var value: Double { self == .willAppear ? -1 : self == .identity ? 0 : 1 }
}
public struct TransitionProperties: Sendable { public var hasMotion: Bool; public init(hasMotion: Bool = true) { self.hasMotion = hasMotion } }
public struct _Transition_ContentTransition { }
@preconcurrency @MainActor public protocol Transition {
  associatedtype Body: View
  typealias Content = PlaceholderContentView<Self>
  @ViewBuilder func body(content: Content, phase: TransitionPhase) -> Body
  static var properties: TransitionProperties { get }
  nonisolated func _makeContentTransition(transition: inout _Transition_ContentTransition)
}
extension Transition {
  public static var properties: TransitionProperties { TransitionProperties() }
  nonisolated public func _makeContentTransition(transition: inout _Transition_ContentTransition) { }
  public func combined<T: Transition>(with other: T) -> some Transition { OKNative(t: AnyTransition(self).combined(with: AnyTransition(other))) }
  public func animation(_ animation: Animation?) -> some Transition { OKNative(t: AnyTransition(self).animation(animation)) }
}
/// Transitions iOS 16 already draws itself.
@MainActor protocol OKHasNative { var okNative: AnyTransition { get } }
struct OKNative: Transition, OKHasNative { let t: AnyTransition; var okNative: AnyTransition { t }; func body(content: Content, phase: TransitionPhase) -> some View { content } }
struct OKPhased<T: Transition>: ViewModifier { let t: T; let phase: TransitionPhase
  func body(content: Content) -> some View { t.body(content: PlaceholderContentView(view: AnyView(content)), phase: phase).modifier(OKLeaving(done: phase == .didDisappear ? 1 : 0)) } }
/// iOS 16 can keep a view whose transition switches animation off while it leaves: hide it once it has left.
struct OKLeaving: ViewModifier, Animatable { var done: Double; var animatableData: Double { get { done } set { done = newValue } }
  func body(content: Content) -> some View { content.opacity(done >= 1 ? 0 : 1) } }
extension AnyTransition {
  public init<T: Transition>(_ t: T) {
    self = MainActor.assumeIsolatedOK { if let n = t as? OKHasNative { return n.okNative }
      let id = OKPhased(t: t, phase: .identity)
      return .asymmetric(insertion: .modifier(active: OKPhased(t: t, phase: .willAppear), identity: id), removal: .modifier(active: OKPhased(t: t, phase: .didDisappear), identity: id)) } }
}
extension MainActor { static func assumeIsolatedOK<R>(_ f: @MainActor () -> R) -> R { withoutActuallyEscaping(f) { unsafeBitCast($0, to: (() -> R).self)() } } }

public struct MoveTransition: Transition, OKHasNative { public var edge: Edge; public init(edge: Edge) { self.edge = edge }; var okNative: AnyTransition { .move(edge: edge) }
  public func body(content: Content, phase: TransitionPhase) -> some View { content } }
public struct PushTransition: Transition, OKHasNative { public var edge: Edge; public init(edge: Edge) { self.edge = edge }; var okNative: AnyTransition { .push(from: edge) }
  public func body(content: Content, phase: TransitionPhase) -> some View { content } }
public struct OpacityTransition: Transition, OKHasNative { nonisolated public init() {}; var okNative: AnyTransition { .opacity }
  public func body(content: Content, phase: TransitionPhase) -> some View { content.opacity(phase.isIdentity ? 1 : 0) } }
public struct IdentityTransition: Transition, OKHasNative { nonisolated public init() {}; var okNative: AnyTransition { .identity }
  public func body(content: Content, phase: TransitionPhase) -> some View { content } }
public struct ScaleTransition: Transition, OKHasNative { public var scale: Double; public var anchor: UnitPoint
  nonisolated public init(_ scale: Double, anchor: UnitPoint = .center) { self.scale = scale; self.anchor = anchor }
  var okNative: AnyTransition { .scale(scale: scale, anchor: anchor) }
  public func body(content: Content, phase: TransitionPhase) -> some View { content.scaleEffect(phase.isIdentity ? 1 : scale, anchor: anchor) } }
public struct OffsetTransition: Transition, OKHasNative { public var offset: CGSize; nonisolated public init(_ offset: CGSize) { self.offset = offset }
  var okNative: AnyTransition { .offset(offset) }
  public func body(content: Content, phase: TransitionPhase) -> some View { content.offset(phase.isIdentity ? .zero : offset) } }

// MARK: springs and curves
public struct Spring: Hashable, Sendable {
  public private(set) var mass: Double, stiffness: Double, damping: Double
  public init(mass: Double = 1, stiffness: Double, damping: Double, allowOverDamping: Bool = false) {
    self.mass = mass; self.stiffness = stiffness; self.damping = allowOverDamping ? damping : Swift.min(damping, 2 * (stiffness * mass).squareRoot()) }
  public init(response: Double, dampingRatio: Double) { let w = 2 * .pi / Swift.max(response, 0.001); self.init(mass: 1, stiffness: w * w, damping: 2 * dampingRatio * w, allowOverDamping: true) }
  public init(duration: Double = 0.5, bounce: Double = 0) { self.init(response: duration, dampingRatio: bounce >= 0 ? 1 - bounce : 1 / Swift.max(1 + bounce, 0.001)) }
  var w: Double { (stiffness / mass).squareRoot() }
  public var response: Double { 2 * .pi / w }
  public var duration: Double { response }
  public var dampingRatio: Double { damping / (2 * (stiffness * mass).squareRoot()) }
  public var bounce: Double { let z = dampingRatio; return z <= 1 ? 1 - z : 1 / z - 1 }
  // How far along a unit step is, and how far a unit velocity has carried it.
  func step(_ t: Double) -> (Double, Double) {
    let z = dampingRatio, e = exp(-z * w * t)
    if z < 0.9999 { let d = w * (1 - z * z).squareRoot(); return (1 - e * (cos(d * t) + z * w / d * sin(d * t)), e * sin(d * t) / d) }
    if z < 1.0001 { return (1 - e * (1 + w * t), e * t) }
    let d = w * (z * z - 1).squareRoot(); return (1 - e * (cosh(d * t) + z * w / d * sinh(d * t)), e * sinh(d * t) / d) }
  public func value<V: VectorArithmetic>(target: V, initialVelocity: V = .zero, time: Double) -> V {
    let (a, b) = step(time); var x = target, v = initialVelocity; x.scale(by: a); v.scale(by: b); return x + v }
  public func settlingDuration<V: VectorArithmetic>(target: V, initialVelocity: V = .zero, epsilon: Double) -> Double {
    let m = Swift.max(target.magnitudeSquared.squareRoot() + initialVelocity.magnitudeSquared.squareRoot() / w, epsilon)
    return log(Swift.max(m / epsilon, 1.001)) / Swift.max(Swift.min(dampingRatio, 1) * w, 0.001) }
}
public struct UnitCurve: Hashable, Sendable {
  var x1: Double, y1: Double, x2: Double, y2: Double
  public static func == (a: UnitCurve, b: UnitCurve) -> Bool { a.x1 == b.x1 && a.y1 == b.y1 && a.x2 == b.x2 && a.y2 == b.y2 }
  public static func bezier(startControlPoint a: UnitPoint, endControlPoint b: UnitPoint) -> UnitCurve { .init(x1: a.x, y1: a.y, x2: b.x, y2: b.y) }
  public static let linear = UnitCurve(x1: 0, y1: 0, x2: 1, y2: 1)
  public static let easeInOut = UnitCurve(x1: 0.42, y1: 0, x2: 0.58, y2: 1)
  public static let easeIn = UnitCurve(x1: 0.42, y1: 0, x2: 1, y2: 1)
  public static let easeOut = UnitCurve(x1: 0, y1: 0, x2: 0.58, y2: 1)
  public func value(at p: Double) -> Double {
    if p <= 0 { return 0 }; if p >= 1 { return 1 }
    func b(_ a: Double, _ c: Double, _ t: Double) -> Double { let u = 1 - t; return 3 * u * u * t * a + 3 * u * t * t * c + t * t * t }
    var lo = 0.0, hi = 1.0
    for _ in 0..<24 { let m = (lo + hi) / 2; if b(x1, x2, m) < p { lo = m } else { hi = m } }
    return b(y1, y2, (lo + hi) / 2) }
}
extension Animation {
  public static func timingCurve(_ c: UnitCurve, duration: Double) -> Animation { .timingCurve(c.x1, c.y1, c.x2, c.y2, duration: duration) }
  public static func interpolatingSpring(_ s: Spring, initialVelocity: Double = 0) -> Animation { .interpolatingSpring(mass: s.mass, stiffness: s.stiffness, damping: s.damping, initialVelocity: initialVelocity) }
  public static func spring(_ s: Spring, blendDuration: Double = 0) -> Animation { .spring(response: s.response, dampingFraction: s.dampingRatio, blendDuration: blendDuration) }
}
extension Transaction { public mutating func addAnimationCompletion(criteria: AnimationCompletionCriteria = .logicallyComplete, _ completion: @escaping () -> ()) {
  DispatchQueue.main.asyncAfter(deadline: .now() + okDuration(animation)) { completion() } } }

// MARK: keyframes
public struct OKSegment<Value: Animatable> { let to: Value; let duration: Double; let curve: (Double) -> Double }
func okMix<V: Animatable>(_ a: V, _ b: V, _ p: Double) -> V { var d = b.animatableData - a.animatableData; d.scale(by: p); var r = b; r.animatableData = a.animatableData + d; return r }
public protocol KeyframeTrackContent<Value> { associatedtype Value: Animatable; associatedtype Body; var okSegments: [OKSegment<Value>] { get } }
public struct LinearKeyframe<Value: Animatable>: KeyframeTrackContent { public typealias Body = Never; public let okSegments: [OKSegment<Value>]
  public init(_ to: Value, duration: Double, timingCurve: UnitCurve = .linear) { okSegments = [OKSegment(to: to, duration: duration, curve: timingCurve.value)] } }
public struct SpringKeyframe<Value: Animatable>: KeyframeTrackContent { public typealias Body = Never; public let okSegments: [OKSegment<Value>]
  public init(_ to: Value, duration: Double? = nil, spring: Spring = Spring(), startVelocity: Value? = nil) {
    let n = duration ?? spring.settlingDuration(target: 1.0, initialVelocity: 0, epsilon: 0.001)
    okSegments = [OKSegment(to: to, duration: n, curve: { spring.step($0 * n).0 })] } }
struct OKSegments<Value: Animatable>: KeyframeTrackContent { typealias Body = Never; let okSegments: [OKSegment<Value>] }
@resultBuilder public struct KeyframeTrackContentBuilder<Value: Animatable> {
  public static func buildExpression<K: KeyframeTrackContent>(_ k: K) -> K where K.Value == Value { k }
  public static func buildPartialBlock<K: KeyframeTrackContent>(first k: K) -> K where K.Value == Value { k }
  public static func buildPartialBlock(accumulated a: some KeyframeTrackContent<Value>, next b: some KeyframeTrackContent<Value>) -> some KeyframeTrackContent<Value> { OKSegments(okSegments: a.okSegments + b.okSegments) }
}
public protocol Keyframes<Value> { associatedtype Value; associatedtype Body: Keyframes; @KeyframesBuilder<Value> var body: Body { get }; func _resolve(into r: inout _ResolvedKeyframes<Value>, initialValue: Value, initialVelocity: Value?); var okDuration: Double { get }; func okApply(_ v: inout Value, at t: Double) }
@resultBuilder public struct KeyframesBuilder<Value> {
  public static func buildExpression<K: Keyframes>(_ k: K) -> K where K.Value == Value { k }
  public static func buildPartialBlock<K: Keyframes>(first k: K) -> K where K.Value == Value { k }
  public static func buildFinalResult<K: Keyframes>(_ k: K) -> K where K.Value == Value { k }
  public static func buildPartialBlock(accumulated a: some Keyframes<Value>, next b: some Keyframes<Value>) -> some Keyframes<Value> { OKTracks(a: a, b: b) }
}
public struct KeyframeTrack<Root, Leaf, Content: KeyframeTrackContent>: Keyframes where Content.Value == Leaf { public typealias Body = OKNoFrames<Root>; public typealias Value = Root
  let path: WritableKeyPath<Root, Leaf>; let content: Content
  public init(@KeyframeTrackContentBuilder<Root> content: () -> Content) where Root == Leaf { path = \Root.self; self.content = content() }
  public init(_ path: WritableKeyPath<Root, Leaf>, @KeyframeTrackContentBuilder<Leaf> content: () -> Content) { self.path = path; self.content = content() }
  public var okDuration: Double { content.okSegments.reduce(0) { $0 + $1.duration } }
  public func okApply(_ v: inout Root, at time: Double) {
    var t = time, from = v[keyPath: path]
    for s in content.okSegments { if t < s.duration { v[keyPath: path] = okMix(from, s.to, s.curve(t / s.duration)); return }; t -= s.duration; from = s.to }
    v[keyPath: path] = from }
}
struct OKTracks<A: Keyframes, B: Keyframes>: Keyframes where A.Value == B.Value { typealias Body = OKNoFrames<A.Value>; typealias Value = A.Value; let a: A, b: B; var okDuration: Double { Swift.max(a.okDuration, b.okDuration) }; func okApply(_ v: inout A.Value, at t: Double) { a.okApply(&v, at: t); b.okApply(&v, at: t) } }
/// Keyframe values are plain Double on iOS 17; the conformance is exported for that type.
public struct OKAs_Double: Animatable { var v: Double; public var animatableData: Double { get { v } set { v = newValue } } }

struct OKKeyframes<V, K: Keyframes, C: View, T: Equatable>: ViewModifier where K.Value == V {
  let initial: V, repeating: Bool, trigger: T?, make: (PlaceholderContentView<Never>, V) -> C, frames: (V) -> K
  @State var start: Date?
  func value(_ now: Date) -> V { var v = initial; guard let s = start else { return v }
    let k = frames(initial), d = k.okDuration; var t = Swift.max(0, now.timeIntervalSince(s)); if repeating && d > 0 { t = t.truncatingRemainder(dividingBy: d) }
    k.okApply(&v, at: t); return v }
  func body(content: Content) -> some View {
    let p = PlaceholderContentView<Never>(view: AnyView(content))
    TimelineView(.animation(minimumInterval: nil, paused: start == nil)) { c in make(p, value(c.date)) }
      .onAppear { if repeating { start = Date() } }
      .onChange(of: trigger) { _ in let s = Date(); start = s
        DispatchQueue.main.asyncAfter(deadline: .now() + frames(initial).okDuration + 0.05) { if start == s { start = nil } } } }
}
extension View {
  public func keyframeAnimator<V, T: Equatable, C: View, K: Keyframes>(initialValue: V, trigger: T, @ViewBuilder content: @escaping @Sendable (PlaceholderContentView<Self>, V) -> C, @KeyframesBuilder<V> keyframes: @escaping (V) -> K) -> some View where K.Value == V {
    modifier(OKKeyframes(initial: initialValue, repeating: false, trigger: trigger, make: { content(PlaceholderContentView(view: $0.view), $1) }, frames: keyframes)) }
  public func keyframeAnimator<V, C: View, K: Keyframes>(initialValue: V, repeating: Bool = true, @ViewBuilder content: @escaping @Sendable (PlaceholderContentView<Self>, V) -> C, @KeyframesBuilder<V> keyframes: @escaping (V) -> K) -> some View where K.Value == V {
    modifier(OKKeyframes(initial: initialValue, repeating: repeating, trigger: Optional(0), make: { content(PlaceholderContentView(view: $0.view), $1) }, frames: keyframes)) }
}

public struct PhaseAnimator<Phase: Equatable, Content: View>: View {
  let phases: [Phase], trigger: OKAnyEqual?, content: (Phase) -> Content, animation: (Phase) -> Animation?
  @State var i = 0
  public init<S: Sequence>(_ phases: S, @ViewBuilder content: @escaping (Phase) -> Content, animation: @escaping (Phase) -> Animation? = { _ in .default }) where S.Element == Phase {
    self.phases = Array(phases); trigger = nil; self.content = content; self.animation = animation }
  @ViewBuilder public var body: some View { if let trigger { OKPhases(phases: phases, trigger: trigger, content: content, animation: animation) } else { forever } }
  var forever: some View {
    content(phases[Swift.min(i, phases.count - 1)]).task {
      guard phases.count > 1 else { return }
      while !Task.isCancelled {
        let n = (i + 1) % phases.count, a = animation(phases[n])
        withAnimation(a) { i = n }
        try? await Task.sleep(nanoseconds: UInt64(Swift.max(okDuration(a), 0.05) * 1e9)) } } }
}
