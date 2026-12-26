// LiveCommunicationKit (iOS 17.4): an app's own calls, such as a talk with an assistant. iOS 16 has no such screen, so
// the app just hears that what it asked for may happen, and gets the sound to itself while a call is on.
import AVFAudio
import Foundation

public struct Handle: Hashable, Codable, Sendable { public enum Kind: Hashable, Codable, Sendable { case generic, phoneNumber, emailAddress }
  public var type: Kind, value: String, displayName: String?
  public init(type: Kind, value: String, displayName: String? = nil) { self.type = type; self.value = value; self.displayName = displayName } }
public final class Conversation: @unchecked Sendable { public let uuid: UUID; var now = State.idle; init(_ u: UUID) { uuid = u }
  public enum State: Int, Hashable, Codable, Sendable { case idle, joining, joined, paused, leaving, left }
  public enum EndedReason: Int, Hashable, Codable, Sendable { case failed, remoteEnded, unanswered, joinedElsewhere, declinedElsewhere }
  public struct Capabilities: OptionSet, Hashable, Codable, Sendable { public var rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
    public static let pausing = Capabilities(rawValue: 1), merging = Capabilities(rawValue: 2), unmerging = Capabilities(rawValue: 4), video = Capabilities(rawValue: 8), playingTones = Capabilities(rawValue: 16) }
  public struct Update: Hashable, Codable, Sendable { public var localMember: Handle?, members: Set<Handle>?, activeRemoteMembers: Set<Handle>?, capabilities: Capabilities?
    public init(localMember: Handle? = nil, members: Set<Handle>? = nil, activeRemoteMembers: Set<Handle>? = nil, capabilities: Capabilities? = nil) { self.localMember = localMember; self.members = members; self.activeRemoteMembers = activeRemoteMembers; self.capabilities = capabilities } }
  public enum Event: Hashable, Codable, Sendable { case conversationUpdated(Update), conversationStartedConnecting(Date), conversationConnected(Date), conversationEnded(Date, EndedReason) }
  public var state: State { now } }
open class ConversationAction { public let uuid = UUID(), conversationUUID: UUID, timeoutDate: Date; var answered: ((ConversationAction) -> Void)?
  init(ok u: UUID) { conversationUUID = u; timeoutDate = Date(timeIntervalSinceNow: 30) }
  public final func fulfill() { let a = answered; answered = nil; a?(self) }
  public final func fail() { answered = nil } }
public final class StartConversationAction: ConversationAction { public let handles: [Handle], isVideo: Bool; public init(conversationUUID: UUID, handles: [Handle], isVideo: Bool) { self.handles = handles; self.isVideo = isVideo; super.init(ok: conversationUUID) } }
public final class EndConversationAction: ConversationAction { public init(conversationUUID: UUID) { super.init(ok: conversationUUID) } }
public final class MuteConversationAction: ConversationAction { public let isMuted: Bool; public init(conversationUUID: UUID, isMuted: Bool) { self.isMuted = isMuted; super.init(ok: conversationUUID) } }
public protocol ConversationManagerDelegate: AnyObject {
  func conversationManager(_ manager: ConversationManager, conversationChanged conversation: Conversation)
  func conversationManagerDidBegin(_ manager: ConversationManager)
  func conversationManagerDidReset(_ manager: ConversationManager)
  func conversationManager(_ manager: ConversationManager, perform action: ConversationAction)
  func conversationManager(_ manager: ConversationManager, timedOutPerforming action: ConversationAction)
  func conversationManager(_ manager: ConversationManager, didActivate audioSession: AVAudioSession)
  func conversationManager(_ manager: ConversationManager, didDeactivate audioSession: AVAudioSession) }
public final class ConversationManager: @unchecked Sendable {
  public struct Configuration { public var ringtoneName: String?, iconTemplateImageData: Data?, maximumConversationGroups: Int, maximumConversationsPerConversationGroup: Int, includesConversationInRecents: Bool, supportsVideo: Bool, supportedHandleTypes: Set<Handle.Kind>
    public init(ringtoneName: String?, iconTemplateImageData: Data?, maximumConversationGroups: Int, maximumConversationsPerConversationGroup: Int, includesConversationInRecents: Bool, supportsVideo: Bool, supportedHandleTypes: Set<Handle.Kind>) {
      self.ringtoneName = ringtoneName; self.iconTemplateImageData = iconTemplateImageData; self.maximumConversationGroups = maximumConversationGroups; self.maximumConversationsPerConversationGroup = maximumConversationsPerConversationGroup
      self.includesConversationInRecents = includesConversationInRecents; self.supportsVideo = supportsVideo; self.supportedHandleTypes = supportedHandleTypes } }
  public let configuration: Configuration; private let lock = NSLock(); private var all: [Conversation] = [], sound = false
  public weak var delegate: (any ConversationManagerDelegate)? { didSet { if delegate != nil { later { $0.conversationManagerDidBegin($1) } } } }
  public init(configuration: Configuration) { self.configuration = configuration }
  public var conversations: [Conversation] { lock.lock(); defer { lock.unlock() }; return all }
  private func later(_ f: @escaping (any ConversationManagerDelegate, ConversationManager) -> Void) { DispatchQueue.main.async { if let d = self.delegate { f(d, self) } } }
  private func set(_ c: Conversation, _ s: Conversation.State) { guard c.now != s else { return }; c.now = s
    if s == .left { lock.lock(); all.removeAll { $0 === c }; lock.unlock() }
    later { $0.conversationManager($1, conversationChanged: c) }
    let on = conversations.contains { $0.now == .joined || $0.now == .joining }; guard on != sound else { return }; sound = on
    DispatchQueue.global(qos: .userInitiated).async { let a = AVAudioSession.sharedInstance()   // can take a while
      if on { try? a.setActive(true) }
      self.later { if on { $0.conversationManager($1, didActivate: a) } else { $0.conversationManager($1, didDeactivate: a) } } } }
  public func perform(_ actions: [ConversationAction]) async throws { await MainActor.run { for a in actions {
    let had = conversations.first { $0.uuid == a.conversationUUID }
    if a is StartConversationAction, had == nil { lock.lock(); all.append(Conversation(a.conversationUUID)); lock.unlock() }
    a.answered = { [weak self] a in guard let self, let c = self.conversations.first(where: { $0.uuid == a.conversationUUID }) else { return }
      if a is StartConversationAction { self.set(c, .joining) } else if a is EndConversationAction { self.set(c, .left) } }
    delegate?.conversationManager(self, perform: a) } } }
  public func reportConversationEvent(_ e: Conversation.Event, for c: Conversation) { switch e { case .conversationStartedConnecting: set(c, .joining); case .conversationConnected: set(c, .joined); case .conversationEnded: set(c, .left); case .conversationUpdated: break } } }
