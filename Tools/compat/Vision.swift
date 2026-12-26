// iOS 18's Vision requests for text, on top of the Objective-C ones.
import Foundation
import ImageIO
import CoreImage
import Vision

public enum CoordinateOrigin: Hashable, Sendable { case lowerLeft, upperLeft }
public struct NormalizedPoint: Hashable, Codable, Sendable { public let x: CGFloat, y: CGFloat; public init(x: CGFloat, y: CGFloat) { self.x = x; self.y = y }; public init(normalizedPoint p: CGPoint) { x = p.x; y = p.y }; public static var zero: NormalizedPoint { .init(x: 0, y: 0) }; public func verticallyFlipped() -> NormalizedPoint { .init(x: x, y: 1 - y) }; public var cgPoint: CGPoint { CGPoint(x: x, y: y) }
  public func toImageCoordinates(_ s: CGSize, origin: CoordinateOrigin = .lowerLeft) -> CGPoint { CGPoint(x: x * s.width, y: (origin == .upperLeft ? 1 - y : y) * s.height) } }
public struct NormalizedRect: Hashable, Codable, Sendable { public let cgRect: CGRect; init(cgRect: CGRect) { self.cgRect = cgRect }; public init(normalizedRect r: CGRect) { cgRect = r }; public init(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) { cgRect = CGRect(x: x, y: y, width: width, height: height) }
  public static var fullImage: NormalizedRect { .init(x: 0, y: 0, width: 1, height: 1) }; public func verticallyFlipped() -> NormalizedRect { .init(x: cgRect.minX, y: 1 - cgRect.maxY, width: cgRect.width, height: cgRect.height) }
  public func toImageCoordinates(_ s: CGSize, origin: CoordinateOrigin = .lowerLeft) -> CGRect { CGRect(x: cgRect.minX * s.width, y: (origin == .upperLeft ? 1 - cgRect.maxY : cgRect.minY) * s.height, width: cgRect.width * s.width, height: cgRect.height * s.height) } }
public struct RecognizedText: Hashable, @unchecked Sendable { let t: VNRecognizedText; public var string: String { t.string }; public var confidence: Float { t.confidence } }
public protocol QuadrilateralProviding { var topLeft: NormalizedPoint { get }; var topRight: NormalizedPoint { get }; var bottomRight: NormalizedPoint { get }; var bottomLeft: NormalizedPoint { get } }
extension QuadrilateralProviding { public var boundingBox: NormalizedRect { let x = [topLeft.x, topRight.x, bottomLeft.x, bottomRight.x], y = [topLeft.y, topRight.y, bottomLeft.y, bottomRight.y]
  return NormalizedRect(cgRect: CGRect(x: x.min()!, y: y.min()!, width: x.max()! - x.min()!, height: y.max()! - y.min()!)) } }
public struct RecognizedTextObservation: QuadrilateralProviding, Hashable, @unchecked Sendable { let o: VNRecognizedTextObservation
  func p(_ q: CGPoint) -> NormalizedPoint { NormalizedPoint(x: q.x, y: q.y) }
  public var topLeft: NormalizedPoint { p(o.topLeft) }; public var topRight: NormalizedPoint { p(o.topRight) }; public var bottomRight: NormalizedPoint { p(o.bottomRight) }; public var bottomLeft: NormalizedPoint { p(o.bottomLeft) }
  public var confidence: Float { o.confidence }
  public func topCandidates(_ n: Int) -> [RecognizedText] { o.topCandidates(n).map { RecognizedText(t: $0) } } }
public protocol VisionRequest: Hashable, Sendable { associatedtype Result; func okPerform(_ h: VNImageRequestHandler) throws -> Result }
public protocol ImageProcessingRequest: VisionRequest { }
extension ImageProcessingRequest { public func perform(on image: CGImage, orientation: CGImagePropertyOrientation? = nil) async throws -> Result { try okPerform(VNImageRequestHandler(cgImage: image, orientation: orientation ?? .up)) } }
public struct RecognizeTextRequest: ImageProcessingRequest, Hashable { public enum Revision: Hashable, Codable, Sendable { case revision3 }; public enum RecognitionLevel: Hashable, Codable, Sendable { case accurate, fast }
  public init(_ r: Revision? = nil) { }
  public var minimumTextHeightFraction: Float = 0, recognitionLevel = RecognitionLevel.accurate, automaticallyDetectsLanguage = false, recognitionLanguages: [Locale.Language] = [], usesLanguageCorrection = true, customWords: [String] = []
  public func okPerform(_ h: VNImageRequestHandler) throws -> [RecognizedTextObservation] { let r = VNRecognizeTextRequest()
    r.recognitionLevel = recognitionLevel == .fast ? .fast : .accurate; r.minimumTextHeight = minimumTextHeightFraction; r.usesLanguageCorrection = usesLanguageCorrection; r.automaticallyDetectsLanguage = automaticallyDetectsLanguage; r.customWords = customWords
    if !recognitionLanguages.isEmpty { r.recognitionLanguages = recognitionLanguages.map(\.maximalIdentifier) }
    try h.perform([r]); return (r.results ?? []).map { RecognizedTextObservation(o: $0) } } }
public enum VisionError: Error { case dataUnavailable(String), internalError(String), invalidArgument(String), invalidFormat(String), invalidImage(String), invalidModel(String), invalidOperation(String), ioError(String), operationFailed(String), outOfBoundsError(String), outOfMemory(String), pixelBufferCreationFailed(CVReturn), requestCancelled(String), timeout(String), timeStampNotFound(String), unsupportedComputeDevice(String), unsupportedComputeStage(String), unsupportedRequest(String), unsupportedRevision(String) }
public final class ImageRequestHandler: @unchecked Sendable { let h: VNImageRequestHandler
  public init(_ i: CIImage, orientation: CGImagePropertyOrientation? = nil) { h = VNImageRequestHandler(ciImage: i, orientation: orientation ?? .up) }
  public func perform<T: VisionRequest>(_ r: T) async throws -> T.Result { try r.okPerform(h) } }
/// Lifting a subject out of its picture needs a model iOS 16 doesn't have.
public struct PixelBufferObservation { }
public struct InstanceMaskObservation { public let allInstances: IndexSet, allInstancesMask: PixelBufferObservation; public func instanceAtPoint(_ p: NormalizedPoint) -> IndexSet { [] }
  public func generateScaledMask(for i: IndexSet, scaledToImageFrom h: ImageRequestHandler) throws -> CVPixelBuffer { throw VisionError.unsupportedRequest("masks") } }
public struct GenerateForegroundInstanceMaskRequest: ImageProcessingRequest { public enum Revision: Hashable, Codable, Sendable { case revision1 }; public init(_ r: Revision? = nil) { }
  public func okPerform(_ h: VNImageRequestHandler) throws -> InstanceMaskObservation? { throw VisionError.unsupportedRequest("masks") } }
