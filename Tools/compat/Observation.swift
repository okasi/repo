// The Observation library (iOS 17). SwiftUI on iOS 16 knows nothing about it, so
// reading a property while SwiftUI computes a view records which attribute of
// SwiftUI's graph read it, and changing the property invalidates that attribute.
import Foundation

public protocol Observable { }

typealias OKTrackerID = UInt64

final class OKRegistrarState: @unchecked Sendable {
  let lock = NSRecursiveLock()
  var next: OKTrackerID = 0
  var closures: [OKTrackerID: (keys: Set<AnyKeyPath>, change: @Sendable () -> ())] = [:]
  var views: [AnyKeyPath: Set<OKGraphReader>] = [:]

  func track(_ keys: Set<AnyKeyPath>, _ change: @escaping @Sendable () -> ()) -> OKTrackerID {
    lock.lock(); defer { lock.unlock() }
    next += 1; closures[next] = (keys, change); return next }
  func cancel(_ id: OKTrackerID) { lock.lock(); closures[id] = nil; lock.unlock() }
  func read(_ key: AnyKeyPath) {
    guard let r = OKGraphReader.current else { return }
    lock.lock(); defer { lock.unlock() }
    if views[key, default: []].insert(r).inserted, views[key]!.count % 64 == 0 { views[key] = views[key]!.filter { $0.alive } } }
  func willSet(_ key: AnyKeyPath) {
    lock.lock()
    let hit = closures.filter { $0.value.keys.contains(key) }
    for id in hit.keys { closures[id] = nil }
    lock.unlock()
    for h in hit.values { h.change() } }
  func didSet(_ key: AnyKeyPath) {
    lock.lock(); let readers = views.removeValue(forKey: key); lock.unlock()
    if let readers { OKGraphReader.invalidate(readers) } }
}

final class OKAccessList { var automatic = false   // UIKit's, not the app's own
  var entries: [ObjectIdentifier: (state: OKRegistrarState, keys: Set<AnyKeyPath>)] = [:] }
let okAccessKey: pthread_key_t = { var k = pthread_key_t(); pthread_key_create(&k, nil); return k }()
func okAccessList() -> OKAccessList? { pthread_getspecific(okAccessKey).map { Unmanaged<OKAccessList>.fromOpaque($0).takeUnretainedValue() } }

public struct ObservationRegistrar: @unchecked Sendable {
  let state = OKRegistrarState()
  public init() { }
  public func access<S: Observable, M>(_ subject: S, keyPath: KeyPath<S, M>) {
    guard let l = okAccessList() else { state.read(keyPath); return }
    // A view can be computed inside someone's tracking, and tracking can be inside a view: both depend on it then.
    if OKGraphReader.current != nil { state.read(keyPath); if l.automatic { return } }
    l.entries[ObjectIdentifier(state), default: (state, [])].keys.insert(keyPath) }
  public func willSet<S: Observable, M>(_ subject: S, keyPath: KeyPath<S, M>) { state.willSet(keyPath) }
  public func didSet<S: Observable, M>(_ subject: S, keyPath: KeyPath<S, M>) { state.didSet(keyPath) }
  public func withMutation<S: Observable, M, T>(of subject: S, keyPath: KeyPath<S, M>, _ mutation: () throws -> T) rethrows -> T {
    willSet(subject, keyPath: keyPath); defer { didSet(subject, keyPath: keyPath) }
    return try mutation() }
}
extension ObservationRegistrar: Codable { public init(from d: Decoder) throws { self.init() }; public func encode(to e: Encoder) throws { } }
extension ObservationRegistrar: Hashable { public static func == (a: Self, b: Self) -> Bool { true }; public func hash(into h: inout Hasher) { } }

final class OKOnce: @unchecked Sendable { let lock = NSLock(); var ids: [(OKRegistrarState, OKTrackerID)]? = []
  func take() -> [(OKRegistrarState, OKTrackerID)]? { lock.lock(); defer { lock.unlock() }; let i = ids; ids = nil; return i }
  func cancel() { if let i = take() { for (s, k) in i { s.cancel(k) } } }
  func start(_ list: OKAccessList, _ change: @escaping @Sendable () -> ()) {
    for e in list.entries.values {
      let id = e.state.track(e.keys) { if let ids = self.take() { for (s, i) in ids { s.cancel(i) }; change() } }
      lock.lock(); let live = ids != nil; ids?.append((e.state, id)); lock.unlock()
      if !live { e.state.cancel(id) } } } }
func okCollect<T>(automatic: Bool, _ apply: () -> T) -> (T, OKAccessList) {
  let list = OKAccessList(), outer = pthread_getspecific(okAccessKey); list.automatic = automatic
  pthread_setspecific(okAccessKey, Unmanaged.passUnretained(list).toOpaque())
  defer { pthread_setspecific(okAccessKey, outer) }
  return (withExtendedLifetime(list) { apply() }, list) }

public func withObservationTracking<T>(_ apply: () -> T, onChange: @autoclosure () -> @Sendable () -> ()) -> T {
  let (r, list) = okCollect(automatic: false, apply)
  // What encloses this depends on the same properties.
  if let o = okAccessList() { for (k, e) in list.entries { o.entries[k, default: (e.state, [])].keys.formUnion(e.keys) } }
  if !list.entries.isEmpty { OKOnce().start(list, onChange()) }
  return r }

/// iOS 18's UIKit does a view's layout (and the like) again when a property it read changes.
final class OKAutomatic { let once = OKOnce(); deinit { once.cancel() } }
@_cdecl("ok_observe") func okObserve(_ owner: AnyObject, _ key: UnsafeRawPointer, _ body: @convention(block) () -> Void, _ change: @escaping @convention(block) () -> Void) {
  let ((), list) = okCollect(automatic: true) { body() }
  if let old = objc_getAssociatedObject(owner, key) as? OKAutomatic { old.once.cancel() } else if list.entries.isEmpty { return }
  if list.entries.isEmpty { objc_setAssociatedObject(owner, key, nil, .OBJC_ASSOCIATION_RETAIN); return }
  let a = OKAutomatic(); nonisolated(unsafe) let c = change
  objc_setAssociatedObject(owner, key, a, .OBJC_ASSOCIATION_RETAIN)
  a.once.start(list) { if Thread.isMainThread { c() } else { DispatchQueue.main.async { c() } } } }

// MARK: SwiftUI's attribute graph

@_silgen_name("ok_ag_current") func okAGCurrent() -> UInt64      // a weak reference; 0 outside a view update
@_silgen_name("ok_ag_alive") func okAGAlive(_ weak: UInt64) -> Bool
@_silgen_name("ok_ag_invalidate") func okAGInvalidate(_ weak: UInt64)

struct OKGraphReader: Hashable {
  let weak: UInt64
  static var current: OKGraphReader? { let w = okAGCurrent(); return w == 0 ? nil : .init(weak: w) }
  var alive: Bool { okAGAlive(weak) }
  static func invalidate(_ s: Set<OKGraphReader>) {
    if Thread.isMainThread { for r in s { okAGInvalidate(r.weak) } } else { DispatchQueue.main.async { for r in s { okAGInvalidate(r.weak) } } } }
}
