/*
 * Copyright (c) 2010-2023 Belledonne Communications SARL.
 *
 * This file is part of linphone-iphone
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program. If not, see <http://www.gnu.org/licenses/>.
 */

import SwiftUI
import linphonesw
import UserNotifications
import Intents
import PushKit
@preconcurrency import WatchConnectivity

let accountTokenNotification = Notification.Name("AccountCreationTokenReceived")
var displayedChatroomPeerAddr: String?

class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
	
	var launchNotificationCallId: String?
	var launchNotificationPeerAddr: String?
	var launchNotificationLocalAddr: String?
	
	var coreContext: CoreContext?
 	var navigationManager: NavigationManager?
	
	func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
		let tokenStr = deviceToken.map { String(format: "%02.2hhx", $0) }.joined()
		Log.info("Received remote push token : \(tokenStr)")
		if let coreContext = coreContext {
			coreContext.doOnCoreQueue { core in
				Log.info("Forwarding remote push token to core")
				core.didRegisterForRemotePushWithStringifiedToken(deviceTokenStr: tokenStr + ":remote")
			}
		}
	}
	
	func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
		Log.error("Failed to register for push notifications : \(error.localizedDescription)")
	}
	
	func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any], fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
		Log.info("Received background push notification, payload = \(userInfo.description)")
		let creationToken = (userInfo["customPayload"] as? NSDictionary)?["token"] as? String
		if let creationToken = creationToken {
			NotificationCenter.default.post(name: accountTokenNotification, object: nil, userInfo: ["token": creationToken])
		}
		
		completionHandler(UIBackgroundFetchResult.newData)
	}
					 
	func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
		// Set up notifications
		UNUserNotificationCenter.current().delegate = self
		PhoneWatchMessageRelay.shared.start()

		return true
	}
	
	// Called when the user interacts with the notification
	func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
		let userInfo = response.notification.request.content.userInfo
		
		if let callId = userInfo["CallId"] as? String, let peerAddr = userInfo["peer_addr"] as? String, let localAddr = userInfo["local_addr"] as? String {
			if self.navigationManager != nil {
				self.navigationManager!.selectedCallId = callId
				self.navigationManager!.peerAddr = peerAddr
				self.navigationManager!.localAddr = localAddr
			} else {
				launchNotificationCallId = callId
				launchNotificationPeerAddr = peerAddr
				launchNotificationLocalAddr = localAddr
			}
		}
		
		completionHandler()
	}
	
	// Display notifications on foreground
	func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
		let userInfo = notification.request.content.userInfo
		Log.info("Received push notification in foreground, payload= \(userInfo)")
		
		let strPeerAddr = userInfo["peer_addr"] as? String
		if strPeerAddr == nil {
			completionHandler([.banner, .sound])
		} else {
			// Only display notification if we're not in the chatroom they come from
			if displayedChatroomPeerAddr != strPeerAddr {
				if let coreContext = coreContext {
					coreContext.doOnCoreQueue { core in
						let nilParams: ConferenceParams? = nil
						if 	let peerAddr = try? Factory.Instance.createAddress(addr: strPeerAddr!)
								, let chatroom = core.searchChatRoom(params: nilParams, localAddr: nil, remoteAddr: peerAddr, participants: nil), chatroom.muted {
							Log.info("message comes from a muted chatroom, ignore it")
							return
						}
						completionHandler([.banner, .sound])
					}
				}
			}
		}
	}
	
	func application(_ application: UIApplication,
					 continue userActivity: NSUserActivity,
					 restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void) -> Bool {
		
		guard let interaction = userActivity.interaction,
			  let intent = interaction.intent as? INStartCallIntent,
			  let person = intent.contacts?.first,
			  let number = person.personHandle?.value else { return false }

		let isVideo = intent.callCapability == .videoCall
		
		Log.info("[AppDelegate][INStartCallIntent] Generic call intent received for number: \(number) isVideo: \(isVideo)")

		CoreContext.shared.doOnCoreQueue { core in
			if let address = core.interpretUrl(url: number, applyInternationalPrefix: LinphoneUtils.applyInternationalPrefix(core: core)) {
				TelecomManager.shared.doCallOrJoinConf(address: address, isVideo: isVideo)
			}
		}
		
		return true
	}
	
	func applicationWillTerminate(_ application: UIApplication) {
		Log.info("IOS applicationWillTerminate")
		if let coreContext = coreContext {
			coreContext.doOnCoreQueue(synchronous: true) { core in
				Log.info("applicationWillTerminate - Stopping linphone core")
				MagicSearchSingleton.shared.destroyMagicSearch()
				if core.globalState != GlobalState.Off {
					core.stop()
				} else {
					Log.info("applicationWillTerminate - Core already stopped")
				}
			}
		}
	}
}

@main
struct LinphoneApp: App {
	@UIApplicationDelegateAdaptor(AppDelegate.self) var delegate

	@State private var configAvailable = AppServices.configIfAvailable != nil
	private let earlyPushDelegate = EarlyPushkitDelegate()
	private let voipRegistry = PKPushRegistry(queue: coreQueue)

	init() {
#if DEBUG
		LinphoneApp.applyUITestMDMConfigIfNeeded()
#endif
		if !configAvailable {
			voipRegistry.delegate = earlyPushDelegate
			voipRegistry.desiredPushTypes = [.voIP]
			waitForConfig()
		} else {
			let _ = CoreContext.shared
		}
	}

#if DEBUG
	/// UI-test hook: reads `UITEST_MDM_CONFIG` (JSON) or `UITEST_MDM_CONFIG_CLEAR=1` from
	/// the launch environment and writes it to the managed config key before MDMManager runs.
	/// Only active in DEBUG builds.
	private static func applyUITestMDMConfigIfNeeded() {
		let env = ProcessInfo.processInfo.environment
		let key = "com.apple.configuration.managed"
		if env["UITEST_MDM_CONFIG_CLEAR"] == "1" {
			UserDefaults.standard.removeObject(forKey: key)
			return
		}
		guard let json = env["UITEST_MDM_CONFIG"],
			  let data = json.data(using: .utf8),
			  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
			return
		}
		UserDefaults.standard.set(dict, forKey: key)
	}
#endif

	var body: some Scene {
		WindowGroup {
			if configAvailable {
				AppView(delegate: delegate)
			} else {
				SplashScreen(showSpinner: true)
					.onAppear {
						waitForConfig()
				}
			}
		}
	}

	private func waitForConfig() {
		if AppServices.configIfAvailable != nil {
			let _ = CoreContext.shared
			configAvailable = true
		} else {
			Log.warn("AppServices.config not available yet, retrying in 1s...")
			DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
				waitForConfig()
			}
		}
	}
}

struct AppView: View {
	@Environment(\.scenePhase) var scenePhase
	let delegate: AppDelegate

	@StateObject private var coreContext = CoreContext.shared
	@StateObject private var navigationManager = NavigationManager()
	@StateObject private var telecomManager = TelecomManager.shared
	@StateObject private var sharedMainViewModel = SharedMainViewModel.shared

	var body: some View {
		RootView(
			coreContext: coreContext,
			telecomManager: telecomManager,
			sharedMainViewModel: sharedMainViewModel,
			navigationManager: navigationManager,
			appDelegate: delegate
		)
		.environmentObject(coreContext)
		.environmentObject(navigationManager)
		.environmentObject(telecomManager)
		.environmentObject(sharedMainViewModel)
		.onChange(of: scenePhase) { newPhase in
			if !telecomManager.callInProgress {
				switch newPhase {
				case .active:
					Log.info("Entering foreground")
					coreContext.onEnterForeground()
				case .background:
					Log.info("Entering background")
					coreContext.onEnterBackground()
				default:
					break
				}
			}
		}
	}
}

struct RootView: View {
	@ObservedObject var coreContext: CoreContext
	@ObservedObject var telecomManager: TelecomManager
	@ObservedObject var sharedMainViewModel: SharedMainViewModel
	@ObservedObject var navigationManager: NavigationManager
	@State private var pendingURL: URL?
	let appDelegate: AppDelegate

	var body: some View {
		Group {
			if coreContext.coreHasStartedOnce {
				if showWelcome {
					ZStack {
						WelcomeView()
						ToastView().zIndex(3)
					}
					.onAppear {
						appDelegate.coreContext = coreContext
					}
				} else if showAssistant {
					ZStack {
						AssistantView()
						ToastView().zIndex(3)
					}
					.onAppear {
						appDelegate.coreContext = coreContext
					}
					
					if coreContext.coreIsStarted {
						   VStack {} // Force trigger .onAppear
							   .onAppear {
								   if let url = pendingURL {
									   URIHandler.handleURL(url: url)
									   pendingURL = nil
								   }
							   }
					   }
				} else {
					ZStack {
						MainViewSwitcher(
							coreContext: coreContext,
							navigationManager: navigationManager,
							sharedMainViewModel: sharedMainViewModel,
							pendingURL: $pendingURL,
							appDelegate: appDelegate
						)
						
						if coreContext.coreIsStarted {
							VStack {} // Force trigger .onAppear
								.onAppear {
									if let url = pendingURL {
										URIHandler.handleURL(url: url)
										pendingURL = nil
									}
								}
						}
					}
				}
			} else {
				SplashScreen()
			}
		}
		.onOpenURL { url in
			if SharedMainViewModel.shared.displayedConversation != nil && url.absoluteString.contains("linphone-message://") {
				SharedMainViewModel.shared.displayedConversation = nil
			}
			if coreContext.coreIsStarted {
				URIHandler.handleURL(url: url)
			} else {
				pendingURL = url
			}
		}
		.onContinueUserActivity("INStartCallIntent") { activity in
			guard let interaction = activity.interaction,
				  let intent = interaction.intent as? INStartCallIntent,
				  let person = intent.contacts?.first,
				  let number = person.personHandle?.value else { return }
			
			let isVideo = intent.callCapability == .videoCall
			
			Log.info("[INStartCallIntent] Generic call intent received for number: \(number) isVideo: \(isVideo)")
			
			coreContext.doOnCoreQueue { core in
				if let address = core.interpretUrl(url: number, applyInternationalPrefix: LinphoneUtils.applyInternationalPrefix(core: core)) {
					telecomManager.doCallOrJoinConf(address: address, isVideo: isVideo)
				}
			}
		}
	}
	
	
	var showWelcome: Bool {
		!sharedMainViewModel.welcomeViewDisplayed
	}

	var showAssistant: Bool {
		(coreContext.codeScannerIsOpen && coreContext.accounts.isEmpty)
		|| (coreContext.coreIsStarted && coreContext.accounts.isEmpty)
		|| sharedMainViewModel.displayProfileMode
	}
}

struct MainViewSwitcher: View {
	let coreContext: CoreContext
	let navigationManager: NavigationManager
	let sharedMainViewModel: SharedMainViewModel
	@Binding var pendingURL: URL?
	let appDelegate: AppDelegate
	@ObservedObject private var colors = ColorProvider.shared

	var body: some View {
		selectedMainView()
	}
	
	@ViewBuilder
	func selectedMainView() -> some View {
		ContentView()
			.tint(colors.theme.main500)
			.onAppear {
				appDelegate.coreContext = coreContext
				appDelegate.navigationManager = navigationManager
				
				if let callId = appDelegate.launchNotificationCallId,
				   let peerAddr = appDelegate.launchNotificationPeerAddr,
				   let localAddr = appDelegate.launchNotificationLocalAddr {
					navigationManager.openChatRoom(callId: callId, peerAddr: peerAddr, localAddr: localAddr)
				}
			}
	}
}

/// Relays SIP MESSAGE requests for the Watch when watchOS has suspended raw
/// sockets outside a CallKit call. The request is accepted only when this
/// iPhone is registered with the same SIP identity as the Watch.
final class PhoneWatchMessageRelay: NSObject, WCSessionDelegate {
	static let shared = PhoneWatchMessageRelay()

	private var coreDelegate: CoreDelegateStub?
	private var messageDelegates: [String: ChatMessageDelegateStub] = [:]
	private var messageUUIDs: [String: UUID] = [:]

	private override init() {
		super.init()
	}

	func start() {
		guard WCSession.isSupported() else { return }
		let session = WCSession.default
		session.delegate = self
		session.activate()

		CoreContext.shared.doOnCoreQueue { [weak self] core in
			guard let self, self.coreDelegate == nil else { return }
			let delegate = CoreDelegateStub(onMessageReceived: { [weak self] _, room, message in
				self?.forwardIncoming(message: message, room: room)
			})
			self.coreDelegate = delegate
			core.addDelegate(delegate: delegate)
		}
	}

	func session(
		_ session: WCSession,
		activationDidCompleteWith activationState: WCSessionActivationState,
		error: Error?
	) {
		if let error {
			Log.error("[WatchMessageRelay] Activation failed: \(error.localizedDescription)")
		}
	}

	func sessionDidBecomeInactive(_ session: WCSession) {}

	func sessionDidDeactivate(_ session: WCSession) {
		session.activate()
	}

	func session(
		_ session: WCSession,
		didReceiveMessage message: [String: Any],
		replyHandler: @escaping ([String: Any]) -> Void
	) {
		handle(message, reply: replyHandler)
	}

	func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
		handle(userInfo, reply: nil)
	}

	private func handle(
		_ payload: [String: Any],
		reply: (([String: Any]) -> Void)?
	) {
		guard payload["linphoneWatchKind"] as? String == "send",
			  let requestID = payload["requestID"] as? String,
			  let sender = payload["sender"] as? String,
			  let peer = payload["peer"] as? String,
			  let text = payload["text"] as? String,
			  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
			reply?(["ok": false, "error": "The Watch sent an invalid message request."])
			return
		}

		DispatchQueue.main.async { [weak self] in
			guard let self else { return }
			CoreContext.shared.doOnCoreQueue { [weak self] core in
				guard let self else { return }
				guard let account = core.defaultAccount,
					  let identity = account.params?.identityAddress else {
					self.fail(
						requestID: requestID,
						reason: "Sign in to AvatarAI on the paired iPhone to send Watch messages.",
						reply: reply
					)
					return
				}

				do {
					let requestedIdentity = try Factory.Instance.createAddress(addr: sender)
					guard identity.weakEqual(address2: requestedIdentity) else {
						self.fail(
							requestID: requestID,
							reason: "Sign in on the iPhone with the same SIP account used by the Watch.",
							reply: reply
						)
						return
					}
					guard account.state == .Ok else {
						self.fail(
							requestID: requestID,
							reason: "The iPhone SIP account is not connected yet.",
							reply: reply
						)
						return
					}

					let peerAddress = try Factory.Instance.createAddress(addr: peer)
					let params = try core.createConferenceParams(conference: nil)
					params.chatEnabled = true
					params.groupEnabled = false
					params.account = account
					params.securityLevel = .None
					params.chatParams?.backend = .Basic

					let participants = [peerAddress]
					let existingRoom = core.searchChatRoom(
						params: params,
						localAddr: identity,
						remoteAddr: nil,
						participants: participants
					)
					let room: ChatRoom
					if let existingRoom {
						room = existingRoom
					} else {
						room = try core.createChatRoom(params: params, participants: participants)
					}

					let message = try room.createMessageFromUtf8(message: text)
					let delegate = ChatMessageDelegateStub(onMsgStateChanged: { [weak self] _, state in
						self?.forwardStatus(requestID: requestID, state: state)
					})
					self.messageDelegates[requestID] = delegate
					message.addDelegate(delegate: delegate)
					message.send()
					Log.info("[WatchMessageRelay] Relaying SIP message to \(peer)")
					reply?(["ok": true])
				} catch {
					self.fail(
						requestID: requestID,
						reason: error.localizedDescription,
						reply: reply
					)
				}
			}
		}
	}

	private func forwardStatus(requestID: String, state: ChatMessage.State) {
		let mappedState: String
		var error: String?
		switch state {
		case .Displayed:
			mappedState = "read"
		case .Delivered, .DeliveredToUser, .FileTransferDone:
			mappedState = "delivered"
		case .NotDelivered, .FileTransferError:
			mappedState = "failed"
			error = "The SIP server did not deliver this message."
		case .Idle, .InProgress, .FileTransferInProgress, .PendingDelivery,
			 .FileTransferCancelling, .Queued:
			mappedState = "sending"
		}

		var payload: [String: Any] = [
			"linphoneWatchKind": "status",
			"requestID": requestID,
			"state": mappedState
		]
		if let error { payload["error"] = error }
		sendToWatch(payload)

		if mappedState == "read" || mappedState == "failed" {
			messageDelegates.removeValue(forKey: requestID)
		}
	}

	private func forwardIncoming(message: ChatMessage, room: ChatRoom) {
		guard let text = message.utf8Text, !text.isEmpty,
			  let peer = message.fromAddress?.asStringUriOnly(),
			  let recipient = room.localAddress?.asStringUriOnly() else { return }

		let sourceID = message.messageId.isEmpty
			? "\(message.time)-\(peer)-\(text)"
			: message.messageId
		let messageID = messageUUIDs[sourceID] ?? UUID()
		messageUUIDs[sourceID] = messageID

		sendToWatch([
			"linphoneWatchKind": "incoming",
			"messageID": messageID.uuidString,
			"peer": peer,
			"recipient": recipient,
			"text": text,
			"timestamp": TimeInterval(message.time)
		])
	}

	private func fail(
		requestID: String,
		reason: String,
		reply: (([String: Any]) -> Void)?
	) {
		Log.error("[WatchMessageRelay] \(reason)")
		reply?(["ok": false, "error": reason])
		sendToWatch([
			"linphoneWatchKind": "status",
			"requestID": requestID,
			"state": "failed",
			"error": reason
		])
	}

	private func sendToWatch(_ payload: [String: Any]) {
		guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
		WCSession.default.transferUserInfo(payload)
	}
}
