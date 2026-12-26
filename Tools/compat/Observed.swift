// Bindable and LazyState, on top of our Observation.
import SwiftUI

@dynamicMemberLookup public struct Bindable<Value> {
  public var wrappedValue: Value
  public var projectedValue: Bindable<Value> { self }
}
extension Bindable where Value: AnyObject {
  public subscript<S>(dynamicMember path: ReferenceWritableKeyPath<Value, S>) -> Binding<S> { let o = wrappedValue; return Binding(get: { o[keyPath: path] }, set: { o[keyPath: path] = $0 }) }
}
extension Bindable where Value: AnyObject, Value: Observable { public init(wrappedValue: Value) { self = Bindable(ok: wrappedValue) } }
extension Bindable { init(ok: Value) { wrappedValue = ok } }

/// State doesn't redraw for a value that is no different.
func okSame<T>(_ a: T, _ b: T) -> Bool {
  if let e = a as? any Equatable { func eq<E: Equatable>(_ x: E) -> Bool { (b as? E).map { $0 == x } ?? false }; return eq(e) }
  if T.self is AnyObject.Type { return (a as AnyObject) === (b as AnyObject) }
  return _isPOD(T.self) && withUnsafeBytes(of: a) { x in withUnsafeBytes(of: b) { x.elementsEqual($0) } }
}
/// Zero-sized, so State<OKNothing> is exactly the location pointer LazyState stores.
struct OKNothing { }
final class OKLazyCell<Value> { var value: Value; let o = ObservationRegistrar(); init(_ v: Value) { value = v } }
extension OKLazyCell: Observable { var key: KeyPath<OKLazyCell<Value>, Value> { \OKLazyCell<Value>.value } }
private var okLazyKey = 0
@frozen public struct LazyState<Value>: DynamicProperty {
  public enum Storage: @unchecked Sendable { case thunk(() -> Value); case value(Value) }
  var _storage: Storage
  var _location: AnyObject?
  @_silgen_name("$s7SwiftUI9LazyStateV12wrappedValueACyxGxyXA_tcfC")
  public init(initialValue thunk: @escaping () -> Value) { _storage = .thunk(thunk); _location = nil }
  var fresh: Value { switch _storage { case .thunk(let f): return f(); case .value(let v): return v } }
  // SwiftUI's location object lives as long as the view, so the value hangs off it.
  var cell: OKLazyCell<Value> {
    guard let l = _location else { return OKLazyCell(fresh) }
    if let c = objc_getAssociatedObject(l, &okLazyKey) { return unsafeDowncast(c as AnyObject, to: OKLazyCell<Value>.self) }
    let c = OKLazyCell(fresh); objc_setAssociatedObject(l, &okLazyKey, c, .OBJC_ASSOCIATION_RETAIN); return c }
  public var wrappedValue: Value {
    get { let c = cell; c.o.access(c, keyPath: c.key); return c.value }
    nonmutating set { let c = cell; if okSame(c.value, newValue) { c.value = newValue; return }; c.o.willSet(c, keyPath: c.key); c.value = newValue; c.o.didSet(c, keyPath: c.key) } }
  public var projectedValue: Binding<Value> { let s = self; _ = wrappedValue; return Binding(get: { s.wrappedValue }, set: { s.wrappedValue = $0 }) }
  public static func _makeProperty<V>(in buffer: inout _DynamicPropertyBuffer, container: _GraphValue<V>, fieldOffset: Int, inputs: inout _GraphInputs) {
    let n = MemoryLayout<Storage>.size, off = (n + 7) & ~7
    State<OKNothing>._makeProperty(in: &buffer, container: container, fieldOffset: fieldOffset + off, inputs: &inputs) }
}
