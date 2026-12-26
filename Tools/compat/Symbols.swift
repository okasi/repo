// iOS 17's Symbols library. iOS 16 can't animate a symbol's layers, so effects move or fade the whole symbol.
import SwiftUI
import UIKit

public protocol SymbolEffect: Hashable, Sendable { var configuration: SymbolEffectConfiguration { get } }
@_marker public protocol TransitionSymbolEffect { }
@_marker public protocol ContentTransitionSymbolEffect { }
@_marker public protocol IndefiniteSymbolEffect { }
@_marker public protocol DiscreteSymbolEffect { }
public struct SymbolEffectConfiguration: Hashable, Sendable { enum Kind: Hashable, Sendable { case none, pulse, bounce, scale, appear, disappear, replace, rotate, wiggle, breathe }
  var kind = Kind.none, down = false }

public struct PulseSymbolEffect: SymbolEffect, IndefiniteSymbolEffect, DiscreteSymbolEffect { public init() { }
  public var byLayer: Self { self }; public var wholeSymbol: Self { self }; public var configuration: SymbolEffectConfiguration { .init(kind: .pulse) } }
public struct BounceSymbolEffect: SymbolEffect, IndefiniteSymbolEffect, DiscreteSymbolEffect { var isDown = false; public init() { }
  public var up: Self { self }; public var down: Self { var e = self; e.isDown = true; return e }; public var byLayer: Self { self }; public var wholeSymbol: Self { self }
  public var configuration: SymbolEffectConfiguration { .init(kind: .bounce, down: isDown) } }
public struct VariableColorSymbolEffect: SymbolEffect, IndefiniteSymbolEffect, DiscreteSymbolEffect { public init() { }
  public var reversing: Self { self }; public var nonReversing: Self { self }; public var cumulative: Self { self }; public var iterative: Self { self }
  public var hideInactiveLayers: Self { self }; public var dimInactiveLayers: Self { self }; public var configuration: SymbolEffectConfiguration { .init(kind: .pulse) } }
public struct ScaleSymbolEffect: SymbolEffect, IndefiniteSymbolEffect { var isDown = false; public init() { }
  public var up: Self { self }; public var down: Self { var e = self; e.isDown = true; return e }; public var byLayer: Self { self }; public var wholeSymbol: Self { self }
  public var configuration: SymbolEffectConfiguration { .init(kind: .scale, down: isDown) } }
public struct AppearSymbolEffect: SymbolEffect, IndefiniteSymbolEffect, TransitionSymbolEffect { public init() { }
  public var up: Self { self }; public var down: Self { self }; public var byLayer: Self { self }; public var wholeSymbol: Self { self }; public var configuration: SymbolEffectConfiguration { .init(kind: .appear) } }
public struct DisappearSymbolEffect: SymbolEffect, IndefiniteSymbolEffect, TransitionSymbolEffect { public init() { }
  public var up: Self { self }; public var down: Self { self }; public var byLayer: Self { self }; public var wholeSymbol: Self { self }; public var configuration: SymbolEffectConfiguration { .init(kind: .disappear) } }
public struct ReplaceSymbolEffect: SymbolEffect, ContentTransitionSymbolEffect { public init() { }
  public struct MagicReplace: SymbolEffect, ContentTransitionSymbolEffect { public var configuration: SymbolEffectConfiguration { .init(kind: .replace) } }
  public var downUp: Self { self }; public var upUp: Self { self }; public var offUp: Self { self }; public var byLayer: Self { self }; public var wholeSymbol: Self { self }
  public static var downUp: Self { .init() }; public static var upUp: Self { .init() }; public static var offUp: Self { .init() }
  public func magic(fallback: ReplaceSymbolEffect) -> MagicReplace { .init() }; public var configuration: SymbolEffectConfiguration { .init(kind: .replace) } }
public struct AutomaticSymbolEffect: SymbolEffect, TransitionSymbolEffect, ContentTransitionSymbolEffect { public init() { }; public var configuration: SymbolEffectConfiguration { .init() } }
public struct RotateSymbolEffect: SymbolEffect, IndefiniteSymbolEffect, DiscreteSymbolEffect { public init() { }
  public var clockwise: Self { self }; public var counterClockwise: Self { self }; public var byLayer: Self { self }; public var wholeSymbol: Self { self }; public var configuration: SymbolEffectConfiguration { .init(kind: .rotate) } }
public struct WiggleSymbolEffect: SymbolEffect, IndefiniteSymbolEffect, DiscreteSymbolEffect { public init() { }
  public var left: Self { self }; public var right: Self { self }; public var byLayer: Self { self }; public var wholeSymbol: Self { self }; public var configuration: SymbolEffectConfiguration { .init(kind: .wiggle) } }
public struct BreatheSymbolEffect: SymbolEffect, IndefiniteSymbolEffect, DiscreteSymbolEffect { public init() { }
  public var pulse: Self { self }; public var plain: Self { self }; public var byLayer: Self { self }; public var wholeSymbol: Self { self }; public var configuration: SymbolEffectConfiguration { .init(kind: .breathe) } }

public struct SymbolEffectOptions: Hashable, Sendable { var rate = 1.0, times: Int?
  public static var `default`: Self { .init() }
  public static func speed(_ s: Double) -> Self { .init(rate: s) }; public func speed(_ s: Double) -> Self { var o = self; o.rate = s; return o }
  public static func `repeat`(_ n: Int?) -> Self { .init(times: n) }; public func `repeat`(_ n: Int?) -> Self { var o = self; o.times = n; return o }
  public static var repeating: Self { .init() }; public var repeating: Self { self }
  public static var nonRepeating: Self { .init(times: 1) }; public var nonRepeating: Self { var o = self; o.times = 1; return o } }

// MARK: SwiftUI
extension ContentTransition { public static func symbolEffect<T: SymbolEffect & ContentTransitionSymbolEffect>(_ e: T, options: SymbolEffectOptions = .default) -> ContentTransition { .opacity } }

@frozen public struct _IndefiniteSymbolEffectModifier: ViewModifier {
  var config: SymbolEffectConfiguration, options: SymbolEffectOptions, isActive: Bool
  public func body(content: Content) -> some View { content.modifier(OKSymbolLoop(kind: config.kind, down: config.down, speed: options.rate, on: isActive)) } }
/// The animation's clock stops with it, so a still symbol costs nothing.
struct OKSymbolLoop: ViewModifier { let kind: SymbolEffectConfiguration.Kind, down: Bool, speed: Double, on: Bool
  var loops: Bool { on && ![.none, .scale, .appear, .disappear, .replace].contains(kind) }
  func body(content: Content) -> some View {
    TimelineView(.animation(minimumInterval: 1 / 30, paused: !loops)) { t in
      let s = loops ? t.date.timeIntervalSinceReferenceDate * speed : 0, wave = (1 - cos(s * .pi)) / 2
      content.opacity(kind == .disappear && on || kind == .appear && !on ? 0 : kind == .pulse || kind == .breathe ? 1 - 0.6 * wave : 1)
        .scaleEffect(kind == .scale && on ? (down ? 0.85 : 1.15) : kind == .bounce ? 1 + 0.12 * wave : kind == .breathe ? 1 + 0.08 * wave : 1)
        .rotationEffect(.degrees(kind == .rotate ? s.truncatingRemainder(dividingBy: 2) * 180 : kind == .wiggle ? 10 * sin(s * 4 * .pi) * (s.truncatingRemainder(dividingBy: 2) < 0.75 ? 1 : 0) : 0))
    }.animation(.easeInOut(duration: 0.25), value: on) } }

@frozen public struct _DiscreteSymbolEffectModifier<T: Equatable>: ViewModifier {
  var config: SymbolEffectConfiguration, options: SymbolEffectOptions, value: T
  public func body(content: Content) -> some View { content.modifier(OKSymbolOnce(kind: config.kind, down: config.down, speed: options.rate, value: value)) } }
struct OKSymbolOnce<T: Equatable>: ViewModifier { let kind: SymbolEffectConfiguration.Kind, down: Bool, speed: Double, value: T
  @State var out = false; @State var turns = 0.0
  func body(content: Content) -> some View { content
    .scaleEffect(out && [.bounce, .breathe].contains(kind) ? (down ? 0.8 : 1.2) : 1).opacity(out && kind == .pulse ? 0.4 : 1).rotationEffect(.degrees(kind == .wiggle && out ? 12 : turns * 360))
    .onChange(of: value) { _ in let d = 0.18 / Swift.max(speed, 0.1)
      if kind == .rotate { withAnimation(.easeInOut(duration: 3 * d)) { turns += 1 }; return }
      withAnimation(.easeOut(duration: d)) { out = true }
      DispatchQueue.main.asyncAfter(deadline: .now() + d) { withAnimation(.spring(response: 2 * d, dampingFraction: 0.5)) { out = false } } } } }

@frozen @MainActor public struct SymbolEffectTransition: Transition, OKHasNative {
  var config: SymbolEffectConfiguration, options: SymbolEffectOptions
  var okNative: AnyTransition { .opacity.combined(with: .scale(scale: 0.6)) }
  public func body(content: Content, phase: TransitionPhase) -> some View { content.opacity(phase.isIdentity ? 1 : 0).scaleEffect(phase.isIdentity ? 1 : 0.6) } }

// MARK: UIKit
public struct UISymbolEffectCompletionContext { public var isFinished: Bool; public weak var sender: AnyObject? }
extension UIImageView {
  public func addSymbolEffect<E: SymbolEffect & IndefiniteSymbolEffect & DiscreteSymbolEffect>(_ effect: E, options: SymbolEffectOptions = .default, animated: Bool = true, completion: ((UISymbolEffectCompletionContext) -> ())? = nil) {
    let c = effect.configuration, a = CAKeyframeAnimation(keyPath: c.kind == .rotate ? "transform.rotation.z" : c.kind == .pulse ? "opacity" : "transform.scale")
    a.values = c.kind == .rotate ? [0, Double.pi, 2 * Double.pi] : c.kind == .pulse ? [1, 0.4, 1] : [1, c.down ? 0.8 : 1.2, 1]
    a.duration = (c.kind == .bounce ? 0.4 : 1.5) / Swift.max(options.rate, 0.1); a.repeatCount = c.kind == .bounce ? Float(options.times ?? 1) : options.times.map { Float($0) } ?? .infinity
    CATransaction.begin(); if let completion { CATransaction.setCompletionBlock { [weak self] in completion(.init(isFinished: true, sender: self)) } }
    if animated { self.layer.add(a, forKey: "OKSymbol") }; CATransaction.commit() } }
extension UIImageView { public func setSymbolImage<T: ContentTransitionSymbolEffect & SymbolEffect>(_ i: UIImage, contentTransition: T, options: SymbolEffectOptions = .default, completion: ((UISymbolEffectCompletionContext) -> Void)? = nil) {
  UIView.transition(with: self, duration: 0.2, options: .transitionCrossDissolve, animations: { self.image = i }) { completion?(UISymbolEffectCompletionContext(isFinished: $0, sender: self)) } } }
