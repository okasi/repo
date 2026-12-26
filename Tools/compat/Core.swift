// Swift runtime: specialised [AnyObject] helpers -> the generic ones iOS 16 exports.
extension Array {
  @_silgen_name("okg0") mutating func g_mu()
  @_silgen_name("okg2") mutating func g_ap(_ a: Int, _ e: __owned Element)
}
extension Array where Element == AnyObject {
  @_silgen_name("$sSa034_makeUniqueAndReserveCapacityIfNotB0yyFyXl_Ts5") public mutating func s_mu() { g_mu() }
  @_silgen_name("$sSa16_createNewBuffer14bufferIsUnique15minimumCapacity13growForAppendySb_SiSbtFyXl_Ts5") public mutating func s_cnb(_ a: Bool, _ b: Int, _ c: Bool) { reserveCapacity(c ? Swift.max(b, 2 * capacity) : b) }
  @_silgen_name("$sSa37_appendElementAssumeUniqueAndCapacity_03newB0ySi_xntFyXl_Ts5") public mutating func s_ap(_ a: Int, _ e: __owned AnyObject) { g_ap(a, e) }
}
extension ContiguousArray {
  @_silgen_name("okg3") mutating func g_mu()
  @_silgen_name("okg4") mutating func g_rc(_ a: Int)
  @_silgen_name("okg5") mutating func g_ap(_ a: Int, _ e: __owned Element)
}
extension ContiguousArray where Element == AnyObject {
  @_silgen_name("$ss15ContiguousArrayV034_makeUniqueAndReserveCapacityIfNotD0yyFyXl_Ts5") public mutating func s_mu() { g_mu() }
  @_silgen_name("$ss15ContiguousArrayV36_reserveCapacityAssumingUniqueBuffer8oldCountySi_tFyXl_Ts5") public mutating func s_rc(_ a: Int) { g_rc(a) }
  @_silgen_name("$ss15ContiguousArrayV37_appendElementAssumeUniqueAndCapacity_03newD0ySi_xntFyXl_Ts5") public mutating func s_ap(_ a: Int, _ e: __owned AnyObject) { g_ap(a, e) }
  @_silgen_name("$ss15ContiguousArrayV12_endMutationyyFyXl_Ts5") public mutating func s_end() { }
  @_silgen_name("$ss15ContiguousArrayV15reserveCapacityyySiFyXl_Ts5") public mutating func s_res(_ n: Int) { reserveCapacity(n) }
  @_silgen_name("$ss15ContiguousArrayV20_reserveCapacityImpl07minimumD013growForAppendySi_SbtFyXl_Ts5") public mutating func s_ri(_ n: Int, _ c: Bool) { reserveCapacity(c && n > capacity ? Swift.max(n, 2 * capacity) : n) }
}
// Same one-word layout as the stdlib's internal buffers; raw pointer so nothing here retains.
@frozen public struct OKBuf<T> { var p: UnsafeRawPointer
  @_silgen_name("okg7") func g_el(_ i: Int) -> AnyObject
}
@frozen public struct OKCBuf<T> { var p: UnsafeRawPointer
}
extension OKBuf where T == AnyObject {
  @_silgen_name("$ss12_ArrayBufferV19_getElementSlowPathyyXlSiFyXl_Ts5") public func s_el(_ i: Int) -> AnyObject { g_el(i) }
  // Fills a buffer; returns the iterator past what was copied, which takes over self.
  @_silgen_name("$ss12_ArrayBufferV13_copyContents12initializings16IndexingIteratorVyAByxGG_SitSryxG_tFyXl_Ts5") public __consuming func s_copy(_ b: UnsafeMutableBufferPointer<AnyObject>) -> (OKBuf<AnyObject>, Int, Int) {
    let n = withUnsafePointer(to: p) { UnsafeRawPointer($0).assumingMemoryBound(to: [AnyObject].self).pointee.withUnsafeBufferPointer { a -> Int in
      let n = Swift.min(a.count, b.count); if n > 0 { b.baseAddress!.initialize(from: a.baseAddress!, count: n) }; return n } }
    return (self, n, n) }
  @_silgen_name("$ss12_ArrayBufferV20_consumeAndCreateNew14bufferIsUnique15minimumCapacity13growForAppendAByxGSb_SiSbtFyXl_Ts5") public func s_c(_ a: Bool, _ b: Int, _ c: Bool) -> OKBuf<AnyObject> { .init(p: okGrow([AnyObject].self, p, b, c)) }
}
extension OKCBuf where T == AnyObject {
  @_silgen_name("$ss22_ContiguousArrayBufferV20_consumeAndCreateNew14bufferIsUnique15minimumCapacity13growForAppendAByxGSb_SiSbtFyXl_Ts5") public func s_c(_ a: Bool, _ b: Int, _ c: Bool) -> OKCBuf<AnyObject> { .init(p: okGrow(ContiguousArray<AnyObject>.self, p, b, c)) }
}

// Takes ownership of the buffer in p, returns an owned buffer with room for n elements.
func okGrow<A: RangeReplaceableCollection>(_ t: A.Type, _ p: UnsafeRawPointer, _ n: Int, _ grow: Bool) -> UnsafeRawPointer {
  var q = p
  var a = withUnsafeMutablePointer(to: &q) { UnsafeMutableRawPointer($0).assumingMemoryBound(to: A.self).move() }
  a.reserveCapacity(grow ? Swift.max(n, 2 * a.count) : n)
  withUnsafeMutablePointer(to: &q) { UnsafeMutableRawPointer($0).assumingMemoryBound(to: A.self).initialize(to: a) }
  return q }

@_silgen_name("ok_heap_array") func okHeapArray<T>(_ a: [T]) -> [T] { a.withUnsafeBufferPointer { b in [T](unsafeUninitializedCapacity: b.count) { to, n in _ = to.initialize(from: b); n = b.count } } }
