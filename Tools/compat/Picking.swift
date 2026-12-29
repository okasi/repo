// iOS 17 and 18 additions to picking photos, reading images, Health, web extensions, StoreKit and video editing.
import SwiftUI
import UIKit
import PhotosUI
import HealthKit
import WebKit
import StoreKit
import AVFoundation

// MARK: photo picker styles. iOS 16 has a button that opens the picker. In the inline style the picker's place is known
// only to the app, often without any label, so the button fills it.
public struct PhotosPickerStyle: Hashable, Sendable { let kind: Int
  public static let presentation = PhotosPickerStyle(kind: 0); public static let inline = PhotosPickerStyle(kind: 1); public static let compact = PhotosPickerStyle(kind: 2) }
extension PhotosPickerSelectionBehavior { public static var continuousAndOrdered: PhotosPickerSelectionBehavior { .ordered } }
struct OKPickerButton: ButtonStyle { func makeBody(configuration c: Configuration) -> some View {
  VStack(spacing: 8) { Image(systemName: "photo.on.rectangle.angled").font(.system(size: 34)); Text(verbatim: Bundle(for: UIImagePickerController.self).localizedString(forKey: "Photo Library", value: "Photo Library", table: nil)).font(.headline) }
    .foregroundColor(.accentColor).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle()).opacity(c.isPressed ? 0.5 : 1) } }
extension View {
  @ViewBuilder nonisolated public func photosPickerStyle(_ s: PhotosPickerStyle) -> some View { if s == .presentation { self } else { buttonStyle(OKPickerButton()) } }
  nonisolated public func photosPickerAccessoryVisibility(_ v: Visibility, edges: Edge.Set) -> some View { self }
  nonisolated public func photosPickerDisabledCapabilities(_ c: PHPickerCapabilities) -> some View { self } }

// MARK: images
public struct UIImageReader {
  public struct Configuration: Equatable { public var prefersHighDynamicRange = false, preparesImagesForDisplay = false, preferredThumbnailSize = CGSize.zero, pixelsPerInch = 0.0; public init() { } }
  public static let `default` = UIImageReader(configuration: Configuration()); public let configuration: Configuration
  public init(configuration: Configuration) { self.configuration = configuration }
  func ready(_ i: UIImage?) -> UIImage? { guard let i else { return nil }; let s = configuration.preferredThumbnailSize
    // The image fills the size asked for and keeps its shape.
    if s.width > 0, s.height > 0, i.size.width > 0, i.size.height > 0 { let k = max(s.width / i.size.width, s.height / i.size.height); return k >= 1 ? i : i.preparingThumbnail(of: CGSize(width: i.size.width * k, height: i.size.height * k)) ?? i }
    return configuration.preparesImagesForDisplay ? i.preparingForDisplay() ?? i : i }
  public func image(contentsOf url: URL) -> UIImage? { ready(UIImage(contentsOfFile: url.path)) }
  public func image(data: Data) -> UIImage? { ready(UIImage(data: data)) }
  func later(_ make: @escaping () -> UIImage?) async -> UIImage? { await withCheckedContinuation { c in DispatchQueue.global(qos: .userInitiated).async { c.resume(returning: make()) } } }
  public func image(contentsOf url: URL) async -> UIImage? { await later { ready(UIImage(contentsOfFile: url.path)) } }
  public func image(data: Data) async -> UIImage? { await later { ready(UIImage(data: data)) } } }
extension Image { public func allowedDynamicRange(_ r: Image.OKAs_DynamicRange?) -> Image { self } }

// MARK: Health's state of mind, which iOS 16 never recorded
extension HKSamplePredicate { public static func stateOfMind(_ p: NSPredicate?) -> HKSamplePredicate<HKStateOfMind> {
  let none = HKSamplePredicate<HKSample>.sample(type: HKCategoryType(.mindfulSession), predicate: NSPredicate(value: false))
  return unsafeBitCast(none, to: HKSamplePredicate<HKStateOfMind>.self) } }
extension HKStateOfMind { public var labels: [HKStateOfMind.Label] { [] }; public var associations: [HKStateOfMind.Association] { [] } }

// MARK: web extensions. WebKit here can't run them (kits.m has the classes).
extension WKWebExtension { @_silgen_name("$sSo14WKWebExtensionC6WebKitE15resourceBaseURLAB10Foundation0G0V_tYaKcfC")
  @MainActor public static func okMake(resourceBaseURL: __owned URL) async throws -> WKWebExtension { throw NSError(domain: "WKWebExtensionErrorDomain", code: 1) } }

// MARK: StoreKit
extension Storefront { public var currency: Locale.Currency? { Locale.Region(countryCode).isISORegion ? localeStorage.currency : nil } }
extension StoreKit.Transaction { public var storefrontCountryCode: String { okJSON["storefront"] as? String ?? "" } }
extension StoreKit.Transaction.OfferType { public static var winBack: Self { .init(rawValue: 4) } }
public struct InvalidRequestError: Error { public let code: Int64, message: String }

// MARK: video editing
extension AVMutableComposition { @_silgen_name("$sSo20AVMutableCompositionC12AVFoundationE15insertTimeRange_2of2at9isolationySo06CMTimeF0a_So7AVAssetCSo0J0aScA_pSgYitYaKF")
  public func okInsert(_ r: CMTimeRange, of a: AVAsset, at t: CMTime, isolation: isolated (any Actor)?) async throws { _ = try await a.load(.tracks, .duration); try okNow(r, a, t) }
  func okNow(_ r: CMTimeRange, _ a: AVAsset, _ t: CMTime) throws { try insertTimeRange(r, of: a, at: t) } }
