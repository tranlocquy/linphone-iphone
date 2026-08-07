import CallKit
import AVFAudio
import Foundation
import PushKit
import WatchKit

final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    private struct PendingOutgoingCall {
        let address: String
        let remoteVideo: Bool
    }

    private let pushRegistry = PKPushRegistry(queue: .main)
    private let callProvider: CXProvider
    private let callController = CXCallController()
    private weak var store: WatchTelephonyStore?
    private var pendingToken: Data?
    private var pendingOutgoingCalls: [UUID: PendingOutgoingCall] = [:]
    private var activeSystemCallUUID: UUID?

    override init() {
        let configuration = CXProviderConfiguration()
        configuration.supportsVideo = true
        configuration.maximumCallsPerCallGroup = 1
        configuration.supportedHandleTypes = [.generic, .phoneNumber]
        callProvider = CXProvider(configuration: configuration)
        super.init()
        pushRegistry.delegate = self
        pushRegistry.desiredPushTypes = [.voIP]
        callProvider.setDelegate(self, queue: .main)
    }

    @MainActor
    func attach(store: WatchTelephonyStore) {
        self.store = store
        store.attach(systemCallCoordinator: self)
        if let pendingToken {
            Task { await store.updateVoIPPushToken(pendingToken) }
            self.pendingToken = nil
        }
    }
}

extension WatchAppDelegate: PKPushRegistryDelegate {
    func pushRegistry(_ registry: PKPushRegistry, didUpdate pushCredentials: PKPushCredentials, for type: PKPushType) {
        guard type == .voIP else { return }
        if let store {
            Task { await store.updateVoIPPushToken(pushCredentials.token) }
        } else {
            pendingToken = pushCredentials.token
        }
    }

    func pushRegistry(
        _ registry: PKPushRegistry,
        didReceiveIncomingPushWith payload: PKPushPayload,
        for type: PKPushType,
        completion: @escaping () -> Void
    ) {
        guard type == .voIP, let store else {
            completion()
            return
        }

        Task {
            defer { completion() }
            let uuid = UUID()
            do {
                let update = CXCallUpdate()
                // The watch receives the caller's video but never transmits a
                // local camera stream.
                update.hasVideo = true
                update.remoteHandle = CXHandle(type: .generic, value: payload.dictionaryPayload["from"] as? String ?? "SIP call")
                activeSystemCallUUID = uuid
                try await reportNewIncomingCall(uuid: uuid, update: update)
                // CallKit must activate the VoIP call before liblinphone opens
                // its SIP socket; watchOS blocks low-level networking while idle.
                _ = try await store.handleIncomingVoIPPush(payload.dictionaryPayload)
            } catch {
                callProvider.reportCall(with: uuid, endedAt: Date(), reason: .failed)
                if activeSystemCallUUID == uuid { activeSystemCallUUID = nil }
                // Completing promptly lets PushKit end the background delivery.
            }
        }
    }

    func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
        guard type == .voIP else { return }
        if let store { Task { await store.updateVoIPPushToken(nil) } }
    }

    private func reportNewIncomingCall(uuid: UUID, update: CXCallUpdate) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            callProvider.reportNewIncomingCall(with: uuid, update: update) { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
    }
}

extension WatchAppDelegate: CXProviderDelegate {
    func providerDidReset(_ provider: CXProvider) {
        pendingOutgoingCalls.removeAll()
        activeSystemCallUUID = nil
        if let store { Task { await store.endEngineCall() } }
    }

    func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        guard let store,
              let pendingCall = pendingOutgoingCalls.removeValue(forKey: action.callUUID) else {
            action.fail()
            return
        }

        activeSystemCallUUID = action.callUUID
        provider.reportOutgoingCall(with: action.callUUID, startedConnectingAt: Date())
        store.configureSystemAudioSession()
        // Fulfilling the CallKit action activates watchOS's VoIP networking
        // allowance. Linphone may only open its SIP/RTP sockets after this.
        action.fulfill()

        Task {
            do {
                try await store.startSystemOutgoingCall(
                    to: pendingCall.address,
                    remoteVideo: pendingCall.remoteVideo
                )
            } catch {
                provider.reportCall(with: action.callUUID, endedAt: Date(), reason: .failed)
                if activeSystemCallUUID == action.callUUID { activeSystemCallUUID = nil }
                store.lastError = error.localizedDescription
            }
        }
    }

    func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        guard let store else {
            action.fail()
            return
        }
        store.configureSystemAudioSession()
        Task {
            do {
                try await store.answerSystemCall(uuid: action.callUUID)
                action.fulfill()
            } catch {
                action.fail()
            }
        }
    }

    func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        pendingOutgoingCalls.removeValue(forKey: action.callUUID)
        if activeSystemCallUUID == action.callUUID { activeSystemCallUUID = nil }
        guard let store else {
            action.fulfill()
            return
        }
        Task {
            await store.endSystemCall(uuid: action.callUUID)
            action.fulfill()
        }
    }

    func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        print("LinphoneWatch CallKit audio session activated")
        store?.setSystemAudioSessionActive(true)
    }

    func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        print("LinphoneWatch CallKit audio session deactivated")
        store?.setSystemAudioSessionActive(false)
    }
}

extension WatchAppDelegate: WatchSystemCallCoordinating {
    @MainActor
    func requestStartCall(to address: String, remoteVideo: Bool) async throws {
        let uuid = UUID()
        pendingOutgoingCalls[uuid] = PendingOutgoingCall(
            address: address,
            remoteVideo: remoteVideo
        )

        let handle = CXHandle(type: .generic, value: address)
        let action = CXStartCallAction(call: uuid, handle: handle)
        // The Watch never transmits camera video. Advertising this as a
        // two-way CallKit video call can prevent watchOS from activating the
        // VoIP audio/network session at all. Start an audio CallKit call, then
        // let liblinphone negotiate the requested receive-only video stream in
        // SIP once the networking allowance is active.
        action.isVideo = false
        do {
            try await request(CXTransaction(action: action))
        } catch {
            pendingOutgoingCalls.removeValue(forKey: uuid)
            throw error
        }
    }

    @MainActor
    func requestEndCall() async {
        guard let uuid = activeSystemCallUUID else {
            await store?.endEngineCall()
            return
        }
        do {
            try await request(CXTransaction(action: CXEndCallAction(call: uuid)))
        } catch {
            await store?.endSystemCall(uuid: uuid)
            callProvider.reportCall(with: uuid, endedAt: Date(), reason: .failed)
            activeSystemCallUUID = nil
        }
    }

    @MainActor
    func reportEngineCallConnected() {
        guard let uuid = activeSystemCallUUID else { return }
        callProvider.reportOutgoingCall(with: uuid, connectedAt: Date())
    }

    @MainActor
    func reportEngineCallEnded() {
        guard let uuid = activeSystemCallUUID else { return }
        activeSystemCallUUID = nil
        callProvider.reportCall(with: uuid, endedAt: Date(), reason: .remoteEnded)
    }

    private func request(_ transaction: CXTransaction) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            callController.request(transaction) { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
    }
}
