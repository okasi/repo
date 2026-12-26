// Animations an app computes itself, and the rest of iOS 17's keyframes, springs and gestures.
import SwiftUI

// MARK: custom animations
public struct AnimationState<Value: VectorArithmetic> { var values: [ObjectIdentifier: Any] = [:]; public init() { } }
public struct AnimationContext<Value: VectorArithmetic> { public var state = AnimationState<Value>(), isLogicallyComplete = false
  public var environment: EnvironmentValues { EnvironmentValues() } }
@preconcurrency public protocol CustomAnimation: Hashable, Sendable {
  func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V?
  func velocity<V: VectorArithmetic>(value: V, time: TimeInterval, context: AnimationContext<V>) -> V?
  func shouldMerge<V: VectorArithmetic>(previous: Animation, value: V, time: TimeInterval, context: inout AnimationContext<V>) -> Bool }
extension CustomAnimation {
  public func velocity<V: VectorArithmetic>(value: V, time: TimeInterval, context: AnimationContext<V>) -> V? { nil }
  public func shouldMerge<V: VectorArithmetic>(previous: Animation, value: V, time: TimeInterval, context: inout AnimationContext<V>) -> Bool { false } }
extension Animation {
  /// iOS 16 only animates along curves and springs, so this takes the curve that is closest to what the app's own does.
  public init<A: CustomAnimation>(_ a: A) {
    var context = AnimationContext<Double>(), at: [Double] = [], t = 0.0
    while t < 5, let v = a.animate(value: 1.0, time: t, context: &context) { at.append(v); t += 1 / 60 }
    let end = Swift.max(t, 1 / 60); guard at.count > 3 else { self = .linear(duration: end); return }
    var best = (Double.infinity, 0.0, 0.0, 1.0, 1.0)
    for i in 0...10 { for j in 0...10 { let x1 = Double(i) / 10, x2 = Double(j) / 10
      var aa = 0.0, ab = 0.0, bb = 0.0, ay = 0.0, by = 0.0, rows: [(Double, Double, Double)] = []
      for k in 1..<20 { let s = Double(k) / 20, u = 1 - s, x = 3 * u * u * s * x1 + 3 * u * s * s * x2 + s * s * s
        let f = x * Double(at.count - 1), n = Swift.min(Int(f), at.count - 2), y = at[n] + (at[n + 1] - at[n]) * (f - Double(n)) - s * s * s
        let p = 3 * u * u * s, q = 3 * u * s * s; rows.append((p, q, y)); aa += p * p; ab += p * q; bb += q * q; ay += p * y; by += q * y }
      let d = aa * bb - ab * ab, y1 = (ay * bb - by * ab) / d, y2 = (by * aa - ay * ab) / d
      let miss = rows.reduce(0) { $0 + pow($1.0 * y1 + $1.1 * y2 - $1.2, 2) }
      if miss < best.0 { best = (miss, x1, y1, x2, y2) } } }
    self = .timingCurve(best.1, best.2, best.3, best.4, duration: end) } }

// MARK: keyframes
public struct _ResolvedKeyframes<Value> { }
/// The body of those that have none.
public struct OKNoFrames<Value>: Keyframes { public var body: OKNoFrames<Value> { self }; public var okDuration: Double { 0 }; public func okApply(_ v: inout Value, at t: Double) { } }
extension Keyframes {
  public var okDuration: Double { body.okDuration }
  public func okApply(_ v: inout Value, at t: Double) { let b = body; withUnsafeMutableBytes(of: &v) { b.okApply(&$0.baseAddress!.assumingMemoryBound(to: Body.Value.self).pointee, at: t) } } }
extension Keyframes where Body == OKNoFrames<Value> { public var body: OKNoFrames<Value> { .init() } }
extension Keyframes { public func _resolve(into r: inout _ResolvedKeyframes<Value>, initialValue: Value, initialVelocity: Value?) { } }
extension Keyframes where Value == Body.Value { public func _resolve(into r: inout _ResolvedKeyframes<Value>, initialValue: Value, initialVelocity: Value?) { } }
public struct KeyframeTimeline<Value> { let initial: Value, length: Double, apply: (inout Value, Double) -> ()
  public init<K: Keyframes<Value>>(initialValue: Value, @KeyframesBuilder<Value> content: () -> K) { let k = content(); initial = initialValue; length = k.okDuration; apply = { k.okApply(&$0, at: $1) } }
  public var duration: TimeInterval { length }
  public func value(time: Double) -> Value { var v = initial; apply(&v, Swift.max(0, time)); return v }
  public func value(progress: Double) -> Value { value(time: progress * length) } }
public struct KeyframeAnimator<Value, KeyframePath: Keyframes, Content: View>: View where KeyframePath.Value == Value {
  let frames: OKKeyframes<Value, KeyframePath, Content, AnyHashable>, change: OKAnyEqual
  public init(initialValue: Value, trigger: some Equatable, @ViewBuilder content: @escaping (Value) -> Content, @KeyframesBuilder<Value> keyframes: @escaping (Value) -> KeyframePath) {
    change = OKAnyEqual(trigger); frames = OKKeyframes(initial: initialValue, repeating: false, trigger: nil, make: { content($1) }, frames: keyframes) }
  public init(initialValue: Value, repeating: Bool = true, @ViewBuilder content: @escaping (Value) -> Content, @KeyframesBuilder<Value> keyframes: @escaping (Value) -> KeyframePath) {
    change = OKAnyEqual(0); frames = OKKeyframes(initial: initialValue, repeating: repeating, trigger: nil, make: { content($1) }, frames: keyframes) }
  @State var count = 0
  public var body: some View { EmptyView().modifier(OKKeyframes(initial: frames.initial, repeating: frames.repeating, trigger: change, make: frames.make, frames: frames.frames)) } }
/// Any Equatable, compared as itself.
struct OKAnyEqual: Equatable { let v: Any, same: (Any) -> Bool
  init<T: Equatable>(_ v: T) { self.v = v; same = { ($0 as? T) == v } }
  static func == (a: OKAnyEqual, b: OKAnyEqual) -> Bool { a.same(b.v) } }
extension KeyframeTrackContentBuilder {
  public struct Conditional<ConditionalValue, First: KeyframeTrackContent, Second: KeyframeTrackContent>: KeyframeTrackContent where First.Value == ConditionalValue, Second.Value == ConditionalValue {
    public typealias Value = ConditionalValue; public typealias Body = Never; public let okSegments: [OKSegment<ConditionalValue>] }
  public static func buildEither<A: KeyframeTrackContent, B: KeyframeTrackContent>(first c: A) -> Conditional<Value, A, B> where A.Value == Value, B.Value == Value { .init(okSegments: c.okSegments) }
  public static func buildEither<A: KeyframeTrackContent, B: KeyframeTrackContent>(second c: B) -> Conditional<Value, A, B> where A.Value == Value, B.Value == Value { .init(okSegments: c.okSegments) } }
extension KeyframesBuilder {
  public static func buildEither<A: KeyframeTrackContent, B: KeyframeTrackContent>(first c: A) -> KeyframeTrackContentBuilder<Value>.Conditional<Value, A, B> where A.Value == Value, B.Value == Value { .init(okSegments: c.okSegments) }
  public static func buildEither<A: KeyframeTrackContent, B: KeyframeTrackContent>(second c: B) -> KeyframeTrackContentBuilder<Value>.Conditional<Value, A, B> where A.Value == Value, B.Value == Value { .init(okSegments: c.okSegments) } }

// MARK: phases that run once per change
struct OKPhases<P: Equatable, V: View>: View { let phases: [P], trigger: OKAnyEqual, content: (P) -> V, animation: (P) -> Animation?
  @State var i = 0; @State var run = 0
  var body: some View { content(phases[Swift.min(i, phases.count - 1)]).onChange(of: trigger) { _ in run += 1 }.task(id: run) {
    guard run > 0, phases.count > 1 else { return }
    for n in Array(1..<phases.count) + [0] { if Task.isCancelled { return }
      let a = animation(phases[n]); withAnimation(a) { i = n }
      try? await Task.sleep(nanoseconds: UInt64(Swift.max(okDuration(a), 0.05) * 1e9)) } } } }
extension PhaseAnimator { public init<S: Sequence>(_ phases: S, trigger: some Equatable, @ViewBuilder content: @escaping (Phase) -> Content, animation: @escaping (Phase) -> Animation? = { _ in .default }) where S.Element == Phase {
  self.phases = Array(phases); self.trigger = OKAnyEqual(trigger); self.content = content; self.animation = animation } }
extension View { public func phaseAnimator<Phase: Equatable, S: Sequence, T: Equatable, C: View>(_ phases: S, trigger: T, @ViewBuilder content: @escaping (PlaceholderContentView<Self>, Phase) -> C, animation: @escaping (Phase) -> Animation? = { _ in .default }) -> some View where S.Element == Phase {
  let v = PlaceholderContentView<Self>(view: AnyView(self)); return OKPhases(phases: Array(phases), trigger: OKAnyEqual(trigger), content: { content(v, $0) }, animation: animation) } }

// MARK: springs and curves
extension Spring {
  public init(settlingDuration: Double, dampingRatio: Double, epsilon: Double = 0.001) {   // the time to settle is inverse to the frequency
    let one = Spring(response: 1, dampingRatio: dampingRatio).settlingDuration(target: 1.0, epsilon: epsilon); self.init(response: settlingDuration / one, dampingRatio: dampingRatio) }
  public var settlingDuration: Double { settlingDuration(target: 1.0, epsilon: 0.001) }
  public func value<V: Animatable>(fromValue a: V, toValue b: V, initialVelocity v: V, time: Double) -> V { var r = b; r.animatableData = a.animatableData + value(target: b.animatableData - a.animatableData, initialVelocity: v.animatableData, time: time); return r }
  public func velocity<V: Animatable>(fromValue a: V, toValue b: V, initialVelocity v: V, time: Double) -> V { var r = b; r.animatableData = velocity(target: b.animatableData - a.animatableData, initialVelocity: v.animatableData, time: time); return r } }
extension UnitCurve {
  public var inverse: UnitCurve { .init(x1: y1, y1: x1, x2: y2, y2: x2) }
  public func velocity(at p: Double) -> Double { let h = 1e-3, a = Swift.max(0, p - h), b = Swift.min(1, p + h); return (value(at: b) - value(at: a)) / (b - a) } }

// MARK: transitions and gestures
public struct AsymmetricTransition<Insertion: Transition, Removal: Transition>: Transition, OKHasNative { nonisolated(unsafe) public var insertion: Insertion; nonisolated(unsafe) public var removal: Removal
  nonisolated public init(insertion: Insertion, removal: Removal) { self.insertion = insertion; self.removal = removal }
  var okNative: AnyTransition { .asymmetric(insertion: AnyTransition(insertion), removal: AnyTransition(removal)) }
  public func body(content: Content, phase: TransitionPhase) -> some View { content } }
public struct RotateGesture: Gesture {
  public struct Value: Equatable, Sendable { public var time: Date, rotation: Angle, velocity: Angle, startAnchor: UnitPoint, startLocation: CGPoint }
  public var minimumAngleDelta: Angle; public init(minimumAngleDelta: Angle = .degrees(1)) { self.minimumAngleDelta = minimumAngleDelta }
  public var body: some Gesture<Value> { RotationGesture(minimumAngleDelta: minimumAngleDelta).map { Value(time: Date(), rotation: $0, velocity: .zero, startAnchor: .center, startLocation: .zero) } } }
extension UIViewControllerRepresentableContext { public func animate(changes: () -> (), completion: (() -> ())? = nil) { okAnimate(transaction.animation, changes, completion) } }
extension ScrollTransitionConfiguration {
  public struct Threshold { public static var centered: Threshold { .init() }; public static var visible: Threshold { .init() } }
  public static func interactive(timingCurve: UnitCurve) -> ScrollTransitionConfiguration { .interactive }
  public func threshold(_ t: Threshold) -> ScrollTransitionConfiguration { self } }
extension UIGestureRecognizerRepresentableCoordinateSpaceConverter { public func convert<C: CoordinateSpaceProtocol>(globalPoint p: CGPoint, to c: C) -> CGPoint { space(c)?.convert(p, from: nil) ?? p } }
