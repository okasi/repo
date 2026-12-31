// ContactProvider (iOS 18): an app's own contacts, shown in the Contacts app. iOS 16 has nothing that starts such an extension,
// so the types work as Apple's do and the manager says the feature isn't there, which is an answer apps already handle.
import Contacts
import ExtensionFoundation
import Foundation

public struct ContactItemPage: Equatable, Codable {
  public var generationMarker: Data, offset: Int
  public init(generationMarker: Data, offset: Int) { self.generationMarker = generationMarker; self.offset = offset }
  public static let initialPage = ContactItemPage(generationMarker: Data(), offset: 0) }
public struct ContactItemSyncAnchor: Equatable, Codable {
  public var generationMarker: Data, offset: Int
  public init(generationMarker: Data, offset: Int) { self.generationMarker = generationMarker; self.offset = offset } }
public enum ContactItem: Hashable {
  case contact(CNMutableContact, Identifier)
  public struct Identifier: Hashable { public let value: String; public init(_ value: String) { self.value = value }
    public static let rootContainer = Identifier("rootContainer") } }

public protocol ContactItemContentObserver {
  func didEnumerate(_: [ContactItem])
  func didFinishEnumeratingPage(upTo nextPage: ContactItemPage)
  func didFinishEnumeratingContent(upTo generationMarker: Data)
  func didFinishEnumeratingContentWithError(_: any Error)
  var suggestedPageSize: Int { get } }
public protocol ContactItemChangeObserver {
  func didUpdate(_ items: [ContactItem])
  func didDelete(_ identifiers: [ContactItem.Identifier])
  func didFinishEnumeratingChanges(upTo syncAnchor: ContactItemSyncAnchor, moreComing: Bool)
  func didFinishEnumeratingChangesWithError(_: any Error)
  var suggestedBatchSize: Int { get } }
public protocol ContactItemEnumerator {
  func enumerateContent(in page: ContactItemPage, for observer: any ContactItemContentObserver) async
  func enumerateChanges(startingAt syncAnchor: ContactItemSyncAnchor, for observer: any ContactItemChangeObserver) async
  func invalidate() async }
public protocol ContactItemEnumerating { func enumerator(for collection: ContactItem.Identifier) -> any ContactItemEnumerator }

public protocol ContactProviderDomain { var identifier: String { get }; var displayName: String { get }; var userInfo: [String: Any] { get } }
public struct DefaultContactProviderDomain: ContactProviderDomain {
  public static let identifier = "default"
  public var identifier: String { Self.identifier }
  public let displayName: String, userInfo: [String: Any]
  public init() { let b = Bundle.main; userInfo = [:]
    displayName = (b.object(forInfoDictionaryKey: "CFBundleDisplayName") ?? b.object(forInfoDictionaryKey: "CFBundleName")) as? String ?? "" } }

struct OKNoConnections: AppExtensionConfiguration { func accept(connection: NSXPCConnection) -> Bool { false } }
public protocol ContactProviderExtension: ContactItemEnumerating, AppExtension {
  func configure(for domain: any ContactProviderDomain)
  func invalidate() async throws }
extension ContactProviderExtension { public var configuration: some AppExtensionConfiguration { OKNoConnections() } }

public enum ContactProviderError: Error, Hashable {
  case extensionNotFound, itemsLimitReached, cannotEnumerate, pageExpired, changeAnchorExpired, featureNotAvailable, deniedByUser, enumerationTimeout, extensionInvalidated, extensionInvalidateTimeout, domainNotRegistered }
extension ContactProviderError: LocalizedError, CustomNSError {
  public var errorDescription: String? { self == .featureNotAvailable ? "Sharing contacts with the Contacts app needs iOS 18." : "The contacts couldn’t be shared with the Contacts app." }
  public var failureReason: String? { String(describing: self) }
  public var errorUserInfo: [String: Any] { [NSLocalizedDescriptionKey: errorDescription ?? "", NSLocalizedFailureReasonErrorKey: failureReason ?? ""] }
  public var errorCode: Int { switch self { case .extensionNotFound: 1; case .itemsLimitReached: 2; case .cannotEnumerate: 3; case .pageExpired: 4; case .changeAnchorExpired: 5; case .featureNotAvailable: 6
    case .deniedByUser: 7; case .enumerationTimeout: 8; case .extensionInvalidated: 9; case .extensionInvalidateTimeout: 10; case .domainNotRegistered: 11 } } }

public class ContactProviderManager {
  let name: String
  public init(domainIdentifier: String = DefaultContactProviderDomain.identifier) throws { name = domainIdentifier }
  public var domain: any ContactProviderDomain { DefaultContactProviderDomain() }
  public var isEnabled: Bool { false }
  public func enable() async throws { throw ContactProviderError.featureNotAvailable }
  public func disable() async throws { }   // it never is on
  public func signalEnumerator(for collection: ContactItem.Identifier = .rootContainer) async throws { throw ContactProviderError.featureNotAvailable }
  public func invalidate() async throws { }
  public func reset() async throws { } }
