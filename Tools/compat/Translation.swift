// iOS 18's translation for apps. iOS 16 has no such service, so no pair of languages is available and apps use their own.
import Foundation
import SwiftUI

public struct TranslationError: LocalizedError { let text: String
  public static let unsupportedSourceLanguage = Self(text: "The source language isn't supported."), unsupportedTargetLanguage = Self(text: "The target language isn't supported.")
  public static let unsupportedLanguagePairing = Self(text: "Translation isn't available on this version of iOS."), unableToIdentifyLanguage = Self(text: "The language couldn't be identified.")
  public static let nothingToTranslate = Self(text: "There is nothing to translate."), internalError = Self(text: "Translation failed.")
  public static func ~= (match: TranslationError, error: any Error) -> Bool { (error as? TranslationError)?.text == match.text }
  public var errorDescription: String? { text }; public var failureReason: String? { nil } }
public class LanguageAvailability {
  public enum Status: Hashable, Sendable { case installed, supported, unsupported }
  public init() { }
  public var supportedLanguages: [Locale.Language] { get async { [] } }
  public func status(from source: Locale.Language, to target: Locale.Language?) async -> Status { .unsupported }
  public func status(for text: String, to target: Locale.Language?) async throws -> Status { .unsupported } }
public class TranslationSession {
  final public let sourceLanguage: Locale.Language?, targetLanguage: Locale.Language?
  init(ok s: Locale.Language?, _ t: Locale.Language?) { sourceLanguage = s; targetLanguage = t }
  public struct Request: Sendable { public var sourceText: String, clientIdentifier: String?
    public init(sourceText: String, clientIdentifier: String? = nil) { self.sourceText = sourceText; self.clientIdentifier = clientIdentifier } }
  public struct Response: Sendable { public let sourceLanguage: Locale.Language, targetLanguage: Locale.Language, sourceText: String, targetText: String, clientIdentifier: String? }
  public struct Configuration: Equatable { public var source: Locale.Language?, target: Locale.Language?; public private(set) var version = 0
    public init(source: Locale.Language? = nil, target: Locale.Language? = nil) { self.source = source; self.target = target }
    public mutating func invalidate() { version += 1 } }
  public func translate(_ text: String) async throws -> Response { throw TranslationError.unsupportedLanguagePairing }
  public func translations(from batch: [Request]) async throws -> [Response] { throw TranslationError.unsupportedLanguagePairing }
  public func prepareTranslation() async throws { throw TranslationError.unsupportedLanguagePairing } }
extension View {   // the action runs, as it does in iOS 18, and hears that there's no translation
  nonisolated public func translationTask(_ configuration: TranslationSession.Configuration?, action: @escaping (_ session: TranslationSession) async -> Void) -> some View {
    task(id: configuration.map { "\($0.version) \($0.source?.maximalIdentifier ?? "") \($0.target?.maximalIdentifier ?? "")" }) {
      if let c = configuration { await action(TranslationSession(ok: c.source, c.target)) } } } }
