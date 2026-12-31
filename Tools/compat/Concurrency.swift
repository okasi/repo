// Swift 6 concurrency and standard library entry points, on top of iOS 16's.
import Foundation
import Dispatch
import Builtin

// MARK: isolation: variants. The older versions hop back to the caller themselves.
@_silgen_name("$ss13withTaskGroup2of9returning4bodyq_xm_q_mq_ScGyxGzYaXEtYar0_lF") func okGroup<A, B>(of: A.Type, returning: B.Type, body: (inout TaskGroup<A>) async -> B) async -> B
@_silgen_name("$ss21withThrowingTaskGroup2of9returning4bodyq_xm_q_mq_Scgyxs5Error_pGzYaKXEtYaKr0_lF") func okThrowingGroup<A, B>(of: A.Type, returning: B.Type, body: (inout ThrowingTaskGroup<A, any Error>) async throws -> B) async throws -> B
public func withTaskGroup<A: Sendable, B>(of a: A.Type, returning b: B.Type, isolation: isolated (any Actor)?, body: (inout TaskGroup<A>) async -> B) async -> B { await okGroup(of: a, returning: b, body: body) }
public func withThrowingTaskGroup<A: Sendable, B>(of a: A.Type, returning b: B.Type, isolation: isolated (any Actor)?, body: (inout ThrowingTaskGroup<A, any Error>) async throws -> B) async throws -> B { try await okThrowingGroup(of: a, returning: b, body: body) }
extension TaskGroup { public mutating func next(isolation: isolated (any Actor)?) async -> ChildTaskResult? { await next() } }
extension ThrowingTaskGroup { public mutating func next(isolation: isolated (any Actor)?) async throws -> ChildTaskResult? { try await next() } }
extension TaskGroup.Iterator { public mutating func next(isolation: isolated (any Actor)?) async -> ChildTaskResult? { await next() } }
extension AsyncStream.Iterator { public mutating func next(isolation: isolated (any Actor)?) async -> Element? { await next() } }
extension AsyncThrowingStream.Iterator { public mutating func next(isolation: isolated (any Actor)?) async throws(Failure) -> Element? { do { return try await next() } catch { throw error as! Failure } } }
extension AsyncStream { public static func makeStream(of: Element.Type, bufferingPolicy: Continuation.BufferingPolicy) -> (stream: AsyncStream<Element>, continuation: Continuation) {
  var c: Continuation!; let s = AsyncStream(Element.self, bufferingPolicy: bufferingPolicy) { c = $0 }; return (s, c) } }
extension AsyncThrowingStream where Failure == any Error {
  @_silgen_name("$sScs10makeStream2of8throwing15bufferingPolicyScsyxs5Error_pG6stream_Scs12ContinuationVyxsAE_p_G12continuationtxm_sAE_pmAI09BufferingF0OyxsAE_p__GtsAE_pRs_rlFZ")
  public static func makeStream(of: Element.Type, throwing: (any Error).Type, bufferingPolicy: Continuation.BufferingPolicy) -> (stream: AsyncThrowingStream<Element, any Error>, continuation: AsyncThrowingStream<Element, any Error>.Continuation) {
  var c: Continuation!; let s = AsyncThrowingStream(Element.self, bufferingPolicy: bufferingPolicy) { c = $0 }; return (s, c) } }
extension TaskLocal {
  @_silgen_name("$ss9TaskLocalC9withValue_9operation4file4lineqd__x_qd__yYaKXESSSutYaKlF") func okWith<R>(_ v: Value, operation: () async throws -> R, file: String, line: UInt) async throws -> R
  public func withValue<R>(_ v: Value, operation: () async throws -> R, isolation: isolated (any Actor)?, file: String, line: UInt) async throws -> R { try await okWith(v, operation: operation, file: file, line: line) } }
// iOS 16's protocols have neither next(isolation:) (its protocol call is in runtime.m) nor Failure; see swift_getAssociatedTypeWitness in runtime.m.
extension AsyncIteratorProtocol {
  @_silgen_name("$sScIsE4next9isolation7ElementQzSgScA_pSgYi_tYa7FailureQzYKF") public mutating func okDefault(isolation: isolated (any Actor)?) async throws(Failure) -> Element? { do { return try await next() } catch { throw error as! Failure } } }
extension SerialExecutor { public func checkIsolated() { }; public func isSameExclusiveExecutionContext(other: Self) -> Bool { false } }

// MARK: serial queues as executors
extension DispatchSerialQueue {
  public struct OKAs_Attributes: OptionSet, Sendable { public let rawValue: UInt64; public init(rawValue: UInt64) { self.rawValue = rawValue } }
  @_silgen_name("$sSo24OS_dispatch_queue_serialC8DispatchE5label3qos10attributes20autoreleaseFrequency6targetABSS_AC0E3QoSVAbCE10AttributesVSo0a1_b1_C0CACE011AutoreleaseJ0OANSgtcfC")
  public static func okMake(label: String, qos: DispatchQoS, attributes: OKAs_Attributes, autoreleaseFrequency: DispatchQueue.AutoreleaseFrequency, target: DispatchQueue?) -> DispatchSerialQueue {
    unsafeDowncast(DispatchQueue(label: label, qos: qos, attributes: attributes.rawValue & 2 != 0 ? .initiallyInactive : [], autoreleaseFrequency: autoreleaseFrequency, target: target), to: DispatchSerialQueue.self) }
}
final class OKQueueExecutor: SerialExecutor { unowned(unsafe) let q: DispatchQueue; init(_ q: DispatchQueue) { self.q = q }
  func enqueue(_ job: UnownedJob) { let e = asUnownedSerialExecutor(); q.async { job._runSynchronously(on: e) } }
  func asUnownedSerialExecutor() -> UnownedSerialExecutor { UnownedSerialExecutor(ordinary: self) } }
private var okExecutorKey = 0; private let okExecutorLock = NSLock()
extension DispatchQueue { @_silgen_name("$sSo33OS_dispatch_queue_serial_executorC8DispatchE23asUnownedSerialExecutorSceyF") public func okExecutor() -> UnownedSerialExecutor {
  okExecutorLock.lock(); defer { okExecutorLock.unlock() }
  if let e = objc_getAssociatedObject(self, &okExecutorKey) as? OKQueueExecutor { return e.asUnownedSerialExecutor() }
  let e = OKQueueExecutor(self); objc_setAssociatedObject(self, &okExecutorKey, e, .OBJC_ASSOCIATION_RETAIN); return e.asUnownedSerialExecutor() } }

// MARK: 128-bit integers can't be encoded on iOS 16
func okNo128(_ p: [any CodingKey]) -> any Error { EncodingError.invalidValue("Int128", .init(codingPath: p, debugDescription: "128-bit integers need iOS 18")) }
extension UnkeyedEncodingContainer {
  public mutating func encode(_ v: Int128) throws { throw okNo128(codingPath) }
  public mutating func encode(_ v: UInt128) throws { throw okNo128(codingPath) }
  public mutating func encode<S: Sequence>(contentsOf s: S) throws where S.Element == Int128 { throw okNo128(codingPath) }
  public mutating func encode<S: Sequence>(contentsOf s: S) throws where S.Element == UInt128 { throw okNo128(codingPath) } }
extension SingleValueEncodingContainer {
  public mutating func encode(_ v: Int128) throws { throw okNo128(codingPath) }
  public mutating func encode(_ v: UInt128) throws { throw okNo128(codingPath) } }
extension KeyedEncodingContainerProtocol {
  public mutating func encode(_ v: Int128, forKey k: Key) throws { throw okNo128(codingPath) }
  public mutating func encode(_ v: UInt128, forKey k: Key) throws { throw okNo128(codingPath) }
  public mutating func encodeIfPresent(_ v: Int128?, forKey k: Key) throws { if v != nil { throw okNo128(codingPath) } }
  public mutating func encodeIfPresent(_ v: UInt128?, forKey k: Key) throws { if v != nil { throw okNo128(codingPath) } } }

// MARK: RangeSet
public struct RangeSet<Bound: Comparable>: Equatable { var all: [Range<Bound>]
  public struct Ranges: RandomAccessCollection, Equatable { var all: [Range<Bound>]; public var startIndex: Int { 0 }; public var endIndex: Int { all.count }; public var count: Int { all.count }; public subscript(i: Int) -> Range<Bound> { all[i] } }
  public var ranges: Ranges { Ranges(all: all) }
  public init<S: Sequence>(_ s: S) where S.Element == Range<Bound> { all = []
    for r in s.filter({ !$0.isEmpty }).sorted(by: { $0.lowerBound < $1.lowerBound }) { if let l = all.last, r.lowerBound <= l.upperBound { all[all.count - 1] = l.lowerBound..<Swift.max(l.upperBound, r.upperBound) } else { all.append(r) } } } }
extension RangeSet {
  public init() { all = [] }
  public init(_ r: Range<Bound>) { all = r.isEmpty ? [] : [r] }
  public var isEmpty: Bool { all.isEmpty }
  public mutating func formUnion(_ o: __owned RangeSet) { self = RangeSet(all + o.all) }
  public func subtracting(_ o: RangeSet) -> RangeSet { var left = all
    for c in o.all { left = left.flatMap { r -> [Range<Bound>] in if c.upperBound <= r.lowerBound || c.lowerBound >= r.upperBound { return [r] }
      var p: [Range<Bound>] = []; if r.lowerBound < c.lowerBound { p.append(r.lowerBound..<c.lowerBound) }; if c.upperBound < r.upperBound { p.append(c.upperBound..<r.upperBound) }; return p } }
    return RangeSet(left) }
  public func isSubset(of o: RangeSet) -> Bool { all.allSatisfy { r in o.all.contains { $0.lowerBound <= r.lowerBound && $0.upperBound >= r.upperBound } } } }
extension RangeSet {
  public func intersection(_ o: RangeSet) -> RangeSet { RangeSet(all.flatMap { r in o.all.compactMap { let l = Swift.max(r.lowerBound, $0.lowerBound), u = Swift.min(r.upperBound, $0.upperBound); return l < u ? l..<u : nil } }) }
  public mutating func insert<C: Collection>(_ i: Bound, within c: C) -> Bool where C.Index == Bound { var r = Ranges(all: all); defer { all = r.all }; return r._insert(contentsOf: i..<c.index(after: i)) }
  public var _ranges: Ranges { get { Ranges(all: all) } set { all = newValue.all } } }
extension RangeSet.Ranges { public mutating func _insert(contentsOf r: Range<Bound>) -> Bool { let had = all.contains { $0.lowerBound <= r.lowerBound && $0.upperBound >= r.upperBound }; all = RangeSet(all + [r]).all; return !had && !r.isEmpty } }
extension TaskGroup { public mutating func awaitAllRemainingTasks(isolation: isolated (any Actor)? = #isolation) async { while await next(isolation: isolation) != nil { } } }
public func withTaskCancellationHandler<T>(operation: () async throws -> T, onCancel: @Sendable () -> (), isolation: isolated (any Actor)? = #isolation) async rethrows -> T { try await _Concurrency.withTaskCancellationHandler(operation: operation, onCancel: onCancel) }
extension RangeSet: Hashable where Bound: Hashable { }

// MARK: Synchronization
@frozen @_rawLayout(like: Value, movesAsLike) public struct _Cell<Value: ~Copyable>: ~Copyable { }
@frozen public struct Mutex<Value: ~Copyable>: ~Copyable { let handle: UInt32; let value: _Cell<Value> }
public protocol AtomicRepresentable { associatedtype AtomicRepresentation: BitwiseCopyable
  static func encodeAtomicRepresentation(_ v: consuming Self) -> AtomicRepresentation
  static func decodeAtomicRepresentation(_ s: consuming AtomicRepresentation) -> Self }
@frozen @_rawLayout(like: Value.AtomicRepresentation) public struct Atomic<Value: AtomicRepresentable>: ~Copyable { }

/// A reference set once and then kept for good.
@_silgen_name("ok_atomic_load") func okAtomicLoad(_ p: UnsafeRawPointer) -> UnsafeMutableRawPointer?
@_silgen_name("ok_atomic_set") func okAtomicSet(_ p: UnsafeRawPointer, _ v: UnsafeMutableRawPointer) -> UnsafeMutableRawPointer   // what is there afterwards
@frozen @_rawLayout(size: 8, alignment: 8) public struct AtomicLazyReference<Instance: AnyObject>: ~Copyable { }
extension AtomicLazyReference {
  borrowing func okPlace() -> UnsafeRawPointer { UnsafeRawPointer(Builtin.addressOfRawLayout(self)) }
  public borrowing func load() -> Instance? { okAtomicLoad(okPlace()).map { Unmanaged<Instance>.fromOpaque($0).takeUnretainedValue() } }
  public borrowing func storeIfNil(_ v: consuming Instance) -> Instance { let mine = Unmanaged.passRetained(v), there = okAtomicSet(okPlace(), mine.toOpaque())
    if there != mine.toOpaque() { mine.release() }; return Unmanaged<Instance>.fromOpaque(there).takeUnretainedValue() } }

// MARK: task executors. iOS 16 runs tasks on its own threads; a preference for others isn't followed.
@frozen public struct UnownedTaskExecutor: Sendable { var executor: (Int, Int) }
public protocol TaskExecutor: Executor { func enqueue(_ job: UnownedJob); func enqueue(_ job: consuming Job); func enqueue(_ job: consuming ExecutorJob); func asUnownedTaskExecutor() -> UnownedTaskExecutor }
extension UnownedTaskExecutor { public init<E: TaskExecutor>(ordinary: __shared E) { executor = (0, 0) } }
extension TaskExecutor { public func asUnownedTaskExecutor() -> UnownedTaskExecutor { UnownedTaskExecutor(executor: (0, 0)) } }
@_silgen_name("swift_task_enqueueGlobal") func okEnqueueGlobal(_ job: UnownedJob)
final class OKGlobalExecutor: TaskExecutor { static let one = OKGlobalExecutor()
  func enqueue(_ job: UnownedJob) { okEnqueueGlobal(job) }; func enqueue(_ job: consuming Job) { okEnqueueGlobal(UnownedJob(job)) }; func enqueue(_ job: consuming ExecutorJob) { okEnqueueGlobal(UnownedJob(job)) } }
public var globalConcurrentExecutor: any TaskExecutor { OKGlobalExecutor.one }
public func withTaskExecutorPreference<T, Failure>(_ e: (any TaskExecutor)?, isolation: isolated (any Actor)?, operation: () async throws(Failure) -> T) async throws(Failure) -> T { try await operation() }
extension SerialExecutor { public func asUnownedSerialExecutor() -> UnownedSerialExecutor { UnownedSerialExecutor(ordinary: self) } }

// MARK: groups that drop their results: ordinary ones here, emptied at the end. See runtime.m for their tasks.
@frozen public struct DiscardingTaskGroup { let _group: UnsafeRawPointer; public func cancelAll() { unsafeBitCast(self, to: TaskGroup<Void>.self).cancelAll() } }
extension DiscardingTaskGroup { public mutating func awaitAllRemainingTasks() async throws { var g = unsafeBitCast(self, to: TaskGroup<Void>.self); while await g.next() != nil { } } }
@frozen public struct ThrowingDiscardingTaskGroup<Failure: Error> { let _group: UnsafeRawPointer; public func cancelAll() { unsafeBitCast(self, to: ThrowingTaskGroup<Void, any Error>.self).cancelAll() } }
public func withDiscardingTaskGroup<R>(returning: R.Type, isolation: isolated (any Actor)?, body: (inout DiscardingTaskGroup) async -> R) async -> R {
  await okGroup(of: Void.self, returning: R.self) { g in var d = unsafeBitCast(g, to: DiscardingTaskGroup.self); let r = await body(&d); while await g.next() != nil { }; return r } }
public func withThrowingDiscardingTaskGroup<R>(returning: R.Type, isolation: isolated (any Actor)?, body: (inout ThrowingDiscardingTaskGroup<any Error>) async throws -> R) async throws -> R {
  try await okThrowingGroup(of: Void.self, returning: R.self) { g in var d = unsafeBitCast(g, to: ThrowingDiscardingTaskGroup<any Error>.self)
    do { let r = try await body(&d); while try await g.next() != nil { }; return r } catch { g.cancelAll(); throw error } } }
extension ThrowingTaskGroup.Iterator { public mutating func next(isolation: isolated (any Actor)?) async throws(Failure) -> ChildTaskResult? { do { return try await next() } catch { throw error as! Failure } } }
extension AsyncDropFirstSequence.Iterator {
  @_silgen_name("$ss22AsyncDropFirstSequenceV8IteratorV4next7ElementQzSgyYaKF") mutating func okNext() async throws -> Base.Element?   // the compiler crashes on next() here
  public mutating func next(isolation: isolated (any Actor)?) async throws(Base.Failure) -> Base.Element? { do { return try await okNext() } catch { throw error as! Base.Failure } } }
extension Task where Failure == any Error { public static func startOnMainActor(priority: TaskPriority? = nil, _ work: __owned @escaping @MainActor @Sendable () async throws -> Success) -> Task<Success, any Error> { Task(priority: priority) { @MainActor in try await work() } } }
extension Task where Failure == Never { public static func startOnMainActor(priority: TaskPriority? = nil, _ work: __owned @escaping @MainActor @Sendable () async -> Success) -> Task<Success, Never> { Task(priority: priority) { @MainActor in await work() } } }
extension GlobalActor { public static func preconditionIsolated(_ m: @autoclosure () -> String = String(), file: StaticString = #fileID, line: UInt = #line) { } }
extension GlobalActor { public static func assertIsolated(_ m: @autoclosure () -> String = String(), file: StaticString = #fileID, line: UInt = #line) { } }

// MARK: standard library
extension String { public static func _validate<E: _UnicodeEncoding>(_ b: UnsafeBufferPointer<E.CodeUnit>, as: E.Type) -> String? {
  var p = E.ForwardParser(), i = b.makeIterator(), out = String.UnicodeScalarView()
  while true { switch p.parseScalar(from: &i) { case .valid(let s): out.append(E.decode(s)); case .error: return nil; case .emptyInput: return String(out) } } } }
public struct OKAs_Never: Codable { public init(from d: Decoder) throws { throw DecodingError.typeMismatch(Never.self, .init(codingPath: d.codingPath, debugDescription: "Unable to decode an instance of Never.")) }; public func encode(to e: Encoder) throws { } }
extension UnkeyedDecodingContainer {
  public mutating func decode(_ t: Int128.Type) throws -> Int128 { Int128(try decode(Int64.self)) }
  public mutating func decode(_ t: UInt128.Type) throws -> UInt128 { UInt128(try decode(UInt64.self)) }
  public mutating func decodeIfPresent(_ t: Int128.Type) throws -> Int128? { try decodeIfPresent(Int64.self).map { Int128($0) } }
  public mutating func decodeIfPresent(_ t: UInt128.Type) throws -> UInt128? { try decodeIfPresent(UInt64.self).map { UInt128($0) } } }
// A container that is both: without its own version, a call would fit two.
extension SingleValueEncodingContainer where Self: UnkeyedEncodingContainer {
  public mutating func encode(_ v: Int128) throws { throw okNo128(codingPath) }
  public mutating func encode(_ v: UInt128) throws { throw okNo128(codingPath) } }
extension SingleValueDecodingContainer { public func decode(_ t: Int128.Type) throws -> Int128 { Int128(try decode(Int64.self)) }; public func decode(_ t: UInt128.Type) throws -> UInt128 { UInt128(try decode(UInt64.self)) } }
extension KeyedDecodingContainerProtocol {
  public func decode(_ t: Int128.Type, forKey k: Key) throws -> Int128 { Int128(try decode(Int64.self, forKey: k)) }
  public func decode(_ t: UInt128.Type, forKey k: Key) throws -> UInt128 { UInt128(try decode(UInt64.self, forKey: k)) }
  public func decodeIfPresent(_ t: Int128.Type, forKey k: Key) throws -> Int128? { try decodeIfPresent(Int64.self, forKey: k).map { Int128($0) } }
  public func decodeIfPresent(_ t: UInt128.Type, forKey k: Key) throws -> UInt128? { try decodeIfPresent(UInt64.self, forKey: k).map { UInt128($0) } } }

public func withCheckedContinuation<T>(isolation: isolated (any Actor)?, function: String, _ body: (CheckedContinuation<T, Never>) -> Void) async -> T {
  await withUnsafeContinuation { body(CheckedContinuation(continuation: $0, function: function)) } }
public func withCheckedThrowingContinuation<T>(isolation: isolated (any Actor)?, function: String, _ body: (CheckedContinuation<T, any Error>) -> Void) async throws -> T {
  try await withUnsafeThrowingContinuation { body(CheckedContinuation(continuation: $0, function: function)) } }
