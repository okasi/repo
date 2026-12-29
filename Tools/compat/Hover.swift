// iOS 17's pointer effects and shapes, which mean nothing without a pointer, and small UIKit and SwiftUI additions browsers use.
import SwiftUI
import UIKit
import WidgetKit
import Intents

// MARK: UIKit's hover effects
public protocol UIHoverEffect { }
public struct UIHoverLiftEffect: UIHoverEffect { public init() { } }
public struct UIHoverHighlightEffect: UIHoverEffect { public init() { } }
public struct UIHoverAutomaticEffect: UIHoverEffect { public init() { } }
extension UIHoverEffect where Self == UIHoverLiftEffect { public static var lift: UIHoverLiftEffect { .init() } }
extension UIHoverEffect where Self == UIHoverHighlightEffect { public static var highlight: UIHoverHighlightEffect { .init() } }
extension UIHoverEffect where Self == UIHoverAutomaticEffect { public static var automatic: UIHoverAutomaticEffect { .init() } }
public struct UIShape {
  public static var circle: UIShape { .init() }
  public static var capsule: UIShape { .init() }
  public static var rect: UIShape { .init() }
  public static func rect(cornerRadius: CGFloat, cornerCurve: UICornerCurve = .automatic, maskedCorners: UIRectCorner = .allCorners) -> UIShape { .init() }
  public func inset(by: UIEdgeInsets) -> UIShape { self }
  public func inset(by: CGFloat) -> UIShape { self } }
@_silgen_name("ok_hover_style") func okHoverStyle() -> Unmanaged<UIHoverStyle>
extension UIHoverStyle {
  // An allocating initialiser: the class is ours, but not known to Swift as such.
  @_silgen_name("$sSo12UIHoverStyleC5UIKitE6effect5shapeABx_AC7UIShapeVSgtcAC0A6EffectRzlufC")
  public static func okInit<E: UIHoverEffect>(_ effect: __owned E, _ shape: __owned UIShape?) -> UIHoverStyle { okHoverStyle().takeRetainedValue() } }

// MARK: other UIKit
extension UIListContentConfiguration.ImageProperties {   // iOS 16 has these under private names
  @_silgen_name("$s5UIKit26UIListContentConfigurationV15ImagePropertiesV12_strokeColorSo7UIColorCSgvs") mutating func okStrokeColor(_ c: __owned UIColor?)
  @_silgen_name("$s5UIKit26UIListContentConfigurationV15ImagePropertiesV12_strokeWidth12CoreGraphics7CGFloatVvs") mutating func okStrokeWidth(_ w: CGFloat)
  public var strokeColor: UIColor? { get { nil } set { okStrokeColor(newValue) } }
  public var strokeWidth: CGFloat { get { 0 } set { okStrokeWidth(newValue) } } }
@_silgen_name("ok_register_action") func okRegisterAction(_ o: AnyObject, _ names: NSArray, _ target: AnyObject, _ action: Selector) -> Unmanaged<AnyObject>
extension UIViewController {
  public func registerForTraitChanges(_ t: [any UITraitDefinition.Type], action: Selector) -> any UITraitChangeRegistration {
    unsafeBitCast(okRegisterAction(self, okNames(t), self, action).takeUnretainedValue(), to: (any UITraitChangeRegistration).self) } }
extension UIView {
  public func registerForTraitChanges(_ t: [any UITraitDefinition.Type], action: Selector) -> any UITraitChangeRegistration {
    unsafeBitCast(okRegisterAction(self, okNames(t), self, action).takeUnretainedValue(), to: (any UITraitChangeRegistration).self) } }

// MARK: SwiftUI and widgets
public struct LiftHoverEffect: CustomHoverEffect { }
extension CustomHoverEffect where Self == LiftHoverEffect { public static var lift: LiftHoverEffect { .init() } }
extension ContentUnavailableView where Label == SwiftUI.Label<Text, Image>, Description == Text?, Actions == EmptyView {
  public init(_ title: LocalizedStringKey, systemImage name: String, description: Text? = nil) { self.init(label: { SwiftUI.Label(title, systemImage: name) }, description: { description }, actions: { EmptyView() }) } }
@MainActor @preconcurrency public struct EmptyControlWidgetConfiguration: ControlWidgetConfiguration { public init() { }; public var body: some ControlWidgetConfiguration { OKNoControl() } }
extension WidgetConfiguration { @MainActor @preconcurrency public func _containerBackgroundRemovable(_ removable: Bool) -> some WidgetConfiguration { self } }
extension IntentTimelineProvider { public func relevance() async -> WidgetRelevance<Intent> { WidgetRelevance(ok: ()) } }
