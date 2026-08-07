import Foundation

@MainActor
protocol WatchSystemCallCoordinating: AnyObject {
    func requestStartCall(to address: String, remoteVideo: Bool) async throws
    func requestEndCall() async
    func reportEngineCallConnected()
    func reportEngineCallEnded()
}

@MainActor
final class WatchTelephonyStore: ObservableObject {
    private static let contactsStorageKey = "linphone.watch.contacts"
    private static let contactsSeedVersionKey = "linphone.watch.contacts-seed-version"
    private static let contactsSeedVersion = 2

    @Published private(set) var registrationState: WatchRegistrationState = .notConfigured
    @Published private(set) var activeCall: WatchActiveCall?
    @Published private(set) var conversations: [WatchConversation] = []
    @Published private(set) var messagesByConversation: [UUID: [WatchMessage]] = [:]
    @Published private(set) var remoteVideoFrame: WatchRemoteVideoFrame?
    @Published private(set) var contacts: [WatchContact]
    @Published var lastError: String?

    private let engine: WatchTelephonyEngine
    private let accountStorageKey = "linphone.watch.sip-account"
    private weak var systemCallCoordinator: WatchSystemCallCoordinating?

    init(engine: WatchTelephonyEngine? = nil) {
        let defaults = UserDefaults.standard
        let savedContacts = defaults.data(forKey: Self.contactsStorageKey)
            .flatMap { try? JSONDecoder().decode([WatchContact].self, from: $0) }
        var initialContacts = savedContacts ?? WatchContact.builtInContacts
        let savedSeedVersion = defaults.integer(forKey: Self.contactsSeedVersionKey)
        if savedSeedVersion < Self.contactsSeedVersion {
            for builtInContact in WatchContact.builtInContacts where !initialContacts.contains(
                where: { $0.sipAddress.caseInsensitiveCompare(builtInContact.sipAddress) == .orderedSame }
            ) {
                initialContacts.append(builtInContact)
            }
            initialContacts.sort {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        }
        contacts = initialContacts

        let resolvedEngine = engine ?? WatchTelephonyEngineFactory.make()
        self.engine = resolvedEngine
        resolvedEngine.delegate = self

        if savedContacts == nil || savedSeedVersion < Self.contactsSeedVersion {
            persistContacts()
            defaults.set(Self.contactsSeedVersion, forKey: Self.contactsSeedVersionKey)
        }
    }

    var savedAccount: WatchSIPAccount? {
        guard let data = UserDefaults.standard.data(forKey: accountStorageKey) else { return nil }
        return try? JSONDecoder().decode(WatchSIPAccount.self, from: data)
    }

    func attach(systemCallCoordinator: WatchSystemCallCoordinating) {
        self.systemCallCoordinator = systemCallCoordinator
    }

    func addContact(name: String, sipAddress: String) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAddress = sipAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !trimmedAddress.isEmpty else { return }
        contacts.append(
            WatchContact(id: UUID(), name: trimmedName, sipAddress: trimmedAddress)
        )
        contacts.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        persistContacts()
    }

    func deleteContacts(at offsets: IndexSet) {
        for index in offsets.sorted(by: >) {
            contacts.remove(at: index)
        }
        persistContacts()
    }

    func start() async {
        do {
            try await engine.start(account: savedAccount)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func save(account: WatchSIPAccount) async -> Bool {
        do {
            let data = try JSONEncoder().encode(account)
            UserDefaults.standard.set(data, forKey: accountStorageKey)
            registrationState = .registering
            try await engine.save(account: account)
            return true
        } catch {
            registrationState = .failed(error.localizedDescription)
            lastError = error.localizedDescription
            return false
        }
    }

    func call(_ address: String, remoteVideo: Bool = true) async {
        do {
            let destination = normalized(address)
            if let systemCallCoordinator {
                try await systemCallCoordinator.requestStartCall(
                    to: destination,
                    remoteVideo: remoteVideo
                )
            } else {
                try await engine.startCall(to: destination, remoteVideo: remoteVideo)
            }
        } catch {
            let failure = error as NSError
            let message = "\(failure.domain) (\(failure.code)): \(failure.localizedDescription)"
            print("LinphoneWatch call request failed: \(message)")
            lastError = message
        }
    }

    func startSystemOutgoingCall(to address: String, remoteVideo: Bool) async throws {
        try await engine.startCall(to: address, remoteVideo: remoteVideo)
    }

    func acceptCall() async {
        do {
            try await engine.acceptIncomingCall()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func endCall() async {
        if let systemCallCoordinator {
            await systemCallCoordinator.requestEndCall()
        } else {
            await engine.endCall()
        }
    }

    func setMuted(_ muted: Bool) async {
        activeCall?.isMuted = muted
        await engine.setMuted(muted)
    }

    func setSpeakerEnabled(_ enabled: Bool) async {
        activeCall?.isSpeakerEnabled = enabled
        await engine.setSpeakerEnabled(enabled)
    }

    func setRemoteVideoEnabled(_ enabled: Bool) async {
        activeCall?.isRemoteVideoEnabled = enabled
        if !enabled { remoteVideoFrame = nil }
        await engine.setRemoteVideoEnabled(enabled)
    }

    func configureSystemAudioSession() {
        engine.configureSystemAudioSession()
    }

    func setSystemAudioSessionActive(_ active: Bool) {
        engine.setSystemAudioSessionActive(active)
    }

    func loadMessages(for id: UUID) async {
        messagesByConversation[id] = await engine.messages(for: id)
    }

    func startConversation(
        with address: String,
        preferredDisplayName: String? = nil
    ) async -> WatchConversation? {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            lastError = WatchTelephonyError.invalidAddress.localizedDescription
            return nil
        }

        do {
            let conversation = try await engine.conversation(with: normalized(trimmed))
            guard let preferredDisplayName, !preferredDisplayName.isEmpty else {
                return conversation
            }
            return WatchConversation(
                id: conversation.id,
                peerAddress: conversation.peerAddress,
                displayName: preferredDisplayName,
                preview: conversation.preview,
                unreadCount: conversation.unreadCount
            )
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    func send(_ text: String, to id: UUID) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try await engine.send(message: trimmed, to: id)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func updateVoIPPushToken(_ token: Data?) async {
        await engine.updateVoIPPushToken(token)
    }

    func handleIncomingVoIPPush(_ payload: [AnyHashable: Any]) async throws -> UUID {
        try await engine.handleIncomingVoIPPush(payload)
    }

    func answerSystemCall(uuid: UUID) async throws {
        try await engine.answerSystemCall(uuid: uuid)
    }

    func endSystemCall(uuid: UUID) async {
        await engine.endSystemCall(uuid: uuid)
    }

    func endEngineCall() async {
        await engine.endCall()
    }

    private func normalized(_ address: String) -> String {
        address.lowercased().hasPrefix("sip:") ? address : "sip:\(address)"
    }

    private func canonicalAddress(_ address: String) -> String {
        let lowercased = address
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return lowercased.hasPrefix("sip:")
            ? String(lowercased.dropFirst(4))
            : lowercased
    }

    private func persistContacts() {
        guard let data = try? JSONEncoder().encode(contacts) else { return }
        UserDefaults.standard.set(data, forKey: Self.contactsStorageKey)
    }
}

extension WatchTelephonyStore: WatchTelephonyEngineDelegate {
    func telephonyEngine(_ engine: WatchTelephonyEngine, registrationChanged state: WatchRegistrationState) {
        registrationState = state
    }

    func telephonyEngine(_ engine: WatchTelephonyEngine, callChanged call: WatchActiveCall?) {
        let previousCall = activeCall
        activeCall = call
        if call?.state == .connected, previousCall?.state != .connected {
            systemCallCoordinator?.reportEngineCallConnected()
        } else if previousCall != nil, call == nil {
            systemCallCoordinator?.reportEngineCallEnded()
        }
    }

    func telephonyEngine(_ engine: WatchTelephonyEngine, conversationsChanged conversations: [WatchConversation]) {
        self.conversations = conversations.map { conversation in
            guard let contact = contacts.first(where: {
                canonicalAddress($0.sipAddress) == canonicalAddress(conversation.peerAddress)
            }) else { return conversation }
            return WatchConversation(
                id: conversation.id,
                peerAddress: conversation.peerAddress,
                displayName: contact.name,
                preview: conversation.preview,
                unreadCount: conversation.unreadCount
            )
        }
    }

    func telephonyEngine(_ engine: WatchTelephonyEngine, messagesChanged messages: [WatchMessage], for conversationID: UUID) {
        messagesByConversation[conversationID] = messages
    }

    func telephonyEngine(_ engine: WatchTelephonyEngine, receivedRemoteVideoFrame frame: WatchRemoteVideoFrame) {
        remoteVideoFrame = frame
    }
}
