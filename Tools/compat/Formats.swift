// iOS 17/18 additions to Foundation.
import Foundation

public protocol DiscreteFormatStyle<FormatInput, FormatOutput>: FormatStyle {
  func discreteInput(before input: FormatInput) -> FormatInput?
  func discreteInput(after input: FormatInput) -> FormatInput?
  func input(before input: FormatInput) -> FormatInput?
  func input(after input: FormatInput) -> FormatInput? }
extension DiscreteFormatStyle { public func input(before i: FormatInput) -> FormatInput? { nil }; public func input(after i: FormatInput) -> FormatInput? { nil } }
extension DiscreteFormatStyle where FormatInput == Date {
  public func input(before i: Date) -> Date? { Date(timeIntervalSinceReferenceDate: i.timeIntervalSinceReferenceDate.nextDown) }
  public func input(after i: Date) -> Date? { Date(timeIntervalSinceReferenceDate: i.timeIntervalSinceReferenceDate.nextUp) } }
extension Date.FormatStyle: DiscreteFormatStyle {
  public func discreteInput(before i: Date) -> Date? { Date(timeIntervalSinceReferenceDate: i.timeIntervalSinceReferenceDate.rounded(.down) - 0.001) }
  public func discreteInput(after i: Date) -> Date? { Date(timeIntervalSinceReferenceDate: i.timeIntervalSinceReferenceDate.rounded(.down) + 1) }
  public struct OKAs_Attributed: FormatStyle, Sendable { var base: Date.FormatStyle; public func format(_ d: Date) -> AttributedString { base.attributed.format(d) }; public func locale(_ l: Locale) -> Self { .init(base: base.locale(l)) } }
  public var attributedStyle: OKAs_Attributed { .init(base: self) } }
extension Date {
  /// How a date looks from another: "in 5 minutes", "yesterday".
  public struct OKAs_AnchoredRelativeFormatStyle: Codable, Hashable, Sendable { public var anchor: Date; var style: Date.RelativeFormatStyle
    public init(anchor: Date, presentation: Date.RelativeFormatStyle.Presentation = .numeric, unitsStyle: Date.RelativeFormatStyle.UnitsStyle = .wide, locale: Locale = .autoupdatingCurrent, calendar: Calendar = .autoupdatingCurrent, capitalizationContext: FormatStyleCapitalizationContext = .unknown) {
      self.anchor = anchor; style = .init(presentation: presentation, unitsStyle: unitsStyle, locale: locale, calendar: calendar, capitalizationContext: capitalizationContext) }
    public init(anchor: Date, allowedFields: Set<Date.ComponentsFormatStyle.Field>, presentation: Date.RelativeFormatStyle.Presentation = .numeric, unitsStyle: Date.RelativeFormatStyle.UnitsStyle = .wide, locale: Locale = .autoupdatingCurrent, calendar: Calendar = .autoupdatingCurrent, capitalizationContext: FormatStyleCapitalizationContext = .unknown) {
      self.init(anchor: anchor, presentation: presentation, unitsStyle: unitsStyle, locale: locale, calendar: calendar, capitalizationContext: capitalizationContext) }
    // iOS 16's style only speaks about now, so the distance is laid out from there.
    public func format(_ i: Date) -> String { style.format(Date().addingTimeInterval(anchor.timeIntervalSince(i) + (anchor > i ? 0.5 : -0.5))) }
    public func locale(_ l: Locale) -> Self { var s = self; s.style = style.locale(l); return s }
    func step(_ i: Date) -> TimeInterval { let d = abs(anchor.timeIntervalSince(i)); return d < 60 ? 1 : d < 3600 ? 60 : 3600 }
    public func discreteInput(before i: Date) -> Date? { i.addingTimeInterval(-step(i)) }
    public func discreteInput(after i: Date) -> Date? { i.addingTimeInterval(step(i)) } } }
extension Date.OKAs_AnchoredRelativeFormatStyle: DiscreteFormatStyle { }
extension Duration.UnitsFormatStyle: DiscreteFormatStyle {
  public func discreteInput(before i: Duration) -> Duration? { .seconds(i.components.seconds) - .milliseconds(1) }; public func input(before i: Duration) -> Duration? { i - .nanoseconds(1) }; public func input(after i: Duration) -> Duration? { i + .nanoseconds(1) }; public func discreteInput(after i: Duration) -> Duration? { .seconds(i.components.seconds + 1) } }
extension FloatingPointFormatStyle.Currency { public func notation(_ n: NumberFormatStyleConfiguration.Notation) -> Self { self } }
/// iOS 17 made UUID Comparable; see build.py.
public struct OKAs_CGSize: Hashable { let width, height: CGFloat }
public struct OKAs_CGPoint: Hashable { let x, y: CGFloat }
public struct OKAs_UUID: Comparable { let id: UUID; public static func < (a: Self, b: Self) -> Bool { withUnsafeBytes(of: a.id.uuid) { x in withUnsafeBytes(of: b.id.uuid) { y in memcmp(x.baseAddress!, y.baseAddress!, 16) < 0 } } } }

extension AttributedString.CharacterView {
  public func _index(_ i: AttributedString.Index, offsetBy n: Int, limitedBy l: AttributedString.Index) -> AttributedString.Index? { okMove(self, i, n, l) }
  public func _distance(from a: AttributedString.Index, to b: AttributedString.Index) -> Int { okDistance(self, a, b) } }
extension AttributedString.UnicodeScalarView {
  public func _index(_ i: AttributedString.Index, offsetBy n: Int, limitedBy l: AttributedString.Index) -> AttributedString.Index? { okMove(self, i, n, l) }
  public func _distance(from a: AttributedString.Index, to b: AttributedString.Index) -> Int { okDistance(self, a, b) } }
func okMove<C: BidirectionalCollection>(_ c: C, _ i: C.Index, _ n: Int, _ l: C.Index) -> C.Index? { var i = i; for _ in 0..<abs(n) { if i == l { return nil }; if n > 0 { c.formIndex(after: &i) } else { c.formIndex(before: &i) } }; return i }
func okDistance<C: BidirectionalCollection>(_ c: C, _ a: C.Index, _ b: C.Index) -> Int { var n = 0, i = Swift.min(a, b); let e = Swift.max(a, b); while i < e { n += 1; c.formIndex(after: &i) }; return a <= b ? n : -n }

/// Decodes with a configuration by handing it to a wrapper through the decoder's userInfo.
struct OKConfigured<T: DecodableWithConfiguration>: Decodable { let value: T; init(from d: Decoder) throws { value = try T(from: d, configuration: d.userInfo[CodingUserInfoKey(rawValue: "OKConfiguration")!] as! T.DecodingConfiguration) } }
extension JSONDecoder { @_silgen_name("$s10Foundation11JSONDecoderC6decode_4from13configurationxxm_AA4DataV21DecodingConfigurationQztKAA013DecodableWithH0RzlFTj")
  public func okDecode<T: DecodableWithConfiguration>(_ t: T.Type, from d: Data, configuration c: T.DecodingConfiguration) throws -> T { let k = CodingUserInfoKey(rawValue: "OKConfiguration")!, old = userInfo[k]; userInfo[k] = c; defer { userInfo[k] = old }; return try decode(OKConfigured<T>.self, from: d).value } }

// MARK: attributes of a text's first line break, see newapi.m
extension AttributedSubstring {
  @_silgen_name("ok_set_attributes_real") mutating func okReal(_ a: AttributeContainer)
  @_silgen_name("ok_set_attributes") mutating func okSet(_ a: AttributeContainer) {
    let from = startIndex, to = endIndex; var rest: AttributeContainer?, next = to
    do { let all = base; if from == all.startIndex, to < all.endIndex, unicodeScalars.count == 1, unicodeScalars.first == "\n" {
      next = all.unicodeScalars.index(after: to); rest = all.runs[to].attributes } }
    guard let rest else { okReal(a); return }
    // Two characters at once are fine, so are the second one's own attributes after that.
    okReach(from, next); okReal(a); okReach(to, next); okReal(rest); okReach(from, to) }
  /// A piece is its text, where it starts and where it ends.
  mutating func okReach(_ from: AttributedString.Index, _ to: AttributedString.Index) {
    withUnsafeMutableBytes(of: &self) { $0.storeBytes(of: from, toByteOffset: 8, as: AttributedString.Index.self); $0.storeBytes(of: to, toByteOffset: 16, as: AttributedString.Index.self) } }
}
extension Duration {
  /// iOS 16 puts the sign on every part of a negative time: "-9:-54". The time left in a player is one.
  public func OKAs_formatted<S: FormatStyle>(_ style: S) -> S.FormatOutput where S.FormatInput == Duration {
    guard self < .zero, style is Duration.TimeFormatStyle, let s = style.format(.zero - self) as? String else { return style.format(self) }
    return (s.contains { $0.isNumber && $0.wholeNumberValue != 0 } ? "-" + s : s) as! S.FormatOutput } }
