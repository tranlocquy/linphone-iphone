import CoreGraphics
import Foundation
import Network
@preconcurrency import WatchConnectivity
import linphonesw_watchos

// The OpenH264 binary is embedded and linked into the Watch app, but
// mediastreamer2's directory-based plugin loader does not discover codecs
// packaged as watchOS frameworks. Register it explicitly against each Core's
// media factory, then ask liblinphone to rebuild its payload list.
@_silgen_name("linphone_core_get_ms_factory")
private func watchLinphoneCoreGetMediaFactory(_ core: OpaquePointer) -> OpaquePointer?

@_silgen_name("libmsopenh264_init")
private func watchOpenH264Initialize(_ factory: OpaquePointer)

private final class WatchVideoFrameReceiver: NSObject {
    private let onFrame: (CGImage) -> Void
    private let frameLock = NSLock()
    private var frameDeliveryPending = false
    private var lastFrameQueuedAt: TimeInterval = 0
    private let minimumFrameInterval: TimeInterval = 1.0 / 12.0

    init(onFrame: @escaping (CGImage) -> Void) {
        self.onFrame = onFrame
    }

    @objc(receiveLinphoneFrame:width:height:bytesPerRow:)
    func receiveLinphoneFrame(
        _ bytes: NSData,
        width: NSNumber,
        height: NSNumber,
        bytesPerRow: NSNumber
    ) {
        // The decoder can produce frames faster than SwiftUI can render them on
        // Apple Watch. Keep at most one main-thread delivery pending and cap the
        // display rate. Stale frames are dropped instead of accumulating ahead
        // of call-control taps in the main queue.
        guard reserveFrameDelivery() else { return }

        let pixelWidth = width.intValue
        let pixelHeight = height.intValue
        guard pixelWidth > 0,
              pixelHeight > 0,
              let provider = CGDataProvider(data: bytes as CFData),
              let image = CGImage(
                width: pixelWidth,
                height: pixelHeight,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: bytesPerRow.intValue,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.union(
                    CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
                ),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else {
            finishFrameDelivery()
            return
        }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.onFrame(image)
            self.finishFrameDelivery()
        }
    }

    private func reserveFrameDelivery() -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        frameLock.lock()
        defer { frameLock.unlock() }
        guard !frameDeliveryPending,
              now - lastFrameQueuedAt >= minimumFrameInterval else { return false }
        frameDeliveryPending = true
        lastFrameQueuedAt = now
        return true
    }

    private func finishFrameDelivery() {
        frameLock.lock()
        frameDeliveryPending = false
        frameLock.unlock()
    }
}

/// Property-list bridge used only when watchOS does not permit the standalone
/// SIP socket. WatchConnectivity uses Apple's high-level companion transport,
/// so it remains available without pretending that a VoIP call is active.
final class WatchMessageRelay: NSObject, WCSessionDelegate {
    struct IncomingMessage {
        let id: UUID
        let peerAddress: String
        let recipientAddress: String
        let text: String
        let timestamp: Date
    }

    enum Event {
        case status(UUID, WatchMessage.DeliveryState, String?)
        case incoming(IncomingMessage)
    }

    static let shared = WatchMessageRelay()

    var localAddress = ""
    var onEvent: ((Event) -> Void)?

    private override init() {
        super.init()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        if session.activationState != .activated {
            session.activate()
        }
    }

    func send(
        requestID: UUID,
        senderAddress: String,
        peerAddress: String,
        text: String
    ) async throws {
        guard WCSession.isSupported() else {
            throw WatchTelephonyError.messagingFailed("Messaging relay is not available on this Watch.")
        }

        let session = WCSession.default
        guard session.isCompanionAppInstalled else {
            throw WatchTelephonyError.messagingFailed(
                "Install Linphone on the paired iPhone to send messages when no call is active."
            )
        }

        let payload: [String: Any] = [
            "linphoneWatchKind": "send",
            "requestID": requestID.uuidString,
            "sender": senderAddress,
            "peer": peerAddress,
            "text": text,
            "timestamp": Date().timeIntervalSince1970
        ]

        if session.activationState != .activated {
            activate()
        }

        // A queued transfer is intentionally used when the phone is not
        // immediately reachable; iOS wakes the companion app and returns the
        // eventual SIP delivery state through another user-info transfer.
        guard session.isReachable else {
            session.transferUserInfo(payload)
            return
        }

        try await withCheckedThrowingContinuation { continuation in
            session.sendMessage(payload, replyHandler: { reply in
                if reply["ok"] as? Bool == true {
                    continuation.resume()
                } else {
                    let reason = reply["error"] as? String
                        ?? "The iPhone could not relay this SIP message."
                    continuation.resume(
                        throwing: WatchTelephonyError.messagingFailed(reason)
                    )
                }
            }, errorHandler: { error in
                continuation.resume(
                    throwing: WatchTelephonyError.messagingFailed(error.localizedDescription)
                )
            })
        }
    }

    func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        if let error {
            print("LinphoneWatch message relay activation failed: \(error.localizedDescription)")
        }
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        receive(userInfo)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        receive(message)
    }

    private func receive(_ payload: [String: Any]) {
        guard let kind = payload["linphoneWatchKind"] as? String else { return }
        let event: Event?

        switch kind {
        case "status":
            guard let idString = payload["requestID"] as? String,
                  let id = UUID(uuidString: idString),
                  let rawState = payload["state"] as? String,
                  let state = WatchMessage.DeliveryState(rawValue: rawState) else { return }
            event = .status(id, state, payload["error"] as? String)

        case "incoming":
            guard let idString = payload["messageID"] as? String,
                  let id = UUID(uuidString: idString),
                  let peer = payload["peer"] as? String,
                  let recipient = payload["recipient"] as? String,
                  let text = payload["text"] as? String,
                  let timestamp = payload["timestamp"] as? TimeInterval else { return }
            event = .incoming(
                IncomingMessage(
                    id: id,
                    peerAddress: peer,
                    recipientAddress: recipient,
                    text: text,
                    timestamp: Date(timeIntervalSince1970: timestamp)
                )
            )

        default:
            event = nil
        }

        guard let event else { return }
        DispatchQueue.main.async { [weak self] in
            self?.onEvent?(event)
        }
    }
}

/// Standalone watchOS adapter for liblinphone.
///
/// Remote video is displayed without opening the Watch camera. A low-rate
/// black static-picture stream is used only to establish the symmetric video
/// RTP/NAT mapping required for the avatar stream to reach the Watch.
@MainActor
final class LinphoneWatchEngine: WatchTelephonyEngine {
    weak var delegate: WatchTelephonyEngineDelegate?

    private var core: Core?
    private var coreDelegate: CoreDelegateStub?
    private var iterateTimer: Timer?
    private var networkMonitor: NWPathMonitor?
    private var voipNetworkActive = false
    private var networkPathSatisfied = false
    private var iterateCount = 0
    private var activeCall: Call?
    private var remoteVideoRequested = true
    private var muted = false
    private var speakerEnabled = true
    private var pendingVoIPToken: Data?
    private var pendingSystemAnswer: UUID?
    private var systemCallUUIDs: [UUID: Call] = [:]
    private lazy var videoFrameReceiver = WatchVideoFrameReceiver { [weak self] image in
        guard let self else { return }
        self.delegate?.telephonyEngine(
            self,
            receivedRemoteVideoFrame: WatchRemoteVideoFrame(
                image: image,
                timestamp: Date().timeIntervalSince1970
            )
        )
    }

    private var roomsByConversationID: [UUID: ChatRoom] = [:]
    private var conversationIDsByRoomKey: [String: UUID] = [:]
    private var peerAddressesByConversationID: [UUID: String] = [:]
    private var messageIDsByKey: [String: UUID] = [:]
    private var messageDelegates: [String: ChatMessageDelegateStub] = [:]
    private let relayedMessagesStorageKey = "linphone.watch.relayed-messages"
    private var relayedMessagesByPeer: [String: [WatchMessage]] = {
        guard let data = UserDefaults.standard.data(forKey: "linphone.watch.relayed-messages"),
              let messages = try? JSONDecoder().decode([String: [WatchMessage]].self, from: data) else {
            return [:]
        }
        return messages
    }()

    func start(account: WatchSIPAccount?) async throws {
        if core == nil {
            try createAndStartCore()
        }

        if let account {
            try configure(account: account)
        } else {
            delegate?.telephonyEngine(self, registrationChanged: .notConfigured)
        }

        refreshConversations()
    }

    func stop() {
        iterateTimer?.invalidate()
        iterateTimer = nil
        networkMonitor?.cancel()
        networkMonitor = nil
        voipNetworkActive = false
        networkPathSatisfied = false
        try? activeCall?.terminate()
        activeCall = nil
        systemCallUUIDs.removeAll()
        pendingSystemAnswer = nil
        messageDelegates.removeAll()
        roomsByConversationID.removeAll()
        conversationIDsByRoomKey.removeAll()
        peerAddressesByConversationID.removeAll()
        messageIDsByKey.removeAll()
        WatchMessageRelay.shared.onEvent = nil
        core?.stop()
        core = nil
        coreDelegate = nil
    }

    func save(account: WatchSIPAccount) async throws {
        if core == nil {
            try createAndStartCore()
        }
        try configure(account: account)
    }

    func startCall(to address: String, remoteVideo: Bool) async throws {
        guard let core else { throw WatchTelephonyError.sdkNotAvailable }
        guard !core.accountList.isEmpty else { throw WatchTelephonyError.notConfigured }

        // A CallKit start action can make a route available after an earlier
        // NWPathMonitor update reported the watch offline.
        voipNetworkActive = true
        delegate?.telephonyEngine(self, registrationChanged: .registering)
        try await waitForOutgoingCallNetwork()

        let destination: Address
        do {
            destination = try Factory.Instance.createAddress(addr: address)
        } catch {
            throw WatchTelephonyError.invalidAddress
        }

        let params = try core.createCallParams(call: nil)
        applyReceiveOnlyVideo(enabled: remoteVideo, to: params)
        guard let call = core.inviteAddressWithParams(addr: destination, params: params) else {
            throw WatchTelephonyError.callFailed("The SIP call could not be started.")
        }

        remoteVideoRequested = remoteVideo
        activeCall = call
        emit(call: call, state: .outgoing)
    }

    func acceptIncomingCall() async throws {
        guard let core, let call = activeCall ?? core.currentCall else {
            throw WatchTelephonyError.noActiveCall
        }

        let params = try core.createCallParams(call: call)
        applyReceiveOnlyVideo(enabled: remoteVideoRequested, to: params)
        try call.acceptWithParams(params: params)
        activeCall = call
    }

    func endCall() async {
        guard let call = activeCall ?? core?.currentCall else { return }
        try? call.terminate()
    }

    func setMuted(_ muted: Bool) async {
        self.muted = muted
        (activeCall ?? core?.currentCall)?.microphoneMuted = muted
        emitCurrentCall()
    }

    func setSpeakerEnabled(_ enabled: Bool) async {
        // The native watch audio backend uses the system-selected watch speaker
        // or Bluetooth route. Keep the UI state here; watchOS owns route choice.
        speakerEnabled = enabled
        emitCurrentCall()
    }

    func setRemoteVideoEnabled(_ enabled: Bool) async {
        remoteVideoRequested = enabled
        guard let core, let call = activeCall ?? core.currentCall else { return }

        do {
            let params = try core.createCallParams(call: call)
            applyReceiveOnlyVideo(enabled: enabled, to: params)
            try call.update(params: params)
        } catch {
            delegate?.telephonyEngine(
                self,
                callChanged: makeActiveCall(from: call, state: .failed(error.localizedDescription))
            )
        }
        emitCurrentCall()
    }

    func configureSystemAudioSession() {
        core?.configureAudioSession()
    }

    func setSystemAudioSessionActive(_ active: Bool) {
        core?.activateAudioSession(activated: active)
    }

    func conversation(with address: String) async throws -> WatchConversation {
        guard let core, let account = core.defaultAccount else {
            throw WatchTelephonyError.notConfigured
        }

        let peer: Address
        do {
            peer = try Factory.Instance.createAddress(addr: address)
        } catch {
            throw WatchTelephonyError.invalidAddress
        }

        let params = try core.createConferenceParams(conference: nil)
        params.chatEnabled = true
        params.groupEnabled = false
        params.account = account
        params.securityLevel = .None
        params.chatParams?.backend = .Basic

        let participants = [peer]
        let localAddress = account.params?.identityAddress
        let existingRoom = core.searchChatRoom(
            params: params,
            localAddr: localAddress,
            remoteAddr: nil,
            participants: participants
        )
        let room: ChatRoom
        if let existingRoom {
            room = existingRoom
        } else {
            room = try core.createChatRoom(params: params, participants: participants)
        }

        let conversation = trackConversation(room, emptyPreview: "New conversation")
        refreshConversations()
        return conversation
    }

    func send(message: String, to conversationID: UUID) async throws {
        guard let room = roomsByConversationID[conversationID] else {
            throw WatchTelephonyError.conversationUnavailable
        }

        // Apple permits the SDK's low-level SIP sockets while CallKit is
        // running a call. Use that direct path whenever it is available.
        if (activeCall != nil || core?.currentCall != nil), core?.defaultAccount?.state == .Ok {
            try await prepareMessagingNetwork()
            try sendDirect(message: message, in: room)
            return
        }

        // Outside a CallKit call watchOS intentionally leaves raw SIP sockets
        // in ENETDOWN. Relay only the SIP MESSAGE through the companion iPhone;
        // calling and media remain fully standalone on the Watch.
        guard let peerAddress = peerAddressesByConversationID[conversationID]
                ?? room.peerAddress?.asStringUriOnly(),
              let senderAddress = core?.defaultAccount?.params?.identityAddress?.asStringUriOnly() else {
            throw WatchTelephonyError.conversationUnavailable
        }

        let messageID = UUID()
        let outgoing = WatchMessage(
            id: messageID,
            direction: .outgoing,
            text: message,
            timestamp: Date(),
            deliveryState: .sending
        )
        appendRelayedMessage(outgoing, peerAddress: peerAddress)
        emitMessages(for: room)
        refreshConversations()

        do {
            try await WatchMessageRelay.shared.send(
                requestID: messageID,
                senderAddress: senderAddress,
                peerAddress: peerAddress,
                text: message
            )
        } catch {
            updateRelayedMessage(messageID, state: .failed)
            emitMessages(for: room)
            refreshConversations()
            throw error
        }
    }

    private func sendDirect(message: String, in room: ChatRoom) throws {

        let chatMessage = try room.createMessageFromUtf8(message: message)
        let delegateKey = messageKey(chatMessage)
        let messageDelegate = ChatMessageDelegateStub(onMsgStateChanged: { [weak self, weak room] _, _ in
            guard let self, let room else { return }
            self.emitMessages(for: room)
            self.refreshConversations()
        })
        messageDelegates[delegateKey] = messageDelegate
        chatMessage.addDelegate(delegate: messageDelegate)
        chatMessage.send()
        emitMessages(for: room)
        refreshConversations()
    }

    func messages(for conversationID: UUID) async -> [WatchMessage] {
        guard let room = roomsByConversationID[conversationID] else { return [] }
        room.markAsRead()
        let messages = combinedMessages(in: room)
        delegate?.telephonyEngine(self, messagesChanged: messages, for: conversationID)
        refreshConversations()
        return messages
    }

    func updateVoIPPushToken(_ token: Data?) async {
        pendingVoIPToken = token
        applyPushConfiguration()
        if voipNetworkActive {
            core?.refreshRegisters()
        }
    }

    func handleIncomingVoIPPush(_ payload: [AnyHashable: Any]) async throws -> UUID {
        guard let core else { throw WatchTelephonyError.sdkNotAvailable }
        // The incoming CallKit activation can restore a route after the app
        // was suspended, so re-enable registration before processing the push.
        voipNetworkActive = true
        delegate?.telephonyEngine(self, registrationChanged: .registering)
        updateRegistrationNetworkState(true)
        let callID = pushValue(named: "call-id", in: payload)
            ?? pushValue(named: "call_id", in: payload)
            ?? pushValue(named: "callId", in: payload)
        core.processPushNotification(callId: callID)
        return UUID()
    }

    func answerSystemCall(uuid: UUID) async throws {
        if let call = systemCallUUIDs[uuid] {
            activeCall = call
            try await acceptIncomingCall()
        } else if activeCall != nil || core?.currentCall != nil {
            try await acceptIncomingCall()
        } else {
            // PushKit can reach CallKit just before the SIP INVITE is processed.
            // Remember the answer and apply it as soon as liblinphone emits the call.
            pendingSystemAnswer = uuid
        }
    }

    func endSystemCall(uuid: UUID) async {
        pendingSystemAnswer = nil
        if let call = systemCallUUIDs.removeValue(forKey: uuid) {
            try? call.terminate()
        } else {
            await endCall()
        }
    }

    // MARK: - Core lifecycle

    private func createAndStartCore() throws {
#if DEBUG
        LoggingService.Instance.logLevel = .Debug
#endif
        let fileManager = FileManager.default
        let applicationSupport = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("LinphoneWatch", isDirectory: true)
        let cache = try fileManager.url(
            for: .cachesDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("LinphoneWatch", isDirectory: true)
        try fileManager.createDirectory(at: applicationSupport, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: cache, withIntermediateDirectories: true)

        let factory = Factory.Instance
        factory.configDir = applicationSupport.path
        factory.dataDir = applicationSupport.path
        factory.cacheDir = cache.path
        if let frameworks = Bundle.main.privateFrameworksPath {
            factory.mspluginsDir = frameworks
        }
        factory.dataResourcesDir = Bundle.main.resourcePath
        factory.soundResourcesDir = Bundle.main.resourcePath
        factory.ringResourcesDir = Bundle.main.resourcePath

        let delegate = makeCoreDelegate()
        let newCore = try factory.createCore(
            configPath: applicationSupport.appendingPathComponent("linphonerc").path,
            factoryConfigPath: nil,
            systemContext: nil
        )
        newCore.addDelegate(delegate: delegate)

        // The local watchOS SDK can inherit the build machine's Homebrew CA
        // path from its generated factory configuration. That path does not
        // exist on the watch, so point liblinphone at the CA bundle embedded in
        // linphone.framework instead. Prefer IPv4 as well: the watch may
        // resolve an IPv6 SIP endpoint even when its current route is IPv4-only.
        let frameworkRootCA = Bundle.main.privateFrameworksURL?
            .appendingPathComponent("linphone.framework", isDirectory: true)
            .appendingPathComponent("rootca.pem", isDirectory: false)
        if let frameworkRootCA,
           fileManager.fileExists(atPath: frameworkRootCA.path) {
            newCore.rootCa = frameworkRootCA.path
        } else if let bundledRootCA = Bundle.main.url(forResource: "rootca", withExtension: "pem") {
            newCore.rootCa = bundledRootCA.path
        }
        // liblinphone's first-run IPv6 migration otherwise removes use_ipv6
        // during start-up and restores its platform default (IPv6 enabled).
        newCore.config?.setBool(section: "sip", key: "ipv6_migration_done", value: true)
        newCore.config?.setBool(section: "sip", key: "use_ipv6", value: false)
        newCore.ipv6Enabled = false

        // The Realtime bridge accepts SDES-SRTP over RTP/SAVP. Keep the media
        // offer deliberately narrow so liblinphone cannot advertise DTLS/ZRTP,
        // plain RTP, SAVPF, or RFC 5939 alternatives that Asterisk will reject.
        try newCore.setMediaencryption(newValue: .SRTP)
        newCore.mediaEncryptionMandatory = true
        newCore.srtpCryptoSuites = "AES_CM_128_HMAC_SHA1_80,AES_CM_128_HMAC_SHA1_32"
        newCore.avpfMode = .Disabled
        newCore.capabilityNegociationEnabled = false
        newCore.capabilityNegotiationReinviteEnabled = false
        newCore.config?.setBool(
            section: "rtp",
            key: "rtcp_fb_implicit_rtcp_fb",
            value: false
        )
        newCore.config?.setBool(section: "rtp", key: "rtcp_fb_tmmbr_enabled", value: false)
        newCore.config?.setBool(section: "rtp", key: "rtcp_fb_generic_nack_enabled", value: false)
        newCore.callkitEnabled = true
        configureReceiveOnlyVideoCodecs(on: newCore)
        // Plugin reload rebuilds every payload list, so apply the bridge's
        // narrow audio policy only after OpenH264 registration has completed.
        configureBridgeAudioCodecs(on: newCore)

        // Never select a physical camera. A one-frame-per-second black static
        // picture opens the outbound video NAT binding while keeping the call
        // visually one-way from the user's perspective.
        try? newCore.setVideodevice(newValue: "StaticImage: Static picture")
        try? newCore.setStaticpicture(newValue: nil)
        try? newCore.setStaticpicturefps(newValue: 1)
        newCore.videoCaptureEnabled = false
        newCore.videoDisplayEnabled = true
        newCore.videoDisplayFilter = "MSWatchDisplay"
        newCore.nativeVideoWindowId = Unmanaged.passUnretained(videoFrameReceiver).toOpaque()
        if let policy = try? factory.createVideoActivationPolicy() {
            policy.automaticallyInitiate = false
            policy.automaticallyAccept = true
            policy.automaticallyAcceptDirection = .RecvOnly
            newCore.videoActivationPolicy = policy
        }

        // Do not let a persisted account register until Network.framework has
        // reported a route. This also prevents local-address discovery from
        // running against an unavailable watch network during core startup.
        newCore.networkReachable = false
        try newCore.start()
        // Keep this after start as a guard for an existing migrated linphonerc.
        newCore.ipv6Enabled = false
        core = newCore
        coreDelegate = delegate
        WatchMessageRelay.shared.onEvent = { [weak self] event in
            self?.handleRelayEvent(event)
        }
        WatchMessageRelay.shared.activate()
        startIterating()
        startMonitoringNetwork()
        applyPushConfiguration()
    }

    private func startIterating() {
        iterateTimer?.invalidate()
        let timer = Timer(timeInterval: 0.02, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let core = self.core else { return }
                core.iterate()
                self.iterateCount += 1
                if self.iterateCount.isMultiple(of: 25) {
                    self.emitCurrentCall()
                }
            }
        }
        timer.tolerance = 0.004
        RunLoop.main.add(timer, forMode: .common)
        iterateTimer = timer
    }

    private func startMonitoringNetwork() {
        networkMonitor?.cancel()
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let reachable = path.status == .satisfied
            let route: String
            if path.usesInterfaceType(.wifi) {
                route = "Wi-Fi"
            } else if path.usesInterfaceType(.cellular) {
                route = "cellular"
            } else if path.usesInterfaceType(.wiredEthernet) {
                route = "wired"
            } else {
                route = "other"
            }

            Task { @MainActor [weak self] in
                guard let self, let core = self.core else { return }
                print("LinphoneWatch network path: \(path.status), route: \(route)")
                self.networkPathSatisfied = reachable

                // Network.framework can briefly report an unsatisfied path
                // while watchOS changes the active CallKit/audio route. Existing
                // SIP and RTP NWConnections can recover from that transition, but
                // setting Core.networkReachable to false destroys them and leaves
                // the server waiting for its RTP watchdog. Preserve the active
                // call's transports and apply the offline state after it ends.
                let hasActiveCall = self.activeCall != nil || core.currentCall != nil
                if !reachable, hasActiveCall || self.voipNetworkActive {
                    print("LinphoneWatch preserving user-activated transports during advisory path loss")
                    self.voipNetworkActive = true
                    return
                }

                self.voipNetworkActive = reachable
                self.updateRegistrationNetworkState(reachable)
                if reachable {
                    if !core.accountList.isEmpty {
                        self.delegate?.telephonyEngine(self, registrationChanged: .registering)
                    }
                } else if !core.accountList.isEmpty {
                    self.delegate?.telephonyEngine(self, registrationChanged: .ready)
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "com.loctran.linphone.watch.network"))
        networkMonitor = monitor
    }

    private func waitForOutgoingCallNetwork() async throws {
        guard let core, let account = core.defaultAccount else {
            throw WatchTelephonyError.notConfigured
        }

        // CallKit activation and NWPathMonitor do not complete atomically on
        // watchOS. Opening Linphone's TCP socket while the path is still
        // unsatisfied creates a connection that stays pinned to ENETDOWN even
        // after Wi-Fi/cellular becomes usable. Wait for the route first, then
        // create fresh SIP transports by enabling Core reachability.
        let routeTimeout = Date().addingTimeInterval(8)
        while Date() < routeTimeout, !networkPathSatisfied {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        guard networkPathSatisfied else {
            print("LinphoneWatch outgoing call network timed out before a route became available")
            throw WatchTelephonyError.callFailed(
                "The Apple Watch has no usable network connection."
            )
        }

        updateRegistrationNetworkState(true)

        let registrationTimeout = Date().addingTimeInterval(15)
        while Date() < registrationTimeout {
            if account.state == .Ok {
                print("LinphoneWatch outgoing call network is ready")
                return
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }

        let state = account.state
        print("LinphoneWatch outgoing call network timed out: path=\(networkPathSatisfied), registration=\(state)")
        throw WatchTelephonyError.callFailed(
            "SIP registration was not ready. Please try the call again."
        )
    }

    private func prepareMessagingNetwork() async throws {
        guard let core, let account = core.defaultAccount else {
            throw WatchTelephonyError.notConfigured
        }
        if account.state == .Ok { return }

        // NWPathMonitor can remain unsatisfied on a paired Watch until an
        // application transport is started. Treat it as advisory here and let
        // liblinphone's actual registration result determine message readiness.
        voipNetworkActive = true
        delegate?.telephonyEngine(self, registrationChanged: .registering)
        updateRegistrationNetworkState(true)

        let timeout = Date().addingTimeInterval(12)
        while Date() < timeout {
            if account.state == .Ok {
                print("LinphoneWatch messaging network is ready")
                return
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }

        print(
            "LinphoneWatch messaging network timed out: " +
            "path=\(networkPathSatisfied), registration=\(account.state)"
        )
        throw WatchTelephonyError.messagingFailed(
            "SIP messaging could not register. Check the Watch Wi-Fi connection and try again."
        )
    }

    private func updateRegistrationNetworkState(_ reachable: Bool) {
        guard let core else { return }
        core.networkReachable = reachable
        for account in core.accountList {
            guard let params = account.params?.clone(), params.registerEnabled != reachable else { continue }
            params.registerEnabled = reachable
            account.params = params
        }
        if reachable {
            core.refreshRegisters()
        }
    }

    private func makeCoreDelegate() -> CoreDelegateStub {
        CoreDelegateStub(
            onCallStateChanged: { [weak self] _, call, state, message in
                self?.handle(call: call, state: state, message: message)
            },
            onMessageReceived: { [weak self] _, room, _ in
                room.markAsRead()
                self?.refreshConversations()
                self?.emitMessages(for: room)
            },
            onMessageSent: { [weak self] _, room, _ in
                self?.refreshConversations()
                self?.emitMessages(for: room)
            },
            onChatRoomRead: { [weak self] _, room in
                self?.refreshConversations()
                self?.emitMessages(for: room)
            },
            onChatRoomStateChanged: { [weak self] _, _, _ in
                self?.refreshConversations()
            },
            onAccountRegistrationStateChanged: { [weak self] _, _, state, message in
                self?.handle(registration: state, message: message)
            }
        )
    }

    // MARK: - Account and push registration

    private func configure(account: WatchSIPAccount) throws {
        guard let core else { throw WatchTelephonyError.sdkNotAvailable }
        guard !account.username.isEmpty, !account.domain.isEmpty else {
            throw WatchTelephonyError.notConfigured
        }

        delegate?.telephonyEngine(self, registrationChanged: .ready)
        core.clearAccounts()
        core.clearAllAuthInfo()

        let identity = try Factory.Instance.createAddress(addr: account.address)
        let server = try Factory.Instance.createAddress(addr: "sip:\(account.domain)")
        let transport = transportType(account.transport)
        try server.setTransport(newValue: transport)

        let auth = try Factory.Instance.createAuthInfo(
            username: account.username,
            userid: nil,
            passwd: account.password,
            ha1: nil,
            realm: nil,
            domain: account.domain
        )
        core.addAuthInfo(info: auth)

        let params = try core.createAccountParams()
        try params.setIdentityaddress(newValue: identity)
        try params.setServeraddress(newValue: server)
        params.transport = transport
        params.avpfMode = .Disabled
        let natPolicy = try core.createNatPolicy()
        natPolicy.stunServer = "stun.linphone.org"
        natPolicy.stunEnabled = true
        natPolicy.iceEnabled = true
        natPolicy.turnEnabled = false
        params.natPolicy = natPolicy
        params.registerEnabled = voipNetworkActive
        params.pushNotificationAllowed = pendingVoIPToken != nil
        params.remotePushNotificationAllowed = false
        configurePush(params.pushNotificationConfig)

        let linphoneAccount = try core.createAccount(params: params)
        try core.addAccount(account: linphoneAccount)
        core.defaultAccount = linphoneAccount
        WatchMessageRelay.shared.localAddress = identity.asStringUriOnly()
    }

    private func transportType(_ value: String) -> TransportType {
        switch value.uppercased() {
        case "UDP": return .Udp
        case "TCP": return .Tcp
        default: return .Tls
        }
    }

    private func applyPushConfiguration() {
        guard let core else { return }
        configurePush(core.pushNotificationConfig)

        for account in core.accountList {
            guard let params = account.params?.clone() else { continue }
            params.pushNotificationAllowed = pendingVoIPToken != nil
            params.remotePushNotificationAllowed = false
            configurePush(params.pushNotificationConfig)
            account.params = params
        }
    }

    private func configurePush(_ config: PushNotificationConfig?) {
        guard let config else { return }
        let token = pendingVoIPToken?.map { String(format: "%02X", $0) }.joined()
        config.voipToken = token
        config.prid = token
        config.bundleIdentifier = Bundle.main.bundleIdentifier
        if let teamID = Bundle.main.object(forInfoDictionaryKey: "APNS_TEAM_ID") as? String,
           !teamID.isEmpty,
           !teamID.contains("$(") {
            config.teamId = teamID
        }
#if DEBUG
        config.provider = "apns.dev"
#else
        config.provider = "apns"
#endif
    }

    private func handle(registration state: RegistrationState, message: String) {
        print("LinphoneWatch SIP registration: \(state), \(message)")
        let mapped: WatchRegistrationState
        switch state {
        case .Progress, .Refreshing:
            mapped = voipNetworkActive ? .registering : .ready
        case .Ok:
            mapped = .registered
        case .Failed:
            mapped = voipNetworkActive
                ? .failed(message.isEmpty ? "SIP registration failed." : message)
                : .ready
        case .None, .Cleared:
            mapped = core?.accountList.isEmpty == false
                ? (voipNetworkActive ? .registering : .ready)
                : .notConfigured
        }
        delegate?.telephonyEngine(self, registrationChanged: mapped)
        refreshConversations()
    }

    // MARK: - Calls

    private func configureBridgeAudioCodecs(on core: Core) {
        let bridgeCodecs = Set(["PCMU", "PCMA", "G722", "TELEPHONE-EVENT"])

        for payload in core.audioPayloadTypes {
            let codec = payload.mimeType
                .uppercased()
                .replacingOccurrences(of: ".", with: "")
            let shouldEnable = bridgeCodecs.contains(codec)
            let result = payload.enable(enabled: shouldEnable)
            print(
                "LinphoneWatch audio codec \(payload.mimeType): " +
                "\(shouldEnable ? "enabled" : "disabled") (result \(result))"
            )
        }
    }

    private func configureReceiveOnlyVideoCodecs(on core: Core) {
        guard let corePointer = core.getCobject,
              let mediaFactory = watchLinphoneCoreGetMediaFactory(corePointer) else {
            print("LinphoneWatch could not access the media factory for OpenH264")
            return
        }

        watchOpenH264Initialize(mediaFactory)
        core.reloadMsPlugins(path: nil)

        var h264Available = false
        for payload in core.videoPayloadTypes {
            let isH264 = payload.mimeType.caseInsensitiveCompare("H264") == .orderedSame
            if isH264 { h264Available = true }
            let result = payload.enable(enabled: isH264)
            print(
                "LinphoneWatch video codec \(payload.mimeType): " +
                "\(isH264 ? "enabled" : "disabled") (result \(result))"
            )
        }
        print("LinphoneWatch H264 SDP capability: \(h264Available ? "ready" : "unavailable")")
    }

    private func applyBridgeMediaPolicy(to params: CallParams) {
        params.mediaEncryption = .SRTP
        params.avpfEnabled = false
        params.capabilityNegotiationsEnabled = false
        params.capabilityNegotiationReinviteEnabled = false
    }

    private func applyReceiveOnlyVideo(enabled: Bool, to params: CallParams) {
        applyBridgeMediaPolicy(to: params)
        core?.videoCaptureEnabled = enabled
        core?.videoDisplayEnabled = enabled
        params.videoEnabled = enabled
        // The source is always the black StaticImage device, never a camera.
        // SendRecv is needed so symmetric RTP can discover the Watch's mapped
        // video port; pure RecvOnly receives zero packets behind this NAT.
        params.videoDirection = enabled ? .SendRecv : .Inactive
    }

    private func handle(call: Call, state: Call.State, message: String) {
        print("LinphoneWatch call state: \(state), \(message)")
        switch state {
        case .IncomingReceived, .PushIncomingReceived, .IncomingEarlyMedia:
            activeCall = call
            remoteVideoRequested = true
            emit(call: call, state: .incoming)
            if let uuid = pendingSystemAnswer {
                pendingSystemAnswer = nil
                systemCallUUIDs[uuid] = call
                Task { try? await self.acceptIncomingCall() }
            }

        case .UpdatedByRemote, .EarlyUpdatedByRemote:
            activeCall = call
            if let params = try? core?.createCallParams(call: call) {
                applyReceiveOnlyVideo(enabled: remoteVideoRequested, to: params)
                try? call.acceptUpdate(params: params)
            }
            emit(call: call, state: .connected)

        case .OutgoingInit, .OutgoingProgress, .OutgoingRinging, .OutgoingEarlyMedia, .EarlyUpdating:
            activeCall = call
            emit(call: call, state: .outgoing)

        case .Connected, .StreamsRunning, .Pausing, .Paused, .Resuming, .PausedByRemote, .Updating:
            activeCall = call
            call.microphoneMuted = muted
            emit(call: call, state: .connected)

        case .Error:
            activeCall = call
            emit(call: call, state: .failed(message.isEmpty ? "Call failed." : message))

        case .End, .Released:
            if activeCall?.getCobject == call.getCobject {
                activeCall = nil
            }
            systemCallUUIDs = systemCallUUIDs.filter { $0.value.getCobject != call.getCobject }
            delegate?.telephonyEngine(self, callChanged: nil)
            if !networkPathSatisfied {
                voipNetworkActive = false
                updateRegistrationNetworkState(false)
                if core?.accountList.isEmpty == false {
                    delegate?.telephonyEngine(self, registrationChanged: .ready)
                }
            }

        case .Idle, .Referred:
            activeCall = call
            emit(call: call, state: .idle)
        }
    }

    private func emitCurrentCall() {
        guard let call = activeCall ?? core?.currentCall else { return }
        emit(call: call, state: mappedCallState(call.state))
    }

    private func emit(call: Call, state: WatchCallState) {
        delegate?.telephonyEngine(self, callChanged: makeActiveCall(from: call, state: state))
    }

    private func makeActiveCall(from call: Call, state: WatchCallState) -> WatchActiveCall {
        let address = call.remoteAddress
        let peer = address?.asStringUriOnly() ?? "SIP call"
        return WatchActiveCall(
            peerAddress: peer,
            displayName: displayName(for: address),
            state: state,
            isMuted: muted,
            isSpeakerEnabled: speakerEnabled,
            isRemoteVideoEnabled: remoteVideoRequested && (call.currentParams?.videoEnabled ?? true),
            duration: TimeInterval(call.duration)
        )
    }

    private func mappedCallState(_ state: Call.State) -> WatchCallState {
        switch state {
        case .IncomingReceived, .PushIncomingReceived, .IncomingEarlyMedia:
            return .incoming
        case .OutgoingInit, .OutgoingProgress, .OutgoingRinging, .OutgoingEarlyMedia, .EarlyUpdating:
            return .outgoing
        case .Connected, .StreamsRunning, .Pausing, .Paused, .Resuming, .PausedByRemote, .UpdatedByRemote, .Updating, .EarlyUpdatedByRemote:
            return .connected
        case .Error:
            return .failed("Call failed.")
        case .End, .Released:
            return .ended
        case .Idle, .Referred:
            return .idle
        }
    }

    // MARK: - Messaging

    private func refreshConversations() {
        guard let core else { return }
        var rooms = core.chatRooms.filter { !$0.isEmpty }
        let liveRoomKeys = Set(rooms.map(roomKey))
        rooms.append(contentsOf: roomsByConversationID.values.filter {
            $0.isEmpty && !liveRoomKeys.contains(roomKey($0))
        })
        var conversations: [WatchConversation] = []
        var liveRooms: [UUID: ChatRoom] = [:]

        for room in rooms {
            let conversation = trackConversation(room, emptyPreview: "New conversation")
            liveRooms[conversation.id] = room
            conversations.append(conversation)
        }

        roomsByConversationID = liveRooms
        conversations.sort { lhs, rhs in
            let left = roomsByConversationID[lhs.id]?.lastUpdateTime ?? 0
            let right = roomsByConversationID[rhs.id]?.lastUpdateTime ?? 0
            return left > right
        }
        delegate?.telephonyEngine(self, conversationsChanged: conversations)
    }

    private func trackConversation(
        _ room: ChatRoom,
        emptyPreview: String
    ) -> WatchConversation {
        let key = roomKey(room)
        let id = conversationIDsByRoomKey[key] ?? UUID()
        let peerAddress = room.peerAddress?.asStringUriOnly() ?? key
        let relayedMessages = relayedMessagesByPeer[canonicalAddress(peerAddress)] ?? []
        conversationIDsByRoomKey[key] = id
        roomsByConversationID[id] = room
        peerAddressesByConversationID[id] = peerAddress

        return WatchConversation(
            id: id,
            peerAddress: peerAddress,
            displayName: displayName(for: room.peerAddress),
            preview: mostRecentPreview(
                sdkMessage: room.lastMessageInHistory,
                relayedMessages: relayedMessages,
                fallback: emptyPreview
            ),
            unreadCount: room.unreadMessagesCount
        )
    }

    private func emitMessages(for room: ChatRoom) {
        let key = roomKey(room)
        let id = conversationIDsByRoomKey[key] ?? UUID()
        conversationIDsByRoomKey[key] = id
        roomsByConversationID[id] = room
        if let peerAddress = room.peerAddress?.asStringUriOnly() {
            peerAddressesByConversationID[id] = peerAddress
        }
        delegate?.telephonyEngine(self, messagesChanged: combinedMessages(in: room), for: id)
    }

    private func combinedMessages(in room: ChatRoom) -> [WatchMessage] {
        let sdkMessages = mappedMessages(in: room)
        guard let peerAddress = room.peerAddress?.asStringUriOnly() else { return sdkMessages }
        let relayedMessages = relayedMessagesByPeer[canonicalAddress(peerAddress)] ?? []
        return mergeMessages(sdkMessages + relayedMessages)
    }

    private func mappedMessages(in room: ChatRoom) -> [WatchMessage] {
        room.getHistory(nbMessage: 100).compactMap { message in
            guard let text = message.utf8Text, !text.isEmpty else { return nil }
            let key = messageKey(message)
            let id = messageIDsByKey[key] ?? UUID()
            messageIDsByKey[key] = id
            return WatchMessage(
                id: id,
                direction: message.isOutgoing ? .outgoing : .incoming,
                text: text,
                timestamp: Date(timeIntervalSince1970: TimeInterval(message.time)),
                deliveryState: deliveryState(message.state)
            )
        }
    }

    private func deliveryState(_ state: ChatMessage.State) -> WatchMessage.DeliveryState {
        switch state {
        case .Displayed:
            return .read
        case .Delivered, .DeliveredToUser, .FileTransferDone:
            return .delivered
        case .NotDelivered, .FileTransferError:
            return .failed
        case .Idle, .InProgress, .FileTransferInProgress, .PendingDelivery, .FileTransferCancelling, .Queued:
            return .sending
        }
    }

    private func roomKey(_ room: ChatRoom) -> String {
        room.peerAddress?.asStringUriOnly() ?? room.identifier ?? "room-\(ObjectIdentifier(room))"
    }

    private func messageKey(_ message: ChatMessage) -> String {
        if !message.messageId.isEmpty { return message.messageId }
        return "\(message.time)-\(message.isOutgoing)-\(message.utf8Text ?? "")"
    }

    private func handleRelayEvent(_ event: WatchMessageRelay.Event) {
        switch event {
        case .status(let messageID, let state, let error):
            updateRelayedMessage(messageID, state: state)
            if let room = room(containingRelayedMessage: messageID) {
                emitMessages(for: room)
            }
            refreshConversations()
            if let error, !error.isEmpty {
                print("LinphoneWatch message relay failed: \(error)")
            }

        case .incoming(let message):
            guard recipientMatchesLocalAccount(message.recipientAddress) else { return }
            do {
                let room = try localRoom(for: message.peerAddress)
                appendRelayedMessage(
                    WatchMessage(
                        id: message.id,
                        direction: .incoming,
                        text: message.text,
                        timestamp: message.timestamp,
                        deliveryState: .delivered
                    ),
                    peerAddress: message.peerAddress
                )
                emitMessages(for: room)
                refreshConversations()
            } catch {
                print("LinphoneWatch could not store relayed message: \(error.localizedDescription)")
            }
        }
    }

    private func localRoom(for peerAddress: String) throws -> ChatRoom {
        guard let core, let account = core.defaultAccount else {
            throw WatchTelephonyError.notConfigured
        }
        let peer = try Factory.Instance.createAddress(addr: peerAddress)
        let params = try core.createConferenceParams(conference: nil)
        params.chatEnabled = true
        params.groupEnabled = false
        params.account = account
        params.securityLevel = .None
        params.chatParams?.backend = .Basic

        let participants = [peer]
        if let room = core.searchChatRoom(
            params: params,
            localAddr: account.params?.identityAddress,
            remoteAddr: nil,
            participants: participants
        ) {
            _ = trackConversation(room, emptyPreview: "New conversation")
            return room
        }
        let room = try core.createChatRoom(params: params, participants: participants)
        _ = trackConversation(room, emptyPreview: "New conversation")
        return room
    }

    private func appendRelayedMessage(_ message: WatchMessage, peerAddress: String) {
        let peerKey = canonicalAddress(peerAddress)
        var messages = relayedMessagesByPeer[peerKey] ?? []
        if let existing = messages.firstIndex(where: { $0.id == message.id }) {
            messages[existing] = message
        } else {
            messages.append(message)
        }
        relayedMessagesByPeer[peerKey] = Array(messages.sorted { $0.timestamp < $1.timestamp }.suffix(200))
        persistRelayedMessages()
    }

    private func updateRelayedMessage(_ messageID: UUID, state: WatchMessage.DeliveryState) {
        for key in relayedMessagesByPeer.keys {
            guard let index = relayedMessagesByPeer[key]?.firstIndex(where: { $0.id == messageID }) else {
                continue
            }
            relayedMessagesByPeer[key]?[index].deliveryState = state
            persistRelayedMessages()
            return
        }
    }

    private func room(containingRelayedMessage messageID: UUID) -> ChatRoom? {
        guard let peerKey = relayedMessagesByPeer.first(where: { entry in
            entry.value.contains(where: { $0.id == messageID })
        })?.key else { return nil }
        return roomsByConversationID.first(where: { entry in
            guard let peer = peerAddressesByConversationID[entry.key] else { return false }
            return canonicalAddress(peer) == peerKey
        })?.value
    }

    private func persistRelayedMessages() {
        guard let data = try? JSONEncoder().encode(relayedMessagesByPeer) else { return }
        UserDefaults.standard.set(data, forKey: relayedMessagesStorageKey)
    }

    private func mergeMessages(_ messages: [WatchMessage]) -> [WatchMessage] {
        var merged: [WatchMessage] = []
        for message in messages.sorted(by: { $0.timestamp < $1.timestamp }) {
            if let duplicate = merged.firstIndex(where: {
                $0.direction == message.direction
                    && $0.text == message.text
                    && abs($0.timestamp.timeIntervalSince(message.timestamp)) < 2
            }) {
                if deliveryRank(message.deliveryState) > deliveryRank(merged[duplicate].deliveryState) {
                    merged[duplicate].deliveryState = message.deliveryState
                }
            } else {
                merged.append(message)
            }
        }
        return merged
    }

    private func deliveryRank(_ state: WatchMessage.DeliveryState) -> Int {
        switch state {
        case .failed: return 0
        case .sending: return 1
        case .delivered: return 2
        case .read: return 3
        }
    }

    private func mostRecentPreview(
        sdkMessage: ChatMessage?,
        relayedMessages: [WatchMessage],
        fallback: String
    ) -> String {
        guard let relay = relayedMessages.max(by: { $0.timestamp < $1.timestamp }) else {
            return sdkMessage?.utf8Text ?? fallback
        }
        guard let sdkMessage else { return relay.text }
        let sdkDate = Date(timeIntervalSince1970: TimeInterval(sdkMessage.time))
        return relay.timestamp > sdkDate ? relay.text : (sdkMessage.utf8Text ?? fallback)
    }

    private func canonicalAddress(_ address: String) -> String {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.hasPrefix("sip:") ? String(trimmed.dropFirst(4)) : trimmed
    }

    private func recipientMatchesLocalAccount(_ recipient: String) -> Bool {
        guard let local = core?.defaultAccount?.params?.identityAddress?.asStringUriOnly() else {
            return false
        }
        return canonicalAddress(local) == canonicalAddress(recipient)
    }

    private func displayName(for address: Address?) -> String {
        guard let address else { return "SIP caller" }
        if let displayName = address.displayName, !displayName.isEmpty { return displayName }
        if let username = address.username, !username.isEmpty { return username }
        return address.asStringUriOnly()
    }

    private func pushValue(named key: String, in payload: [AnyHashable: Any]) -> String? {
        if let value = payload[key] as? String { return value }
        for value in payload.values {
            if let nested = value as? [AnyHashable: Any],
               let result = pushValue(named: key, in: nested) {
                return result
            }
        }
        return nil
    }
}
