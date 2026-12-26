// SwiftData (iOS 17), and the predicates it searches with. Objects are kept in memory and saved, as the values the app
// gives, to one property list next to where the database would be. Relations between objects aren't supported.
import Foundation

// MARK: predicates (their other parts are in Tips.swift)
public struct Predicate<each Input>: @unchecked Sendable {
  public let expression: any StandardPredicateExpression<Bool>
  public let variable: (repeat PredicateExpressions.Variable<each Input>)
  public init(_ builder: (repeat PredicateExpressions.Variable<each Input>) -> any StandardPredicateExpression<Bool>) {
    let v = (repeat PredicateExpressions.Variable<each Input>())
    variable = v; expression = builder(repeat each v) }
  public func evaluate(_ input: repeat each Input) throws -> Bool {
    var b = PredicateBindings()
    func bind<T>(_ v: PredicateExpressions.Variable<T>, _ i: T) { b[v] = i }
    repeat bind(each variable, each input)
    return try expression.evaluate(b) }
}
public typealias OKKeyPath<A, B> = Swift.KeyPath<A, B>   // the name means something else in there
extension PredicateExpressions {
  public struct Conjunction<LHS: PredicateExpression, RHS: PredicateExpression>: PredicateExpression where LHS.Output == Bool, RHS.Output == Bool { public let lhs: LHS, rhs: RHS
    public init(lhs: LHS, rhs: RHS) { self.lhs = lhs; self.rhs = rhs }; public func evaluate(_ b: PredicateBindings) throws -> Bool { try lhs.evaluate(b) && rhs.evaluate(b) } }
  public struct KeyPath<Root: PredicateExpression, Output>: PredicateExpression { public let root: Root, keyPath: OKKeyPath<Root.Output, Output>
    public init(root: Root, keyPath: OKKeyPath<Root.Output, Output>) { self.root = root; self.keyPath = keyPath }; public func evaluate(_ b: PredicateBindings) throws -> Output { try root.evaluate(b)[keyPath: keyPath] } }
  public static func build_Conjunction<L: PredicateExpression, R: PredicateExpression>(lhs: L, rhs: R) -> Conjunction<L, R> where L.Output == Bool, R.Output == Bool { Conjunction(lhs: lhs, rhs: rhs) }
  public static func build_KeyPath<Root: PredicateExpression, Value>(root: Root, keyPath: OKKeyPath<Root.Output, Value>) -> KeyPath<Root, Value> { KeyPath(root: root, keyPath: keyPath) }
}
extension PredicateExpressions.Conjunction: Codable, StandardPredicateExpression, Sendable where LHS: StandardPredicateExpression, RHS: StandardPredicateExpression { }
extension PredicateExpressions.KeyPath: Codable, StandardPredicateExpression, @unchecked Sendable where Root: StandardPredicateExpression {
  public init(from d: Decoder) throws { throw OKPredicateError() }; public func encode(to e: Encoder) throws { throw OKPredicateError() } }

// MARK: descriptions
public protocol SchemaProperty: Codable, Hashable { var name: String { get set } }
public protocol VersionedSchema { static var models: [any PersistentModel.Type] { get }; static var versionIdentifier: Schema.Version { get } }
public final class Schema: Hashable, @unchecked Sendable {
  public struct Version: Hashable, Codable, Comparable, Sendable { public let major: Int, minor: Int, patch: Int
    public init(_ major: Int, _ minor: Int, _ patch: Int) { self.major = major; self.minor = minor; self.patch = patch }
    public static func < (a: Version, b: Version) -> Bool { (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch) } }
  public struct PropertyMetadata { let name: String, path: AnyKeyPath, value: Any?
    public init(name: String, keypath: AnyKeyPath, defaultValue: Any? = nil, metadata: (any SchemaProperty)? = nil) { self.name = name; path = keypath; value = defaultValue } }
  public static func == (a: Schema, b: Schema) -> Bool { a === b }; public func hash(into h: inout Hasher) { h.combine(ObjectIdentifier(self)) }
}
public struct PersistentIdentifier: Hashable, Identifiable, Codable, Sendable { public struct ID: Hashable, Codable, Sendable { let entity: String, key: String }
  public let id: ID; public var entityName: String { id.entity } }
public protocol DataStoreConfiguration: Hashable { var name: String { get } }
public struct ModelConfiguration: Hashable, Sendable, Identifiable, DataStoreConfiguration {
  public struct CloudKitDatabase: Hashable, Sendable { public static var automatic: Self { .init() }; public static var none: Self { .init() } }
  public struct GroupContainer: Hashable, Sendable { let group: String?; public static var automatic: Self { .init(group: nil) }; public static var none: Self { .init(group: nil) }; public static func identifier(_ g: String) -> Self { .init(group: g) } }
  public let name: String, url: URL, isStoredInMemoryOnly: Bool, allowsSave: Bool; public var id: URL { url }
  public init(_ name: String? = nil, schema: Schema? = nil, isStoredInMemoryOnly: Bool = false, allowsSave: Bool = true, groupContainer: GroupContainer = .automatic, cloudKitDatabase: CloudKitDatabase = .automatic) {
    let f = FileManager.default, dir = groupContainer.group.flatMap { f.containerURL(forSecurityApplicationGroupIdentifier: $0) }?.appendingPathComponent("Library/Application Support") ?? f.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    self.name = name ?? "default"; url = dir.appendingPathComponent(self.name + ".store"); self.isStoredInMemoryOnly = isStoredInMemoryOnly; self.allowsSave = allowsSave }
  public init(_ name: String? = nil, schema: Schema? = nil, url: URL, allowsSave: Bool = true, cloudKitDatabase: CloudKitDatabase = .automatic) {
    self.name = name ?? url.deletingPathExtension().lastPathComponent; self.url = url; isStoredInMemoryOnly = false; self.allowsSave = allowsSave }
}

// MARK: values
/// One value of an object: as the app gave it, or as it was read from the file, where only the property knows its type.
struct OKCell { var value: Any?, data: Data?, encode: () -> Data?
  init<V: Encodable>(_ v: V) { value = v; data = nil; encode = { try? PropertyListEncoder().encode([v]) } }
  init(stored: Data) { value = nil; data = stored; encode = { stored } } }
/// What a container keeps. Every context has objects of its own and only meets the others' here.
final class OKRows: @unchecked Sendable { typealias Row = [String: OKCell]
  private var all: [String: [String: Row]] = [:]; private let lock = NSLock(), file: URL?, order = DispatchQueue(label: "okasikit.swiftdata")
  init(_ url: URL?) { file = url?.appendingPathExtension("okasikit")   // a newer iOS would expect its own database under the original name
    guard let file, let d = try? Data(contentsOf: file), let p = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: [String: [String: Data]]] else { return }
    all = p.mapValues { $0.mapValues { $0.mapValues { OKCell(stored: $0) } } } }
  func of(_ entity: String) -> [String: Row] { lock.lock(); defer { lock.unlock() }; return all[entity] ?? [:] }
  func save(_ changed: [(PersistentIdentifier.ID, Row)], _ gone: [PersistentIdentifier.ID]) throws {
    lock.lock(); for (i, r) in changed { all[i.entity, default: [:]][i.key] = r }; for i in gone { all[i.entity]?[i.key] = nil }; lock.unlock()
    guard let file else { return }
    try order.sync { lock.lock(); let now = all; lock.unlock()
      let p = now.mapValues { $0.mapValues { $0.compactMapValues { $0.encode() } } }
      try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try PropertyListSerialization.data(fromPropertyList: p, format: .binary, options: 0).write(to: file, options: .atomic) } } }

public protocol BackingData<Model> { associatedtype Model: PersistentModel
  init(for modelType: Model.Type)
  var persistentModelID: PersistentIdentifier? { get set }
  func getValue<Value: Decodable>(forKey: KeyPath<Model, Value>) -> Value
  func setValue<Value: Encodable>(forKey: KeyPath<Model, Value>, to newValue: Value) }
private let okNamesLock = NSLock()
private var okNames: [ObjectIdentifier: (names: [AnyKeyPath: String], values: [String: Any])] = [:]
func okProperties<M: PersistentModel>(_ m: M.Type) -> (names: [AnyKeyPath: String], values: [String: Any]) {
  okNamesLock.lock(); let had = okNames[ObjectIdentifier(m)]; okNamesLock.unlock(); if let had { return had }
  var n: [AnyKeyPath: String] = [:], v: [String: Any] = [:]; for p in M.schemaMetadata { n[p.path] = p.name; if let x = p.value { v[p.name] = x } }
  okNamesLock.lock(); okNames[ObjectIdentifier(m)] = (n, v); okNamesLock.unlock(); return (n, v) }
final class OKBacking<Model: PersistentModel>: BackingData { var row: OKRows.Row = [:], persistentModelID: PersistentIdentifier?; weak var context: ModelContext?
  init(for modelType: Model.Type) { persistentModelID = PersistentIdentifier(id: .init(entity: String(describing: Model.self), key: UUID().uuidString)) }
  init(_ key: String, _ row: OKRows.Row) { persistentModelID = PersistentIdentifier(id: .init(entity: String(describing: Model.self), key: key)); self.row = row }
  func getValue<Value: Decodable>(forKey k: KeyPath<Model, Value>) -> Value { let p = okProperties(Model.self), name = p.names[k] ?? "\(k)"
    if let c = row[name] {
      if let v = c.value as? Value { return v }
      if let d = c.data, let v = try? PropertyListDecoder().decode([Value].self, from: d).first { var known = c; known.value = v; row[name] = known; return v } }
    if let v = p.values[name] as? Value { return v }
    if let v = Optional<Any>.none as Any as? Value { return v }
    fatalError("\(Model.self).\(name) has no value") }
  func setValue<Value: Encodable>(forKey k: KeyPath<Model, Value>, to v: Value) { row[okProperties(Model.self).names[k] ?? "\(k)"] = OKCell(v); if let i = persistentModelID { context?.changed(i.id) } } }

// MARK: objects
public protocol PersistentModel: AnyObject, Observable, Hashable, Identifiable {
  init(backingData: any BackingData<Self>)
  var persistentBackingData: any BackingData<Self> { get set }
  static var schemaMetadata: [Schema.PropertyMetadata] { get } }
extension PersistentModel {
  public static func createBackingData<P: PersistentModel>() -> some BackingData<P> { OKBacking<P>(for: P.self) }
  public func getValue<Value: Decodable>(forKey k: KeyPath<Self, Value>) -> Value { persistentBackingData.getValue(forKey: k) }
  public func setValue<Value: Encodable>(forKey k: KeyPath<Self, Value>, to v: Value) { persistentBackingData.setValue(forKey: k, to: v) }
  public var persistentModelID: PersistentIdentifier { persistentBackingData.persistentModelID ?? PersistentIdentifier(id: .init(entity: String(describing: Self.self), key: "\(ObjectIdentifier(self))")) }
  public var id: PersistentIdentifier { persistentModelID }
  public static func == (a: Self, b: Self) -> Bool { a === b || a.persistentModelID == b.persistentModelID }
  public func hash(into h: inout Hasher) { h.combine(persistentModelID) }
  var okRow: OKRows.Row? { (persistentBackingData as? OKBacking<Self>)?.row } }
public struct FetchDescriptor<T: PersistentModel> { public var predicate: Predicate<T>?, sortBy: [SortDescriptor<T>], fetchLimit: Int?, fetchOffset: Int?, includePendingChanges = true, propertiesToFetch: [PartialKeyPath<T>] = [], relationshipKeyPathsForPrefetching: [PartialKeyPath<T>] = []
  public init(predicate: Predicate<T>? = nil, sortBy: [SortDescriptor<T>] = []) { self.predicate = predicate; self.sortBy = sortBy } }

public class ModelContainer: Equatable, @unchecked Sendable { let rows: OKRows
  init(ok url: URL?) { rows = OKRows(url) }
  @MainActor private lazy var main: ModelContext = { let c = ModelContext(self); c.autosaveEnabled = true; return c }()
  @MainActor public var mainContext: ModelContext { main }
  public convenience init(for forTypes: any PersistentModel.Type..., configurations: any DataStoreConfiguration...) throws {
    let c = configurations.first as? ModelConfiguration ?? ModelConfiguration(); self.init(ok: c.isStoredInMemoryOnly ? nil : c.url) }
  public static func == (a: ModelContainer, b: ModelContainer) -> Bool { a === b } }

public class ModelContext: Equatable { public let container: ModelContainer; public var autosaveEnabled = false
  final class Weak { weak var o: AnyObject?; init(_ o: AnyObject) { self.o = o } }
  private var known: [PersistentIdentifier.ID: Weak] = [:], pending: [PersistentIdentifier.ID: any PersistentModel] = [:], gone: Set<PersistentIdentifier.ID> = [], saving = false
  public init(_ container: ModelContainer) { self.container = container }
  public static func == (a: ModelContext, b: ModelContext) -> Bool { a === b }
  public var hasChanges: Bool { !pending.isEmpty || !gone.isEmpty }
  func changed(_ i: PersistentIdentifier.ID) { if pending[i] == nil, let m = known[i]?.o as? any PersistentModel { pending[i] = m }; later() }
  private func later() { guard autosaveEnabled, !saving else { return }; saving = true; DispatchQueue.main.async { [weak self] in self?.saving = false; try? self?.save() } }
  public func insert<T: PersistentModel>(_ m: T) { let i = m.persistentModelID.id; (m.persistentBackingData as? OKBacking<T>)?.context = self; known[i] = Weak(m); gone.remove(i); pending[i] = m; later() }
  public func delete<T: PersistentModel>(_ m: T) { let i = m.persistentModelID.id; pending[i] = nil; gone.insert(i); later() }
  public func save() throws { guard hasChanges else { return }
    try container.rows.save(pending.compactMap { i, m in m.okRow.map { (i, $0) } }, Array(gone)); pending = [:]; gone = [] }
  public func fetch<T: PersistentModel>(_ d: FetchDescriptor<T>) throws -> [T] { let entity = String(describing: T.self); var out: [T] = []
    for (key, row) in container.rows.of(entity) { let i = PersistentIdentifier.ID(entity: entity, key: key); if gone.contains(i) || pending[i] != nil { continue }
      if let m = known[i]?.o as? T { (m.persistentBackingData as? OKBacking<T>)?.row = row; out.append(m); continue }
      let b = OKBacking<T>(key, row), m = T(backingData: b); b.context = self; known[i] = Weak(m); out.append(m) }
    out += pending.values.compactMap { $0 as? T }
    if let p = d.predicate { out = try out.filter { try p.evaluate($0) } }
    if !d.sortBy.isEmpty { out.sort(using: d.sortBy) }
    if let n = d.fetchOffset { out = Array(out.dropFirst(n)) }; if let n = d.fetchLimit, n > 0 { out = Array(out.prefix(n)) }
    return out }
  public func fetchCount<T: PersistentModel>(_ d: FetchDescriptor<T>) throws -> Int { try fetch(d).count } }
