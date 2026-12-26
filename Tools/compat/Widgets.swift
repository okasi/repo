// iOS 17's widgets with App Intents settings, and iOS 18's Control Center widgets.
import SwiftUI
import WidgetKit
import AppIntents

// MARK: widgets the user can configure. iOS 16 can't show that settings page, so they run with the default settings.
public protocol WidgetConfigurationIntent: AppIntent { associatedtype NeverResult where NeverResult == Never }
extension WidgetConfigurationIntent { public func perform() async throws -> NeverResult { throw CancellationError() } }

public struct WidgetRelevance<Configuration> { init(ok: Void) { } }
public struct AppIntentRecommendation<Intent: WidgetConfigurationIntent> {
  let intent: Intent, description: Text
  public init(intent: Intent, description: Text) { self.intent = intent; self.description = description }
  public init(intent: Intent, description: LocalizedStringKey) { self.init(intent: intent, description: Text(description)) }
  public init(intent: Intent, description: some StringProtocol) { self.init(intent: intent, description: Text(description)) }
}
public protocol AppIntentTimelineProvider {
  associatedtype Entry: TimelineEntry
  associatedtype Intent: WidgetConfigurationIntent
  typealias Context = TimelineProviderContext
  func recommendations() -> [AppIntentRecommendation<Intent>]
  func placeholder(in context: Context) -> Entry
  func snapshot(for configuration: Intent, in context: Context) async -> Entry
  func timeline(for configuration: Intent, in context: Context) async -> Timeline<Entry>
  func relevance() async -> WidgetRelevance<Intent>
}
extension AppIntentTimelineProvider {
  public func relevance() async -> WidgetRelevance<Intent> { WidgetRelevance(ok: ()) }
  public func recommendations() -> [AppIntentRecommendation<Intent>] { [] }
}
extension TimelineProvider { public func relevance() async -> WidgetRelevance<Void> { WidgetRelevance(ok: ()) } }
struct OKTimeline<P: AppIntentTimelineProvider>: TimelineProvider {
  let p: P
  func placeholder(in context: Context) -> P.Entry { p.placeholder(in: context) }
  func getSnapshot(in context: Context, completion: @escaping (P.Entry) -> Void) { Task { completion(await p.snapshot(for: P.Intent.okFilled(), in: context)) } }
  func getTimeline(in context: Context, completion: @escaping (Timeline<P.Entry>) -> Void) { Task { completion(await p.timeline(for: P.Intent.okFilled(), in: context)) } }
}
@MainActor @preconcurrency public struct AppIntentConfiguration<Intent: WidgetConfigurationIntent, Content: View>: WidgetConfiguration {
  let plain: StaticConfiguration<Content>
  public init<P: AppIntentTimelineProvider>(kind: String, intent: Intent.Type = Intent.self, provider: P, @ViewBuilder content: @escaping (P.Entry) -> Content) where Intent == P.Intent {
    OKWidgetKind.made = kind
    plain = StaticConfiguration(kind: kind, provider: OKTimeline(p: provider), content: { OKWidgetKind.drawn = kind; return content($0) })
  }
  public var body: some WidgetConfiguration { plain }
}

// MARK: margins. iOS 17 keeps a widget's content away from its edges unless the widget says otherwise.
/// Views can't see which widget they are in, and it says so about its configuration. So this remembers the widget last set up, and the one being drawn.
enum OKWidgetKind { static var made: String?, drawn: String?, flush = Set<String>()
  static func margin(_ f: WidgetFamily) -> CGFloat { switch f { case .systemSmall, .systemMedium, .systemLarge, .systemExtraLarge: return 16; default: return 0 } } }
extension StaticConfiguration {
  @_silgen_name("$s9WidgetKit19StaticConfigurationV4kind8provider7contentACyxGSS_qd__x5EntryQyd__ctcAA16TimelineProviderRd__lufC")
  static func okSystem<P: TimelineProvider>(kind: __owned String, provider: __owned P, content: __owned @escaping (P.Entry) -> Content) -> StaticConfiguration<Content>
  @MainActor @preconcurrency public init<P: TimelineProvider>(kind: String, provider: P, @ViewBuilder content: @escaping (P.Entry) -> Content) {
    OKWidgetKind.made = kind
    self = Self.okSystem(kind: kind, provider: provider, content: { OKWidgetKind.drawn = kind; return content($0) })
  }
}

public enum ActivityFamily: Int, Equatable, Codable, CustomStringConvertible { case small, medium; public var description: String { self == .small ? "small" : "medium" } }
struct OKActivityFamily: EnvironmentKey { static let defaultValue = ActivityFamily.medium }
extension EnvironmentValues { public var activityFamily: ActivityFamily { get { self[OKActivityFamily.self] } set { self[OKActivityFamily.self] = newValue } } }
extension WidgetConfiguration {
  @MainActor @preconcurrency public func supplementalActivityFamilies(_ families: [ActivityFamily]) -> some WidgetConfiguration { self }
  @MainActor @preconcurrency public func _contentMarginsDisabled() -> some WidgetConfiguration { if let k = OKWidgetKind.made { OKWidgetKind.flush.insert(k) }; return self }
}
extension View {
  nonisolated public func containerBackground<S: ShapeStyle>(_ style: S, for container: ContainerBackgroundPlacement) -> some View {
    containerBackground(for: container, alignment: .center) { Rectangle().fill(style) } }
}

// MARK: buttons that run an App Intent. iOS 16's widgets have no buttons: there a tap opens the app.
extension Button {
  @preconcurrency nonisolated public init<I: AppIntent>(intent: I, @ViewBuilder label: () -> Label) { self.init(action: { Task { _ = try? await intent.perform() } }, label: label) }
}

// MARK: Control Center widgets. iOS 16 has no place for them, so they are left out of the bundle.
@MainActor @preconcurrency public protocol ControlWidgetTemplate { associatedtype Body: ControlWidgetTemplate; var body: Body { get } }
@MainActor @preconcurrency public protocol ControlWidgetConfiguration { associatedtype Body: ControlWidgetConfiguration; var body: Body { get } }
@MainActor @preconcurrency public protocol ControlWidget { init(); associatedtype Body: ControlWidgetConfiguration; var body: Body { get } }
public struct OKNoControl: ControlWidgetTemplate, ControlWidgetConfiguration { public var body: OKNoControl { self } }
nonisolated public struct _ControlWidgetAdaptor<Base: ControlWidget>: Widget {
  public init() { }
  public init(_ base: Base) { }
  public var body: some WidgetConfiguration { EmptyWidgetConfiguration() }
}
@MainActor @preconcurrency public struct ControlWidgetButtonDefaultActionLabel: View { public var body: some View { EmptyView() } }
@MainActor @preconcurrency public struct ControlWidgetButton<Label: View, ActionLabel: View, Action>: ControlWidgetTemplate {
  public init(action: Action, @ViewBuilder label: @escaping () -> Label) where ActionLabel == ControlWidgetButtonDefaultActionLabel, Action: AppIntent { }
  public var body: some ControlWidgetTemplate { OKNoControl() }
}
@MainActor @preconcurrency public struct StaticControlConfiguration<Content: ControlWidgetTemplate>: ControlWidgetConfiguration {
  public init(kind: String, content: @escaping () -> Content) { }
  public var body: some ControlWidgetConfiguration { OKNoControl() }
}
extension ControlWidgetConfiguration { public func displayName(_ name: LocalizedStringResource) -> some ControlWidgetConfiguration { self } }
public final class ControlCenter {
    public static let shared = ControlCenter()
    @_silgen_name("$s9WidgetKit13ControlCenterC14reloadControls6ofKindySS_tFTj") public func okReload(ofKind kind: String) {}
    @_silgen_name("$s9WidgetKit13ControlCenterC15currentControlsSayAA0C4InfoVGyYaKFTj") public func okCurrent() async throws -> [ControlInfo] { [] }
}
