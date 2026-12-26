// TipKit and the predicates its rules are written with (iOS 17). Tips are never shown on iOS 16, which has nowhere
// to put them; an app's own code can still ask about, donate to and dismiss them.
import SwiftUI

// MARK: predicates
public struct PredicateBindings { var all: [PredicateExpressions.VariableID: Any] = [:]
  public subscript<T>(_ v: PredicateExpressions.Variable<T>) -> T? { get { all[v.key] as? T } set { all[v.key] = newValue } } }
public protocol PredicateExpression<Output> { associatedtype Output; func evaluate(_ bindings: PredicateBindings) throws -> Output }
public protocol StandardPredicateExpression<Output>: PredicateExpression, Codable, Sendable { }
struct OKPredicateError: Error { }
@frozen public enum PredicateExpressions {
  public struct VariableID: Hashable, Codable, Sendable { let id: UUID }
  public struct Variable<Output>: StandardPredicateExpression { public let key: VariableID; public init() { key = VariableID(id: UUID()) }
    public func evaluate(_ b: PredicateBindings) throws -> Output { guard let v = b[self] else { throw OKPredicateError() }; return v } }
  public struct Value<Output>: PredicateExpression { public let value: Output; public init(_ v: Output) { value = v }; public func evaluate(_ b: PredicateBindings) -> Output { value } }
  public struct Equal<LHS: PredicateExpression, RHS: PredicateExpression>: PredicateExpression where LHS.Output == RHS.Output, LHS.Output: Equatable { public let lhs: LHS, rhs: RHS
    public init(lhs: LHS, rhs: RHS) { self.lhs = lhs; self.rhs = rhs }; public func evaluate(_ b: PredicateBindings) throws -> Bool { try lhs.evaluate(b) == rhs.evaluate(b) } }
  public static func build_Arg<T>(_ a: T) -> Value<T> { Value(a) }
  public static func build_Arg<T: PredicateExpression>(_ a: T) -> T { a }
  public static func build_Equal<L: PredicateExpression, R: PredicateExpression>(lhs: L, rhs: R) -> Equal<L, R> where L.Output == R.Output, L.Output: Equatable { Equal(lhs: lhs, rhs: rhs) }
}
extension PredicateExpressions.Value: Codable, StandardPredicateExpression, @unchecked Sendable where Output: Codable { }
extension PredicateExpressions.Equal: Codable, StandardPredicateExpression, Sendable where LHS: StandardPredicateExpression, RHS: StandardPredicateExpression { }

// MARK: tips
public protocol TipOption: Sendable { }
public protocol Tip: Identifiable, Sendable {
  var id: String { get }
  var title: Text { get }
  var message: Text? { get }
  var image: Image? { get }
  var actions: [Tips.Action] { get }
  var rules: [Tips.Rule] { get }
  var options: [any TipOption] { get } }
extension Tip { public var id: String { String(describing: Self.self) }; public var message: Text? { nil }; public var image: Image? { nil }; public var actions: [Tips.Action] { [] }; public var rules: [Tips.Rule] { [] }; public var options: [any TipOption] { [] }
  public func invalidate(reason: Tips.InvalidationReason) { } }
public enum Tips {
  public enum InvalidationReason: Hashable, Codable, Sendable { case actionPerformed, displayCountExceeded, displayDurationExceeded, tipClosed }
  public struct Action: Identifiable, @unchecked Sendable { public let id: String, index: Int?, label: @Sendable () -> Text, handler: @MainActor @Sendable () -> Void
    @preconcurrency nonisolated public init(id: String? = nil, title: some StringProtocol, perform handler: @escaping @MainActor @Sendable () -> Void = { }) { let t = String(title); self.id = id ?? t; index = nil; label = { Text(t) }; self.handler = handler } }
  public struct ParameterOption: Sendable { public static var transient: ParameterOption { .init() } }
  public struct Parameter<Value: Codable & Sendable>: Identifiable, Sendable { public let id: String; let box: OKBox<Value>
    public init(_ owner: (some Any).Type, _ name: String, _ v: Value, _ options: ParameterOption...) { id = "\(owner).\(name)"; box = OKBox(v) }
    public var wrappedValue: Value { get { box.get() } nonmutating set { box.set(newValue) } } }
  public struct Rule: Sendable { public init<V: Codable & Sendable>(_ p: Parameter<V>, _ make: (PredicateExpressions.Variable<V>) -> any StandardPredicateExpression<Bool>) { } }
  @resultBuilder public struct RuleBuilder: Sendable { public static func buildExpression(_ r: Rule) -> [Rule] { [r] }; public static func buildPartialBlock(first: [Rule]) -> [Rule] { first }
    public static func buildPartialBlock(accumulated a: [Rule], next: [Rule]) -> [Rule] { a + next } }
  public struct ConfigurationOption: Sendable { }
  public static func configure(_ o: [ConfigurationOption] = []) throws { }
}
final class OKBox<V>: @unchecked Sendable { private var v: V; private let l = NSLock(); init(_ v: V) { self.v = v }; func get() -> V { l.lock(); defer { l.unlock() }; return v }; func set(_ n: V) { l.lock(); v = n; l.unlock() } }
