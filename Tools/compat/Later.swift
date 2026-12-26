// More of iOS 17 and 18, as apps came to need it.
import SwiftUI
import UIKit
import ActivityKit
import WidgetKit
import ContactsUI

// MARK: Live Activities
public enum ActivityStyle: Hashable, Sendable { case standard, transient }
extension Activity {
  /// iOS 16 keeps every activity until it ends.
  public static func request(attributes: Attributes, content: ActivityContent<ContentState>, pushType: PushType? = nil, style: ActivityStyle) throws -> Activity<Attributes> { try request(attributes: attributes, content: content, pushType: pushType) } }

// MARK: Control Center
public protocol ControlValueProvider { associatedtype Value; var previewValue: Value { get }; func currentValue() async throws -> Value }
extension StaticControlConfiguration { public init<P: ControlValueProvider>(kind: String, provider: P, content: @escaping (P.Value) -> Content) { self.init(kind: kind, content: { content(provider.previewValue) }) } }

// MARK: UIKit
extension UIListContentConfiguration { public static func header() -> UIListContentConfiguration { .plainHeader() }; public static func footer() -> UIListContentConfiguration { .plainFooter() } }
extension UITextItem { public enum OKAs_Content { case link(URL), textAttachment(NSTextAttachment), tag(String) } }

/// Lies in memory as the real one does: one NSString.
public struct OKAs_UIContentSizeCategory: Comparable { let name: NSString; var real: UIContentSizeCategory { .init(rawValue: name as String) }
  public static func == (a: Self, b: Self) -> Bool { a.name == b.name }; public static func < (a: Self, b: Self) -> Bool { a.real < b.real } }

// MARK: SwiftUI
extension TabContent { public func badge(_ n: Int) -> some TabContent<TabValue> { OKMadeTab<TabValue, _>(_identifiedView: _identifiedView.badge(n)) } }
extension Tab where Value: Hashable, Content: View, Label: View {
  nonisolated public init<S: StringProtocol>(_ title: S, image: String, value: Value, role: TabRole?, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel {
    self.init(value: value, content: content, label: { DefaultTabLabel(title: Text(title), icon: Image(image)) }) } }
extension View {
  /// iOS 16 has no list of chosen contacts to add to: an app sees all or none.
  @MainActor @preconcurrency public func contactAccessPicker(isPresented: Binding<Bool>, completionHandler: @escaping ([String]) -> Void = { _ in }) -> some View {
    onChange(of: isPresented.wrappedValue) { if $0 { isPresented.wrappedValue = false; completionHandler([]) } } } }

extension KeyframesBuilder { public static func buildBlock() -> some Keyframes<Value> { OKNoFrames<Value>() } }

// MARK: Swift
extension AsyncCompactMapSequence.Iterator { @_silgen_name("$ss23AsyncCompactMapSequenceV8IteratorV4nextq_SgyYaKF") mutating func okNext() async throws -> ElementOfResult?   // the compiler crashes on next() here
  public mutating func next(isolation: isolated (any Actor)?) async throws(Base.Failure) -> ElementOfResult? { do { return try await okNext() } catch { throw error as! Base.Failure } } }
extension AsyncMapSequence.Iterator { @_silgen_name("$ss16AsyncMapSequenceV8IteratorV4nextq_SgyYaKF") mutating func okNext() async throws -> Transformed?   // the compiler crashes on next() here
  public mutating func next(isolation: isolated (any Actor)?) async throws(Base.Failure) -> Transformed? { do { return try await okNext() } catch { throw error as! Base.Failure } } }
extension AsyncFilterSequence.Iterator { @_silgen_name("$ss19AsyncFilterSequenceV8IteratorV4next7ElementQzSgyYaKF") mutating func okNext() async throws -> Base.Element?   // the compiler crashes on next() here
  public mutating func next(isolation: isolated (any Actor)?) async throws(Base.Failure) -> Base.Element? { do { return try await okNext() } catch { throw error as! Base.Failure } } }
extension AsyncPrefixSequence.Iterator { @_silgen_name("$ss19AsyncPrefixSequenceV8IteratorV4next7ElementQzSgyYaKF") mutating func okNext() async throws -> Base.Element?   // the compiler crashes on next() here
  public mutating func next(isolation: isolated (any Actor)?) async throws(Base.Failure) -> Base.Element? { do { return try await okNext() } catch { throw error as! Base.Failure } } }
extension Executor {
  public func enqueue(_ job: consuming ExecutorJob) { enqueue(UnownedJob(job)) }
  public func enqueue(_ job: consuming Job) { enqueue(UnownedJob(job)) } }
public func _diagnoseUnavailableCodeReached() -> Never { fatalError("Not available on this version of iOS") }

/// `isolated deinit`: destroy an object where its actor runs.
@_silgen_name("ok_is_current") func okIsCurrent(_ id: Int, _ how: Int) -> Bool
func okRun(on a: isolated any Actor, _ work: () -> Void) { work() }
@_silgen_name("swift_task_deinitOnExecutor") public func okDeinit(_ o: UnsafeMutableRawPointer, _ work: UnsafeRawPointer, _ id: Int, _ how: Int, _ flags: Int) {
  let destroy = unsafeBitCast(work, to: (@convention(c) (UnsafeMutableRawPointer) -> Void).self)
  if id == 0 || okIsCurrent(id, how) { return destroy(o) }
  nonisolated(unsafe) let o = o
  if id == unsafeBitCast(DispatchQueue.main, to: Int.self) { if Thread.isMainThread { destroy(o) } else { DispatchQueue.main.async { destroy(o) } }; return }
  guard let a = unsafeBitCast(id, to: AnyObject.self) as? any Actor else { return destroy(o) }
  Task { await okRun(on: a) { destroy(o) } } }

// Stands in for a type of a newer iOS than the app needs (names.m).
public struct OKLeftOut {}
