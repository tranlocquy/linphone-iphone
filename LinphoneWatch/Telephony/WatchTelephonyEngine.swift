import Foundation

@MainActor
protocol WatchTelephonyEngineDelegate: AnyObject {
    func telephonyEngine(_ engine: WatchTelephonyEngine, registrationChanged state: WatchRegistrationState)
    func telephonyEngine(_ engine: WatchTelephonyEngine, callChanged call: WatchActiveCall?)
    func telephonyEngine(_ engine: WatchTelephonyEngine, conversationsChanged conversations: [WatchConversation])
    func telephonyEngine(_ engine: WatchTelephonyEngine, messagesChanged messages: [WatchMessage], for conversationID: UUID)
    func telephonyEngine(_ engine: WatchTelephonyEngine, receivedRemoteVideoFrame frame: WatchRemoteVideoFrame)
}

@MainActor
protocol WatchTelephonyEngine: AnyObject {
    var delegate: WatchTelephonyEngineDelegate? { get set }

    func start(account: WatchSIPAccount?) async throws
    func stop()
    func save(account: WatchSIPAccount) async throws
    func startCall(to address: String, remoteVideo: Bool) async throws
    func acceptIncomingCall() async throws
    func endCall() async
    func setMuted(_ muted: Bool) async
    func setSpeakerEnabled(_ enabled: Bool) async
    func setRemoteVideoEnabled(_ enabled: Bool) async
    func configureSystemAudioSession()
    func setSystemAudioSessionActive(_ active: Bool)
    func conversation(with address: String) async throws -> WatchConversation
    func send(message: String, to conversationID: UUID) async throws
    func messages(for conversationID: UUID) async -> [WatchMessage]
    func updateVoIPPushToken(_ token: Data?) async
    func handleIncomingVoIPPush(_ payload: [AnyHashable: Any]) async throws -> UUID
    func answerSystemCall(uuid: UUID) async throws
    func endSystemCall(uuid: UUID) async
}

enum WatchTelephonyError: LocalizedError {
    case sdkNotAvailable
    case notConfigured
    case invalidAddress
    case noActiveCall
    case conversationUnavailable
    case messagingFailed(String)
    case callFailed(String)

    var errorDescription: String? {
        switch self {
        case .sdkNotAvailable:
            return "The Linphone SIP engine is not available."
        case .notConfigured:
            return "Add a SIP account before placing a call."
        case .invalidAddress:
            return "Enter a valid SIP address."
        case .noActiveCall:
            return "There is no call to answer."
        case .conversationUnavailable:
            return "This conversation is no longer available."
        case .messagingFailed(let reason):
            return reason
        case .callFailed(let reason):
            return reason
        }
    }
}

@MainActor
enum WatchTelephonyEngineFactory {
    static func make() -> WatchTelephonyEngine {
        return LinphoneWatchEngine()
    }
}
