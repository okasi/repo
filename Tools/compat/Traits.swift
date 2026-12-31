// UIKit's trait system from iOS 17: custom traits, overrides and typed access.
import SwiftUI
import UIKit

public protocol UITraitDefinition { associatedtype Value
  static var defaultValue: Value { get }
  static var identifier: String { get }
  static var name: String { get }
  static var affectsColorAppearance: Bool { get }
  static var _defaultValueRepresentsUnspecified: Bool { get }
  static var _isPrivate: Bool { get } }
extension UITraitDefinition {
  public static var identifier: String { String(reflecting: self) }
  public static var name: String { String(describing: self) }
  public static var affectsColorAppearance: Bool { false }
  public static var _defaultValueRepresentsUnspecified: Bool { false }
  public static var _isPrivate: Bool { false } }

/// A trait iOS 16 has too: how to read it from, and turn it into, a trait collection.
protocol OKSystemTrait: UITraitDefinition { static func okRead(_ t: UITraitCollection) -> Value; static func okMake(_ v: Value) -> UITraitCollection }
public struct UITraitUserInterfaceStyle: OKSystemTrait { public static var defaultValue: UIUserInterfaceStyle { .unspecified }
  static func okRead(_ t: UITraitCollection) -> UIUserInterfaceStyle { t.userInterfaceStyle }; static func okMake(_ v: UIUserInterfaceStyle) -> UITraitCollection { .init(userInterfaceStyle: v) } }
public struct UITraitDisplayScale: OKSystemTrait { public static var defaultValue: CGFloat { 0 }
  static func okRead(_ t: UITraitCollection) -> CGFloat { t.displayScale }; static func okMake(_ v: CGFloat) -> UITraitCollection { .init(displayScale: v) } }
public struct UITraitLayoutDirection: OKSystemTrait { public static var defaultValue: UITraitEnvironmentLayoutDirection { .unspecified }
  static func okRead(_ t: UITraitCollection) -> UITraitEnvironmentLayoutDirection { t.layoutDirection }; static func okMake(_ v: UITraitEnvironmentLayoutDirection) -> UITraitCollection { .init(layoutDirection: v) } }
public struct UITraitLegibilityWeight: OKSystemTrait { public static var defaultValue: UILegibilityWeight { .unspecified }
  static func okRead(_ t: UITraitCollection) -> UILegibilityWeight { t.legibilityWeight }; static func okMake(_ v: UILegibilityWeight) -> UITraitCollection { .init(legibilityWeight: v) } }
public struct UITraitVerticalSizeClass: OKSystemTrait { public static var defaultValue: UIUserInterfaceSizeClass { .unspecified }
  static func okRead(_ t: UITraitCollection) -> UIUserInterfaceSizeClass { t.verticalSizeClass }; static func okMake(_ v: UIUserInterfaceSizeClass) -> UITraitCollection { .init(verticalSizeClass: v) } }
public struct UITraitHorizontalSizeClass: OKSystemTrait { public static var defaultValue: UIUserInterfaceSizeClass { .unspecified }
  static func okRead(_ t: UITraitCollection) -> UIUserInterfaceSizeClass { t.horizontalSizeClass }; static func okMake(_ v: UIUserInterfaceSizeClass) -> UITraitCollection { .init(horizontalSizeClass: v) } }
public struct UITraitUserInterfaceIdiom: OKSystemTrait { public static var defaultValue: UIUserInterfaceIdiom { .unspecified }
  static func okRead(_ t: UITraitCollection) -> UIUserInterfaceIdiom { t.userInterfaceIdiom }; static func okMake(_ v: UIUserInterfaceIdiom) -> UITraitCollection { .init(userInterfaceIdiom: v) } }
public struct UITraitAccessibilityContrast: OKSystemTrait { public static var defaultValue: UIAccessibilityContrast { .unspecified }
  static func okRead(_ t: UITraitCollection) -> UIAccessibilityContrast { t.accessibilityContrast }; static func okMake(_ v: UIAccessibilityContrast) -> UITraitCollection { .init(accessibilityContrast: v) } }
public struct UITraitPreferredContentSizeCategory: OKSystemTrait { public static var defaultValue: UIContentSizeCategory { .unspecified }
  static func okRead(_ t: UITraitCollection) -> UIContentSizeCategory { t.preferredContentSizeCategory }; static func okMake(_ v: UIContentSizeCategory) -> UITraitCollection { .init(preferredContentSizeCategory: v) } }

public protocol UIMutableTraits {
  subscript<T: UITraitDefinition>(trait: T.Type) -> T.Value { get set }
  subscript<T: UITraitDefinition>(trait: T.Type) -> T.Value where T.Value == CGFloat? { get set }
  subscript<T: UITraitDefinition>(trait: T.Type) -> T.Value where T.Value == Bool { get set }
  subscript<T: UITraitDefinition>(trait: T.Type) -> T.Value where T.Value == CGFloat { get set }
  subscript<T: UITraitDefinition>(trait: T.Type) -> T.Value where T.Value: RawRepresentable { get set }
  subscript<T: UITraitDefinition>(trait: T.Type) -> T.Value where T.Value: RawRepresentable, T.Value.RawValue == Int { get set }
  subscript<T: UITraitDefinition>(trait: T.Type) -> T.Value where T.Value == Int { get set } }
extension UIMutableTraits {
  func okGet<T: UITraitDefinition>(_ t: T.Type) -> T.Value { self[t] }
  mutating func okSet<T: UITraitDefinition>(_ t: T.Type, _ v: T.Value) { self[t] = v }
  public var userInterfaceStyle: UIUserInterfaceStyle { get { okGet(UITraitUserInterfaceStyle.self) } set { okSet(UITraitUserInterfaceStyle.self, newValue) } }
  public var displayScale: CGFloat { get { okGet(UITraitDisplayScale.self) } set { okSet(UITraitDisplayScale.self, newValue) } }
  public var layoutDirection: UITraitEnvironmentLayoutDirection { get { okGet(UITraitLayoutDirection.self) } set { okSet(UITraitLayoutDirection.self, newValue) } }
  public var legibilityWeight: UILegibilityWeight { get { okGet(UITraitLegibilityWeight.self) } set { okSet(UITraitLegibilityWeight.self, newValue) } }
  public var verticalSizeClass: UIUserInterfaceSizeClass { get { okGet(UITraitVerticalSizeClass.self) } set { okSet(UITraitVerticalSizeClass.self, newValue) } }
  public var horizontalSizeClass: UIUserInterfaceSizeClass { get { okGet(UITraitHorizontalSizeClass.self) } set { okSet(UITraitHorizontalSizeClass.self, newValue) } }
  public var userInterfaceIdiom: UIUserInterfaceIdiom { get { okGet(UITraitUserInterfaceIdiom.self) } set { okSet(UITraitUserInterfaceIdiom.self, newValue) } }
  public var accessibilityContrast: UIAccessibilityContrast { get { okGet(UITraitAccessibilityContrast.self) } set { okSet(UITraitAccessibilityContrast.self, newValue) } }
  public var preferredContentSizeCategory: UIContentSizeCategory { get { okGet(UITraitPreferredContentSizeCategory.self) } set { okSet(UITraitPreferredContentSizeCategory.self, newValue) } }
}

// MARK: where custom values live
// iOS 16's trait collections can already carry named values of an app's own, and views and view
// controllers pass them on to what's inside them. Only the Swift way to them is new.
final class OKTraitBox: NSObject { let v: Any; init(_ v: Any) { self.v = v }
  override func isEqual(_ o: Any?) -> Bool { guard let o = o as? OKTraitBox else { return false }; if o === self { return true }; if let a = v as? AnyHashable, let b = o.v as? AnyHashable { return a == b }; return OKTraitBox.same(v, o.v) }
  // Values that can only be compared, or not even that: then by what they are made of, as setting the same one again is no change.
  static func same(_ a: Any, _ b: Any) -> Bool {
    func e<T: Equatable>(_ x: T) -> Bool { (b as? T) == x }
    if let x = a as? any Equatable { return e(x) }
    func m<T>(_ x: T) -> Bool { guard type(of: a) == type(of: b), var y = b as? T else { return false }; var x = x; return withUnsafeBytes(of: &x) { p in withUnsafeBytes(of: &y) { p.elementsEqual($0) } } }
    return _openExistential(a, do: m) }
  override var hash: Int { (v as? AnyHashable)?.hashValue ?? 0 } }
typealias OKValues = [ObjectIdentifier: OKTraitBox]
@_silgen_name("ok_trait_value") func okTraitValue(_ t: UITraitCollection, _ name: NSString) -> Unmanaged<AnyObject>?
@_silgen_name("ok_trait_make") func okTraitMake(_ v: AnyObject, _ name: NSString) -> Unmanaged<UITraitCollection>?
@_silgen_name("ok_trait_env") func okTraitEnv(_ t: UITraitCollection) -> Unmanaged<AnyObject>?
@_silgen_name("ok_trait_override") func okTraitOverride(_ owner: AnyObject, _ t: UITraitCollection?)
func okTraitName(_ i: ObjectIdentifier) -> NSString { "ok.\(UInt(bitPattern: i))" as NSString }
/// SwiftUI reads some traits where there's no view to ask, so what a window, a scene or the outermost
/// view controller was given stands in there. What a single view was given never does.
enum OKCustom { static let lock = NSLock(); private static var all = [ObjectIdentifier: (OKTraitBox, Bool)]()
  static func get(_ i: ObjectIdentifier) -> OKTraitBox? { lock.lock(); defer { lock.unlock() }; return all[i]?.0 }
  static func set(_ i: ObjectIdentifier, _ v: OKTraitBox?, sure: Bool) { lock.lock(); defer { lock.unlock() }; if sure || all[i]?.1 != true { all[i] = v.map { ($0, sure) } } } }
func okCast<A, B>(_ a: A, _ b: B.Type) -> B { a as! B }
private var okEnvKey = 0
extension UITraitCollection {
  /// The values set in the SwiftUI view around: iOS 16 hands its environment along.
  var okAround: UITraitCollection? { guard let w = okTraitEnv(self)?.takeUnretainedValue() else { return nil }
    if let b = objc_getAssociatedObject(w, &okEnvKey) as? OKTraitsBox { return b.traits }
    let e = Mirror(reflecting: w).children.lazy.compactMap { $0.value as? EnvironmentValues }.first, b = e?.okTraits ?? OKTraitsBox()
    objc_setAssociatedObject(w, &okEnvKey, b, .OBJC_ASSOCIATION_RETAIN); return b.traits }
  func okRead<T: UITraitDefinition>(_ t: T.Type) -> T.Value {
    if let s = T.self as? any OKSystemTrait.Type { func r<S: OKSystemTrait>(_ s: S.Type) -> Any { s.okRead(self) }; return r(s) as! T.Value }
    let i = ObjectIdentifier(T.self), n = okTraitName(i)
    let b = (okTraitValue(self, n) ?? okAround.flatMap { okTraitValue($0, n) })?.takeUnretainedValue() as? OKTraitBox
    return ((b ?? OKCustom.get(i))?.v as? T.Value) ?? T.defaultValue }
  public subscript<T: UITraitDefinition>(t: T.Type) -> T.Value { okRead(t) }
  public subscript<T: UITraitDefinition>(t: T.Type) -> T.Value where T.Value == CGFloat? { okRead(t) }
  public subscript<T: UITraitDefinition>(t: T.Type) -> T.Value where T.Value == Bool { okRead(t) }
  public subscript<T: UITraitDefinition>(t: T.Type) -> T.Value where T.Value == CGFloat { okRead(t) }
  public subscript<T: UITraitDefinition>(t: T.Type) -> T.Value where T.Value == Int { okRead(t) }
  public subscript<T: UITraitDefinition>(t: T.Type) -> T.Value where T.Value: RawRepresentable { okRead(t) }
  public subscript<T: UITraitDefinition>(t: T.Type) -> T.Value where T.Value: RawRepresentable, T.Value.RawValue == Int { okRead(t) }
  public func modifyingTraits(_ f: (inout any UIMutableTraits) -> ()) -> UITraitCollection { let e = OKEdit(self); var m: any UIMutableTraits = e; f(&m); return e.made }
  // An allocating initialiser, so it can return the collection the edits produced.
  @_silgen_name("$sSo17UITraitCollectionC5UIKitE9mutationsAByAC15UIMutableTraits_pzXE_tcfC")
  public static func okInit(_ f: (inout any UIMutableTraits) -> ()) -> UITraitCollection { UITraitCollection().modifyingTraits(f) }
  public static var systemTraitsAffectingColorAppearance: [any UITraitDefinition.Type] { [UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self] }
}
final class OKTraitsBox: NSObject { let traits: UITraitCollection?; init(_ t: UITraitCollection? = nil) { traits = t }
  // The same values give the same box, or SwiftUI would take every update for a change.
  private static let lock = NSLock(); private static var known = [UITraitCollection: OKTraitsBox]()
  static func of(_ t: UITraitCollection) -> OKTraitsBox { lock.lock(); defer { lock.unlock() }; if let b = known[t] { return b }; if known.count > 200 { known.removeAll() }; let b = OKTraitsBox(t); known[t] = b; return b } }
func okCustomTraits(_ v: OKValues) -> [UITraitCollection] { v.compactMap { okTraitMake($0.value, okTraitName($0.key))?.takeUnretainedValue() } }
final class OKEdit: UIMutableTraits { let base: UITraitCollection; var parts: [UITraitCollection] = [], values = OKValues()
  init(_ b: UITraitCollection) { base = b }
  var made: UITraitCollection { UITraitCollection(traitsFrom: [base] + parts + okCustomTraits(values)) }
  func get<T: UITraitDefinition>(_ t: T.Type) -> T.Value { made.okRead(t) }
  func set<T: UITraitDefinition>(_ t: T.Type, _ v: T.Value) {
    if let s = T.self as? any OKSystemTrait.Type { func m<S: OKSystemTrait>(_ s: S.Type) { parts.append(s.okMake(okCast(v, S.Value.self))) }; m(s) } else { values[ObjectIdentifier(t)] = OKTraitBox(v) } }
  subscript<T: UITraitDefinition>(t: T.Type) -> T.Value { get { get(t) } set { set(t, newValue) } }
  subscript<T: UITraitDefinition>(t: T.Type) -> T.Value where T.Value == CGFloat? { get { get(t) } set { set(t, newValue) } }
  subscript<T: UITraitDefinition>(t: T.Type) -> T.Value where T.Value == Bool { get { get(t) } set { set(t, newValue) } }
  subscript<T: UITraitDefinition>(t: T.Type) -> T.Value where T.Value == CGFloat { get { get(t) } set { set(t, newValue) } }
  subscript<T: UITraitDefinition>(t: T.Type) -> T.Value where T.Value == Int { get { get(t) } set { set(t, newValue) } }
  subscript<T: UITraitDefinition>(t: T.Type) -> T.Value where T.Value: RawRepresentable { get { get(t) } set { set(t, newValue) } }
  subscript<T: UITraitDefinition>(t: T.Type) -> T.Value where T.Value: RawRepresentable, T.Value.RawValue == Int { get { get(t) } set { set(t, newValue) } }
}

public struct UITraitOverrides: UIMutableTraits { let owner: AnyObject
  final class Set: NSObject { var ids = Swift.Set<ObjectIdentifier>(), values = OKValues() }
  static var key = 0
  var ids: Set { if let s = objc_getAssociatedObject(owner, &Self.key) as? Set { return s }; let s = Set(); objc_setAssociatedObject(owner, &Self.key, s, .OBJC_ASSOCIATION_RETAIN); return s }
  var traits: UITraitCollection { (owner as? UITraitEnvironment)?.traitCollection ?? (owner as? UIPresentationController)?.traitCollection ?? .current }
  public func contains(_ t: any UITraitDefinition.Type) -> Bool { ids.ids.contains(ObjectIdentifier(t)) }
  public func remove(_ t: any UITraitDefinition.Type) { let i = ObjectIdentifier(t); guard ids.ids.remove(i) != nil else { return }
    if t == UITraitUserInterfaceStyle.self { style(.unspecified) } else if !(t is any OKSystemTrait.Type) { custom(i, nil) } }
  func style(_ s: UIUserInterfaceStyle) { (owner as? UIView)?.overrideUserInterfaceStyle = s; (owner as? UIViewController)?.overrideUserInterfaceStyle = s; (owner as? UIPresentationController)?.presentedViewController.overrideUserInterfaceStyle = s }
  func get<T: UITraitDefinition>(_ t: T.Type) -> T.Value { traits.okRead(t) }
  func set<T: UITraitDefinition>(_ t: T.Type, _ v: T.Value) { ids.ids.insert(ObjectIdentifier(t))
    if let s = v as? UIUserInterfaceStyle, t == UITraitUserInterfaceStyle.self { style(s); return }
    if let s = T.self as? any OKSystemTrait.Type { func m<S: OKSystemTrait>(_ s: S.Type) -> UITraitCollection { s.okMake(okCast(v, S.Value.self)) }
      if let c = owner as? UIViewController, let p = c.parent { p.setOverrideTraitCollection(UITraitCollection(traitsFrom: [p.overrideTraitCollection(forChild: c) ?? .init(), m(s)]), forChild: c) }
      else if let p = owner as? UIPresentationController { p.overrideTraitCollection = UITraitCollection(traitsFrom: [p.overrideTraitCollection ?? .init(), m(s)]) }
      return }
    custom(ObjectIdentifier(t), OKTraitBox(v)) }
  func custom(_ i: ObjectIdentifier, _ v: OKTraitBox?) { let s = ids; if let v, s.values[i] == v { return }; s.values[i] = v
    okTraitOverride(owner, s.values.isEmpty ? nil : UITraitCollection(traitsFrom: okCustomTraits(s.values)))
    if owner is UIWindow || owner is UIWindowScene { OKCustom.set(i, v, sure: true) } else if let c = owner as? UIViewController, c.parent == nil { OKCustom.set(i, v, sure: false) }
    okTraitsChanged() }
  public subscript<T: UITraitDefinition>(t: T.Type) -> T.Value { get { get(t) } nonmutating set { set(t, newValue) } }
  public subscript<T: UITraitDefinition>(t: T.Type) -> T.Value where T.Value == CGFloat? { get { get(t) } nonmutating set { set(t, newValue) } }
  public subscript<T: UITraitDefinition>(t: T.Type) -> T.Value where T.Value == Bool { get { get(t) } nonmutating set { set(t, newValue) } }
  public subscript<T: UITraitDefinition>(t: T.Type) -> T.Value where T.Value == CGFloat { get { get(t) } nonmutating set { set(t, newValue) } }
  public subscript<T: UITraitDefinition>(t: T.Type) -> T.Value where T.Value == Int { get { get(t) } nonmutating set { set(t, newValue) } }
  public subscript<T: UITraitDefinition>(t: T.Type) -> T.Value where T.Value: RawRepresentable { get { get(t) } nonmutating set { set(t, newValue) } }
  public subscript<T: UITraitDefinition>(t: T.Type) -> T.Value where T.Value: RawRepresentable, T.Value.RawValue == Int { get { get(t) } nonmutating set { set(t, newValue) } }
}
@_silgen_name("ok_traits_changed") func okTraitsChanged()

// MARK: change registration
@_silgen_name("ok_register_traits") func okRegister(_ o: AnyObject, _ names: NSArray, _ h: @escaping @convention(block) (AnyObject, UITraitCollection) -> ()) -> Unmanaged<AnyObject>
func okNames(_ t: [any UITraitDefinition.Type]) -> NSArray { t.map { $0 is any OKSystemTrait.Type ? String(describing: $0) as NSString : okTraitName(ObjectIdentifier($0)) } as NSArray }
@_silgen_name("ok_custom_value") func okCustomValue(_ t: UITraitCollection, _ name: NSString) -> Unmanaged<AnyObject>? {
  if let v = okTraitValue(t, name) ?? t.okAround.flatMap({ okTraitValue($0, name) }) { return Unmanaged.passRetained(v.takeUnretainedValue()).autorelease() }
  guard let n = UInt(name.substring(from: 3)), let p = UnsafeRawPointer(bitPattern: n) else { return nil }
  return OKCustom.get(unsafeBitCast(p, to: ObjectIdentifier.self)).map { Unmanaged.passRetained($0).autorelease() } }
func okWatch<T>(_ o: AnyObject, _ t: [any UITraitDefinition.Type], _ handler: @escaping (T, UITraitCollection) -> ()) -> any UITraitChangeRegistration {
  unsafeBitCast(okRegister(o, okNames(t)) { o, p in if let o = o as? T { handler(o, p) } }.takeUnretainedValue(), to: (any UITraitChangeRegistration).self) }
func okForget(_ o: NSObject, _ r: any UITraitChangeRegistration) { _ = o.perform(Selector(("unregisterForTraitChanges:")), with: r) }
@MainActor public protocol UITraitChangeObservable {
  @discardableResult func registerForTraitChanges<T: UITraitEnvironment>(_ t: [any UITraitDefinition.Type], handler: @escaping (T, UITraitCollection) -> ()) -> any UITraitChangeRegistration }
extension UIView: UITraitChangeObservable {
  nonisolated public func registerForTraitChanges<T: UITraitEnvironment>(_ t: [any UITraitDefinition.Type], handler: @escaping (T, UITraitCollection) -> ()) -> any UITraitChangeRegistration { okWatch(self, t, handler) }
  nonisolated public func unregisterForTraitChanges(_ r: any UITraitChangeRegistration) { okForget(self, r) }
  public var traitOverrides: UITraitOverrides { get { UITraitOverrides(owner: self) } set { } }
  public static func animate(springDuration d: Double = 0.5, bounce: CGFloat = 0, initialSpringVelocity v: CGFloat = 0, delay: Double = 0, options: UIView.AnimationOptions = [], animations: () -> (), completion: ((Bool) -> ())? = nil) {
    withoutActuallyEscaping(animations) { a in UIView.animate(withDuration: d, delay: delay, usingSpringWithDamping: Swift.min(1, Swift.max(0.05, bounce >= 0 ? 1 - bounce : 1 / (1 + bounce))), initialSpringVelocity: v, options: options, animations: a, completion: completion) } }
}
extension UIViewController: UITraitChangeObservable {
  nonisolated public func registerForTraitChanges<T: UITraitEnvironment>(_ t: [any UITraitDefinition.Type], handler: @escaping (T, UITraitCollection) -> ()) -> any UITraitChangeRegistration { okWatch(self, t, handler) }
  nonisolated public func unregisterForTraitChanges(_ r: any UITraitChangeRegistration) { okForget(self, r) }
  public var traitOverrides: UITraitOverrides { get { UITraitOverrides(owner: self) } set { } }
}
extension UIPresentationController { public var traitOverrides: UITraitOverrides { get { UITraitOverrides(owner: self) } set { } } }
extension UIPresentationController: UITraitChangeObservable {
  nonisolated public func registerForTraitChanges<T: UITraitEnvironment>(_ t: [any UITraitDefinition.Type], handler: @escaping (T, UITraitCollection) -> ()) -> any UITraitChangeRegistration { okWatch(self, t, handler) }
  nonisolated public func unregisterForTraitChanges(_ r: any UITraitChangeRegistration) { okForget(self, r) } }

// MARK: traits as SwiftUI environment values
public protocol UITraitBridgedEnvironmentKey: EnvironmentKey {
  static func read(from traits: UITraitCollection) -> Value
  static func write(to traits: inout any UIMutableTraits, value: Value) }
struct OKBridge<K: UITraitBridgedEnvironmentKey>: EnvironmentKey { static var defaultValue: K.Value? { nil } }
struct OKTraitsKey: EnvironmentKey { static var defaultValue: OKTraitsBox? { nil } }
extension EnvironmentValues {
  var okTraits: OKTraitsBox? { get { self[OKTraitsKey.self] } set { self[OKTraitsKey.self] = newValue } }
  public subscript<K: UITraitBridgedEnvironmentKey>(k: K.Type) -> K.Value { get { self[OKBridge<K>.self] ?? K.read(from: okTraits?.traits.map { UITraitCollection(traitsFrom: [.current, $0]) } ?? .current) }
    set { self[OKBridge<K>.self] = newValue; let e = OKEdit(okTraits?.traits ?? UITraitCollection()); var m: any UIMutableTraits = e; K.write(to: &m, value: newValue); okTraits = .of(e.made) } } }

// MARK: other UIKit
extension UIBackgroundConfiguration { public static func listCell() -> UIBackgroundConfiguration { .listPlainCell() } }
extension UIPopoverPresentationControllerSourceItem { public func frame(in view: UIView) -> CGRect? {
  if let v = self as? UIView { return v.convert(v.bounds, to: view) }
  if let v = (self as? NSObject)?.value(forKey: "view") as? UIView { return v.convert(v.bounds, to: view) }
  return nil } }
