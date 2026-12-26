// iOS 17's SwiftUI maps, drawn by an MKMapView.
import SwiftUI
import MapKit
import _MapKit_SwiftUI

// MARK: what goes on a map
struct OKMapItem { enum Kind { case view(AnyView, UnitPoint, String), line(MKPolyline), me(AnyView?) }
  var kind: Kind, at = CLLocationCoordinate2D(), tag: AnyHashable? = nil, color: UIColor? = nil, style = StrokeStyle(lineWidth: 3) }
@preconcurrency @MainActor public protocol MapContent { associatedtype Body: MapContent; @MainActor var body: Body { get }; @MainActor var okItems: Any { get } }
extension MapContent { public var okItems: Any { body.okItems }; var items: [OKMapItem] { okItems as? [OKMapItem] ?? [] } }
extension MapContent where Body == Never { public var body: Never { fatalError() } }
extension Never: MapContent { }
extension Optional: MapContent where Wrapped: MapContent { public typealias Body = Never; public var okItems: Any { self?.okItems ?? [OKMapItem]() } }
/// SwiftUI's own ForEach, with content that isn't a view: this has the content's layout and is one.
struct OKAsView<C>: View { let c: C; var body: some View { EmptyView() } }
extension ForEach: MapContent where Content: MapContent { public var okItems: Any { data.flatMap { content($0).items } } }
extension ForEach where Content: MapContent { @MainActor public init(_ data: Data, content: @escaping (Data.Element) -> Content) where ID == Data.Element.ID, Data.Element: Identifiable {
  self = unsafeBitCast(ForEach<Data, ID, OKAsView<Content>>(data) { OKAsView(c: content($0)) }, to: ForEach<Data, ID, Content>.self) } }
@frozen public struct TupleMapContent<T>: MapContent { public typealias Body = Never; public var value: T
  public var okItems: Any { if let m = value as? any MapContent { return m.okItems }; return Mirror(reflecting: value).children.flatMap { ($0.value as? any MapContent)?.items ?? [] } } }
struct OKMapChange<C: MapContent>: MapContent { typealias Body = Never; let c: C, f: (inout OKMapItem) -> (); var okItems: Any { c.items.map { var i = $0; f(&i); return i } } }
@MainActor func okColor<S: ShapeStyle>(_ s: S) -> UIColor { (s as? Color).map { UIColor($0) } ?? .tintColor }
extension MapContent {
  public func tag<V: Hashable>(_ v: V) -> some MapContent { OKMapChange(c: self) { $0.tag = AnyHashable(v) } }
  public func stroke<S: ShapeStyle>(_ s: S, style: StrokeStyle) -> some MapContent { let k = okColor(s); return OKMapChange(c: self) { $0.color = k; $0.style = style } } }
public struct MapPolyline: MapContent { public typealias Body = Never; let line: MKPolyline; public init(_ l: MKPolyline) { line = l }; public var okItems: Any { [OKMapItem(kind: .line(line))] } }
public struct Annotation<Label: View, Content: View>: MapContent { public typealias Body = Never; let at: CLLocationCoordinate2D, anchor: UnitPoint, content: Content, label: Label, title: String
  public init<S: StringProtocol>(_ title: S, coordinate: CLLocationCoordinate2D, anchor: UnitPoint = .center, @ViewBuilder content: () -> Content) where Label == Text { at = coordinate; self.anchor = anchor; self.content = content(); label = Text(title); self.title = String(title) }
  public var okItems: Any { [OKMapItem(kind: .view(AnyView(VStack(spacing: 2) { content; label.font(.caption2) }), anchor, title), at: at)] } }
public struct UserAnnotation<Content: View>: MapContent { public typealias Body = Never; let content: () -> Content; public init(anchor: UnitPoint = .center, @ViewBuilder content: @escaping () -> Content) { self.content = content }
  public var okItems: Any { [OKMapItem(kind: .me(Content.self == EmptyView.self ? nil : AnyView(content())))] } }

// MARK: where a map looks, and how
public struct MapCamera: Equatable { public var centerCoordinate: CLLocationCoordinate2D, distance: Double, heading: Double, pitch: Double
  init(_ c: MKMapCamera) { centerCoordinate = c.centerCoordinate; distance = c.centerCoordinateDistance; heading = c.heading; pitch = Double(c.pitch) }
  public static func == (a: MapCamera, b: MapCamera) -> Bool { a.centerCoordinate.latitude == b.centerCoordinate.latitude && a.centerCoordinate.longitude == b.centerCoordinate.longitude && a.distance == b.distance && a.heading == b.heading && a.pitch == b.pitch } }
public struct MapCameraBounds { }
public struct MapCameraPosition: Equatable { indirect enum Kind { case automatic, region(MKCoordinateRegion), user(MapCameraPosition) }
  var kind: Kind; public var positionedByUser = false
  public static var automatic: MapCameraPosition { .init(kind: .automatic) }; public static func region(_ r: MKCoordinateRegion) -> MapCameraPosition { .init(kind: .region(r)) }
  public static func userLocation(followsHeading: Bool = false, fallback: MapCameraPosition) -> MapCameraPosition { .init(kind: .user(fallback)) }
  public var region: MKCoordinateRegion? { if case .region(let r) = kind { return r }; return nil }; public var followsUserLocation: Bool { if case .user = kind { return true }; return false }
  public static func == (a: MapCameraPosition, b: MapCameraPosition) -> Bool { guard a.positionedByUser == b.positionedByUser else { return false }
    switch (a.kind, b.kind) { case (.automatic, .automatic): return true; case (.user(let x), .user(let y)): return x == y; case (.region(let x), .region(let y)): return okSame(x, y); default: return false } } }
public struct MapCameraUpdateContext { public let camera: MapCamera, region: MKCoordinateRegion, rect: MKMapRect }
public struct MapCameraUpdateFrequency { let always: Bool; public static var onEnd: MapCameraUpdateFrequency { .init(always: false) }; public static var continuous: MapCameraUpdateFrequency { .init(always: true) } }
public struct PointOfInterestCategories { let none: Bool; public static var all: PointOfInterestCategories { .init(none: false) }; public static var excludingAll: PointOfInterestCategories { .init(none: true) } }
public struct MapStyle { let muted: Bool, places: PointOfInterestCategories, traffic: Bool
  public struct Elevation { public static var automatic: Elevation { .init() } }
  public struct StandardEmphasis { let muted: Bool; public static var automatic: StandardEmphasis { .init(muted: false) }; public static var muted: StandardEmphasis { .init(muted: true) } }
  public static func standard(elevation: Elevation = .automatic, emphasis: StandardEmphasis = .automatic, pointsOfInterest: PointOfInterestCategories = .all, showsTraffic: Bool = false) -> MapStyle { .init(muted: emphasis.muted, places: pointsOfInterest, traffic: showsTraffic) } }
extension MapInteractionModes { public static var rotate: MapInteractionModes { .init(rawValue: 1 << 2) } }
struct OKMapWatch { let always: Bool, f: (MapCameraUpdateContext) -> () }
struct OKMapWatchKey: EnvironmentKey { static var defaultValue: [OKMapWatch] { [] } }
struct OKMapStyleKey: EnvironmentKey { static var defaultValue: MapStyle { .standard() } }
extension EnvironmentValues { var okMapWatch: [OKMapWatch] { get { self[OKMapWatchKey.self] } set { self[OKMapWatchKey.self] = newValue } }; var okMapStyle: MapStyle { get { self[OKMapStyleKey.self] } set { self[OKMapStyleKey.self] = newValue } } }
extension View {
  public func onMapCameraChange(frequency: MapCameraUpdateFrequency = .onEnd, _ action: @escaping (MapCameraUpdateContext) -> ()) -> some View { transformEnvironment(\.okMapWatch) { $0.append(OKMapWatch(always: frequency.always, f: action)) } }
  public func mapStyle(_ s: MapStyle) -> some View { environment(\.okMapStyle, s) } }

// MARK: the map
@MainActor public struct MapContentView<SelectionValue: Hashable, Content: MapContent>: View { let position: Binding<MapCameraPosition>, modes: MapInteractionModes, selection: Binding<SelectionValue?>, content: Content; var first = false   // only where it starts, then it is the user's
  public var body: some View { OKMapView(position: position, modes: modes, select: { selection.wrappedValue = $0?.base as? SelectionValue }, selected: selection.wrappedValue.map { AnyHashable($0) }, items: content.items, first: first) } }
extension Map { @MainActor public init<V: Hashable, C: MapContent>(position: Binding<MapCameraPosition>, bounds: MapCameraBounds? = nil, interactionModes: MapInteractionModes = .all, selection: Binding<V?>, scope: Namespace.ID? = nil, content: () -> C) where Content == MapContentView<V, C> {
  self = unsafeBitCast(MapContentView(position: position, modes: interactionModes, selection: selection, content: content()), to: Map<Content>.self) } }   // iOS 16's Map is just the view it shows
final class OKPin: NSObject, MKAnnotation { @objc dynamic var coordinate: CLLocationCoordinate2D; var item: OKMapItem; init(_ i: OKMapItem) { item = i; coordinate = i.at } }
final class OKPinView: MKAnnotationView { var host: UIHostingController<AnyView>?
  func show(_ v: AnyView, _ anchor: UnitPoint) { if let host { host.rootView = v } else { let h = UIHostingController(rootView: v); h.view.backgroundColor = .clear; host = h; addSubview(h.view); h.view.isUserInteractionEnabled = false }
    let s = host!.sizeThatFits(in: CGSize(width: 1000, height: 1000)); bounds.size = s; host!.view.frame = bounds; centerOffset = CGPoint(x: (0.5 - anchor.x) * s.width, y: (0.5 - anchor.y) * s.height) } }
struct OKMapView: UIViewRepresentable { @Binding var position: MapCameraPosition; let modes: MapInteractionModes, select: (AnyHashable?) -> (), selected: AnyHashable?, items: [OKMapItem], first: Bool
  @Environment(\.okMapWatch) var watch; @Environment(\.okMapStyle) var style
  final class C: NSObject, MKMapViewDelegate { var now: OKMapView, shown: MapCameraPosition?, pins: [OKPin] = [], lines: [(MKPolyline, OKMapItem)] = [], me: AnyView?, busy = false; init(_ v: OKMapView) { now = v }
    func mapView(_ m: MKMapView, viewFor a: MKAnnotation) -> MKAnnotationView? {
      if a is MKUserLocation { guard let me else { return nil }; let v = OKPinView(annotation: a, reuseIdentifier: nil); v.show(me, .center); return v }
      guard let p = a as? OKPin, case .view(let view, let anchor, let title) = p.item.kind else { return nil }
      let v = OKPinView(annotation: a, reuseIdentifier: nil); v.show(view, anchor); v.accessibilityLabel = title; return v }
    func mapView(_ m: MKMapView, rendererFor o: MKOverlay) -> MKOverlayRenderer { guard let l = lines.first(where: { $0.0 === o }) else { return MKOverlayRenderer(overlay: o) }
      let r = MKPolylineRenderer(polyline: l.0), s = l.1.style; r.strokeColor = l.1.color ?? m.tintColor; r.lineWidth = s.lineWidth; r.lineCap = s.lineCap; r.lineJoin = s.lineJoin; if !s.dash.isEmpty { r.lineDashPattern = s.dash.map { NSNumber(value: Double($0)) } }; return r }
    func mapView(_ m: MKMapView, didSelect v: MKAnnotationView) { if !busy { now.select((v.annotation as? OKPin)?.item.tag) } }
    func mapView(_ m: MKMapView, didDeselect v: MKAnnotationView) { if !busy { now.select(nil) } }
    func tell(_ m: MKMapView, end: Bool) { let c = MapCameraUpdateContext(camera: MapCamera(m.camera), region: m.region, rect: m.visibleMapRect), w = now.watch.filter { end || $0.always }; DispatchQueue.main.async { for x in w { x.f(c) } } }
    func mapViewDidChangeVisibleRegion(_ m: MKMapView) { tell(m, end: false) }
    func mapView(_ m: MKMapView, regionDidChangeAnimated: Bool) { tell(m, end: true)
      let user = m.subviews.first?.gestureRecognizers?.contains { [.began, .changed, .ended].contains($0.state) } ?? false
      if user { var p = MapCameraPosition.region(m.region); p.positionedByUser = true; shown = p; DispatchQueue.main.async { self.now.position = p } } } }
  func makeCoordinator() -> C { C(self) }
  func makeUIView(context: Context) -> MKMapView { let m = MKMapView(); m.delegate = context.coordinator; return m }
  func updateUIView(_ m: MKMapView, context: Context) { let c = context.coordinator; c.now = self; c.busy = true; defer { c.busy = false }
    m.isScrollEnabled = modes.contains(.pan); m.isZoomEnabled = modes.contains(.zoom); m.isRotateEnabled = modes.contains(.rotate) || modes == .all; m.isPitchEnabled = modes == .all
    let k = MKStandardMapConfiguration(emphasisStyle: style.muted ? .muted : .default); k.pointOfInterestFilter = style.places.none ? .excludingAll : .includingAll; k.showsTraffic = style.traffic; m.preferredConfiguration = k
    var pins: [OKMapItem] = [], lines: [OKMapItem] = [], user = false
    for i in items { switch i.kind { case .view: pins.append(i); case .line: lines.append(i); case .me(let v): user = true; c.me = v } }
    if m.showsUserLocation != user { m.showsUserLocation = user }
    if pins.count != c.pins.count { m.removeAnnotations(c.pins); c.pins = pins.map(OKPin.init); m.addAnnotations(c.pins) }
    for (p, i) in zip(c.pins, pins) { p.item = i; if !okSame(p.coordinate, i.at) { p.coordinate = i.at }; if case .view(let v, let a, _) = i.kind { (m.view(for: p) as? OKPinView)?.show(v, a) }
      if let t = i.tag { let on = t == selected; if on != m.selectedAnnotations.contains(where: { $0 === p }) { if on { m.selectAnnotation(p, animated: false) } else { m.deselectAnnotation(p, animated: false) } } } }
    let polys = lines.compactMap { i -> (MKPolyline, OKMapItem)? in if case .line(let l) = i.kind { return (l, i) }; return nil }
    if polys.map({ ObjectIdentifier($0.0) }) != c.lines.map({ ObjectIdentifier($0.0) }) { m.removeOverlays(c.lines.map { $0.0 }); c.lines = polys; m.addOverlays(polys.map { $0.0 }) }
    if c.shown != position, !first || c.shown == nil { let first = c.shown == nil; c.shown = position; go(m, position, c, animated: !first && context.transaction.animation != nil) } }
  func go(_ m: MKMapView, _ p: MapCameraPosition, _ c: C, animated: Bool) {
    switch p.kind { case .region(let r): m.setRegion(r, animated: animated); case .user(let f): m.showsUserLocation = true; if m.userLocation.location == nil { go(m, f, c, animated: animated) }; m.setUserTrackingMode(.follow, animated: animated)
    case .automatic: if !c.pins.isEmpty { m.showAnnotations(c.pins, animated: animated) } else if let r = c.lines.first?.0.boundingMapRect { m.setVisibleMapRect(r, edgePadding: UIEdgeInsets(top: 40, left: 40, bottom: 40, right: 40), animated: animated) } } } }
