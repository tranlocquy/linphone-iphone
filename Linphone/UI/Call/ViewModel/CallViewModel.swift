/*
 * Copyright (c) 2010-2020 Belledonne Communications SARL.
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
import AVFAudio
import Combine
import SwiftUI
import UserNotifications

enum VideoEmojiEffect: String, CaseIterable, Identifiable {
	case hearts = "❤️"
	case sparkles = "✨"
	case question = "❓"
	case drops = "💦"
	case music = "🎵"
	case confetti = "🎉"
	case rain = "🌧️"
	case fireworks = "🎆"
	case halo = "😇"
	case crown = "👑"
	case butterflies = "🦋"
	case bubbles = "🫧"
	case petals = "🌸"
	case stars = "⭐"
	case lightbulb = "💡"
	case sleep = "💤"
	case rainbow = "🌈"
	case snow = "❄️"
	case lightning = "⚡"
	case exclamation = "❗"

	var id: String { rawValue }
}

enum VideoEmojiEffectPolicy {
	static func wireBody(for effect: VideoEmojiEffect) -> String {
		effect.rawValue
	}

	static func normalizedSIPIdentity(_ rawValue: String?) -> String? {
		guard var value = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
			return nil
		}

		if let openBracket = value.firstIndex(of: "<"),
		   let closeBracket = value[openBracket...].firstIndex(of: ">") {
			value = String(value[value.index(after: openBracket)..<closeBracket])
		}

		let lowercasedValue = value.lowercased()
		if lowercasedValue.hasPrefix("sip:") {
			value.removeFirst(4)
		} else if lowercasedValue.hasPrefix("sips:") {
			value.removeFirst(5)
		}

		value = String(value.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)[0])
		value = String(value.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)[0])
		let components = value.split(separator: "@", omittingEmptySubsequences: false)
		guard components.count == 2, !components[0].isEmpty, !components[1].isEmpty else {
			return nil
		}

		return "\(components[0].lowercased())@\(components[1].lowercased())"
	}

	static func isEligible(
		remoteAddress: String?,
		isOneToOne: Bool,
		isStreaming: Bool,
		hasActiveVideo: Bool,
		isPaused: Bool
	) -> Bool {
		SharedMainViewModel.videoEmojiEffectsEnabled
			&& isOneToOne
			&& isStreaming
			&& hasActiveVideo
			&& !isPaused
			&& normalizedSIPIdentity(remoteAddress) != nil
	}
}

struct VideoEmojiEffectRateLimiter {
	enum Submission: Equatable {
		case sendNow(VideoEmojiEffect)
		case queued
		case dropped
	}

	private let maximumSends: Int
	private let window: TimeInterval
	private let maximumPending: Int
	private var sentAt: [TimeInterval] = []
	private var pending: [VideoEmojiEffect] = []

	init(maximumSends: Int = 4, window: TimeInterval = 1, maximumPending: Int = 8) {
		self.maximumSends = maximumSends
		self.window = window
		self.maximumPending = maximumPending
	}

	var pendingCount: Int { pending.count }

	mutating func submit(_ effect: VideoEmojiEffect, at time: TimeInterval) -> Submission {
		removeExpiredSends(at: time)
		if sentAt.count < maximumSends {
			sentAt.append(time)
			return .sendNow(effect)
		}

		guard pending.count < maximumPending else {
			return .dropped
		}
		pending.append(effect)
		return .queued
	}

	mutating func dequeueAvailable(at time: TimeInterval) -> [VideoEmojiEffect] {
		removeExpiredSends(at: time)
		let availableSlots = max(0, maximumSends - sentAt.count)
		guard availableSlots > 0, !pending.isEmpty else { return [] }

		let count = min(availableSlots, pending.count)
		let effects = Array(pending.prefix(count))
		pending.removeFirst(count)
		sentAt.append(contentsOf: repeatElement(time, count: count))
		return effects
	}

	mutating func nextDelay(at time: TimeInterval) -> TimeInterval? {
		removeExpiredSends(at: time)
		guard !pending.isEmpty else { return nil }
		guard sentAt.count >= maximumSends, let oldestSend = sentAt.min() else { return 0 }
		return max(0, oldestSend + window - time)
	}

	mutating func reset() {
		sentAt.removeAll()
		pending.removeAll()
	}

	private mutating func removeExpiredSends(at time: TimeInterval) {
		sentAt.removeAll { time - $0 >= window }
	}
}

enum VideoEmojiEffectDeliveryOutcome: Equatable {
	case pending
	case delivered
	case failed

	static func from(_ state: ChatMessage.State) -> VideoEmojiEffectDeliveryOutcome {
		switch state {
		case .Displayed, .Delivered, .DeliveredToUser, .FileTransferDone:
			return .delivered
		case .NotDelivered, .FileTransferError:
			return .failed
		default:
			return .pending
		}
	}
}

struct VideoEmojiEffectFeedback: Equatable {
	enum State: Equatable {
		case sent
		case failed
		case dropped
	}

	let effect: VideoEmojiEffect
	let state: State
}

// swiftlint:disable line_length
// swiftlint:disable type_body_length
// swiftlint:disable cyclomatic_complexity
class CallViewModel: ObservableObject {
	
	static let TAG = "[CallViewModel]"
	
	var coreContext = CoreContext.shared
	var telecomManager = TelecomManager.shared
	var sharedMainViewModel = SharedMainViewModel.shared
	
	@Published var displayName: String = ""
	@Published var direction: Call.Dir = .Outgoing
	@Published var remoteAddressString: String = ""
	@Published var remoteAddressCleanedString: String = ""
	@Published var remoteAddress: Address?
	@Published var avatarModel: ContactAvatarModel?
	@Published var micMutted: Bool = false
	@Published var isRecording: Bool = false
	@Published var isRemoteRecording: Bool = false
	@Published var isPaused: Bool = false
	@Published var timeElapsed: Int = 0
	@Published var zrtpPopupDisplayed: Bool = false
	@Published var upperCaseAuthTokenToRead = ""
	@Published var upperCaseAuthTokenToListen = ""
	@Published var isEndToEndEncrypted: Bool = false
	@Published var isMediaEncrypted: Bool = false
	@Published var isNotEncrypted: Bool = false
	@Published var isZrtp: Bool = false
	@Published var isRemoteDeviceTrusted: Bool = false
	@Published var cacheMismatch: Bool = false
	@Published var isNotVerified: Bool = false
	@Published var selectedCall: Call?
	@Published var isTransferInsteadCall: Bool = false
	@Published var isOneOneCall: Bool = false
	@Published var isConference: Bool = false
	@Published var videoDisplayed: Bool = false
	@Published var callerVideoEnabled: Bool = false
	@Published var isCallStreaming: Bool = false
	@Published var videoEmojiEffectFeedback: VideoEmojiEffectFeedback?
	@Published var chatEnabled: Bool = false
	@Published var participantList: [ParticipantModel] = []
	@Published var activeSpeakerParticipant: ParticipantModel?
	@Published var activeSpeakerName: String = ""
	@Published var myParticipantModel: ParticipantModel?
	@Published var callMediaEncryptionModel = CallMediaEncryptionModel()
	@Published var callStatsModel = CallStatsModel()
	
	@Published var qualityValue: Float = 0.0
	@Published var qualityIcon = "cell-signal-full"

	private var conferenceDelegate: ConferenceDelegate?
	private var waitingForConferenceDelegate: ConferenceDelegate?
	
	@Published var calls: [Call] = []
	@Published var callsCounter: Int = 0
	@Published var callsContactAvatarModel: [ContactAvatarModel?] = []
	
	let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
	
	var currentCall: Call?
	private let callScreenRecorder = CallScreenRecorder.shared
	
	private var callDelegate: CallDelegate?
	
	@Published var letters1: String = "AA"
	@Published var letters2: String = "BB"
	@Published var letters3: String = "CC"
	@Published var letters4: String = "DD"
	
	@Published var operationInProgress: Bool = false
	@Published var hasAudioRouteRestriction: Bool = false
	@Published var audioMutedByEarpieceEnforcement: Bool = false

	private var mCoreDelegate: CoreDelegate?
	private var chatRoomDelegate: ChatRoomDelegate?
	private var videoEmojiEffectMessageDelegates: [UUID: VideoEmojiEffectMessageDelegateHolder] = [:]
	private var videoEmojiEffectRateLimiter = VideoEmojiEffectRateLimiter()
	private var videoEmojiEffectDrainWorkItem: DispatchWorkItem?
	private var videoEmojiEffectFeedbackToken = UUID()

	private final class VideoEmojiEffectMessageDelegateHolder {
		let message: ChatMessage
		let delegate: ChatMessageDelegateStub

		init(message: ChatMessage, delegate: ChatMessageDelegateStub) {
			self.message = message
			self.delegate = delegate
			message.addDelegate(delegate: delegate)
		}

		deinit {
			message.removeDelegate(delegate: delegate)
		}
	}

	private enum InCallMessagingError: Error {
		case missingRemoteAddress
		case missingConferenceChatRoom
	}

	private static let earpieceNotificationIdentifier = "linphone-earpiece-enforcement"
	private var isEnforcingEarpiece: Bool = false
	private var routeChangeObserver: Any?

	var videoEmojiEffectsAvailable: Bool {
		VideoEmojiEffectPolicy.isEligible(
			remoteAddress: remoteAddressString,
			isOneToOne: isOneOneCall,
			isStreaming: isCallStreaming,
			hasActiveVideo: videoDisplayed || callerVideoEnabled,
			isPaused: isPaused || telecomManager.isPausedByRemote
		)
	}

	init() {
		hasAudioRouteRestriction = AppServices.corePreferences.onlyAllowEarpieceDuringCall

		NotificationCenter.default.addObserver(forName: Notification.Name("CallViewModelReset"), object: nil, queue: nil) { notification in
			self.resetCallView()
		}

		if hasAudioRouteRestriction {
			routeChangeObserver = NotificationCenter.default.addObserver(
				forName: AVAudioSession.routeChangeNotification,
				object: nil,
				queue: .main
			) { [weak self] _ in
				self?.enforceEarpieceIfNeeded()
			}
		}
	}

	deinit {
		if let observer = routeChangeObserver {
			NotificationCenter.default.removeObserver(observer)
		}
	}

	func isRouteAllowed() -> Bool {
		guard AppServices.corePreferences.onlyAllowEarpieceDuringCall else { return true }
		guard let portType = AVAudioSession.sharedInstance().currentRoute.outputs.first?.portType else { return false }
		return portType == .builtInReceiver
			|| portType == .headphones
			|| portType == .usbAudio
			|| portType == .lineOut
	}

	func enforceEarpieceIfNeeded() {
		guard hasAudioRouteRestriction else { return }

		if isRouteAllowed() {
			if audioMutedByEarpieceEnforcement {
				coreContext.doOnCoreQueue { core in
					if let call = self.currentCall {
						call.microphoneMuted = false
						core.micEnabled = true
						let micMuttedTmp = call.microphoneMuted || !core.micEnabled
						DispatchQueue.main.async {
							self.micMutted = micMuttedTmp
							self.audioMutedByEarpieceEnforcement = false
						}
						Log.info("\(CallViewModel.TAG) Earpiece restored, unmuting audio")
					}
				}
				cancelEarpieceNotification()
			}
		} else {
			guard !isEnforcingEarpiece else { return }
			isEnforcingEarpiece = true

			Log.info("\(CallViewModel.TAG) Disallowed audio route detected, muting and forcing earpiece")

			DispatchQueue.main.async {
				self.micMutted = true
				self.audioMutedByEarpieceEnforcement = true
			}

			self.forceEarpiece()
			self.postEarpieceEnforcementNotification()

			DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
				if !self.isRouteAllowed() {
					self.forceEarpiece()
				}
			}

			DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
				self.isEnforcingEarpiece = false
			}
		}
	}

	private func forceEarpiece() {
		coreContext.doOnCoreQueue { core in
			if let call = self.currentCall {
				call.microphoneMuted = true
				AudioRouteUtils.routeAudioToEarpiece(core: core, call: call)
			}
		}

		do {
			let session = AVAudioSession.sharedInstance()
			try session.overrideOutputAudioPort(.none)
			let receiver = session.availableInputs?.first(where: { $0.portType.rawValue.contains("Receiver") })
				?? session.availableInputs?.first
			try session.setPreferredInput(receiver)
		} catch {
			Log.error("\(CallViewModel.TAG) Failed to override audio port to earpiece: \(error)")
		}
	}

	private func postEarpieceEnforcementNotification() {
		let content = UNMutableNotificationContent()
		content.title = Bundle.main.displayName
		content.body = String(localized: "notification_earpiece_enforcement_message")
		content.sound = .default

		let request = UNNotificationRequest(
			identifier: CallViewModel.earpieceNotificationIdentifier,
			content: content,
			trigger: nil
		)

		UNUserNotificationCenter.current().add(request) { error in
			if let error = error {
				Log.error("\(CallViewModel.TAG) Failed to post earpiece notification: \(error)")
			}
		}
	}

	private func cancelEarpieceNotification() {
		UNUserNotificationCenter.current().removeDeliveredNotifications(
			withIdentifiers: [CallViewModel.earpieceNotificationIdentifier]
		)
		UNUserNotificationCenter.current().removePendingNotificationRequests(
			withIdentifiers: [CallViewModel.earpieceNotificationIdentifier]
		)
	}
	
	func resetCallView() {
		cancelEarpieceNotification()
		audioMutedByEarpieceEnforcement = false

		DispatchQueue.main.async {
			self.resetVideoEmojiEffectState()
			self.displayName = ""
			self.avatarModel = nil
			self.callerVideoEnabled = false
		}
		
		coreContext.doOnCoreQueue { core in
            if (core.currentCall != nil && core.currentCall!.remoteAddress != nil) || (core.calls.first != nil && core.calls.first!.state == .Paused) {
                let currentCallTmp = core.currentCall ?? core.calls.first
                
				if self.callDelegate != nil {
					self.currentCall?.removeDelegate(delegate: self.callDelegate!)
					self.callDelegate = nil
				}
				if self.conferenceDelegate != nil {
					self.currentCall?.conference?.removeDelegate(delegate: self.conferenceDelegate!)
					self.conferenceDelegate = nil
				}
				if self.waitingForConferenceDelegate != nil {
					self.currentCall?.conference?.removeDelegate(delegate: self.waitingForConferenceDelegate!)
					self.waitingForConferenceDelegate = nil
				}
				self.currentCall = currentCallTmp
				let callsCounterTmp = core.calls.count
				
				var videoDisplayedTmp = false
				var callerVideoEnabledTmp = false
				do {
					let params = try core.createCallParams(call: self.currentCall)
					videoDisplayedTmp = params.videoEnabled
						&& (params.videoDirection == .SendRecv || params.videoDirection == .SendOnly)
					callerVideoEnabledTmp = params.videoEnabled
						&& (params.videoDirection == .SendRecv || params.videoDirection == .RecvOnly)
				} catch {
					
				}
				
				var displayNameTmp = ""
				var isEndToEndEncryptedTmp = false
				
				var isOneOneCallTmp = false
				if self.currentCall?.remoteAddress != nil {
					let conf = self.currentCall!.conference
					let confInfo = core.findConferenceInformationFromUri(uri: self.currentCall!.remoteAddress!)
					if conf == nil && confInfo == nil {
						isOneOneCallTmp = true
					} else {
						displayNameTmp = confInfo?.subject ?? "Conference-focus"
						isEndToEndEncryptedTmp = confInfo?.securityLevel == .EndToEnd || conf?.currentParams?.securityLevel == .EndToEnd
					}
				}
				
				var isMediaEncryptedTmp = false
				var isZrtpTmp = false
				if self.currentCall != nil && self.currentCall!.currentParams != nil {
					if self.currentCall!.currentParams!.mediaEncryption == .ZRTP ||
						self.currentCall!.currentParams!.mediaEncryption == .SRTP ||
						self.currentCall!.currentParams!.mediaEncryption == .DTLS {
						
						isMediaEncryptedTmp = true
						isZrtpTmp = self.currentCall!.currentParams!.mediaEncryption == .ZRTP
					}
				}
				
				let directionTmp = self.currentCall!.dir
				
				let remoteAddressTmp = self.currentCall!.remoteAddress!.clone()
				
				let remoteAddressStringTmp = remoteAddressTmp != nil ? String(remoteAddressTmp!.asStringUriOnly().dropFirst(4)) : ""
				
				remoteAddressTmp!.clean()
				
				let remoteAddressCleanedStringTmp = remoteAddressTmp != nil ? String(remoteAddressTmp!.asStringUriOnly().dropFirst(4)) : ""
				
				if self.currentCall?.conference != nil {
					displayNameTmp = self.currentCall?.conference?.subject ?? ""
				} else if self.currentCall?.remoteAddress != nil {
					let friend = ContactsManager.shared.getFriendWithAddress(address: self.currentCall!.remoteAddress)
					if friend != nil && friend!.address != nil && friend!.address!.displayName != nil {
						displayNameTmp = friend!.address!.displayName!
					}  else if friend != nil && friend?.name != nil {
						displayNameTmp = friend?.name ?? "No name"
					}  else {
						if self.currentCall!.remoteAddress!.displayName != nil {
							displayNameTmp = self.currentCall!.remoteAddress!.displayName!
						} else if self.currentCall!.remoteAddress!.username != nil && displayNameTmp.isEmpty {
							displayNameTmp = self.currentCall!.remoteAddress!.username!
						} else if displayNameTmp.isEmpty {
							displayNameTmp = String(self.currentCall!.remoteAddress!.asStringUriOnly().dropFirst(4))
						}
					}
					
					DispatchQueue.main.async {
						self.displayName = displayNameTmp
					}
					
					ContactAvatarModel.getAvatarModelFromAddress(address: self.currentCall!.remoteAddress!) { avatarResult in
						DispatchQueue.main.async {
							self.avatarModel = avatarResult
						}
					}
				}
				
				let micMuttedTmp = self.currentCall!.microphoneMuted || !core.micEnabled
				let isRecordingTmp = self.currentCall!.params!.isRecording
				let isPausedTmp = self.isCallPaused()
				let timeElapsedTmp = self.currentCall?.duration ?? 0
				
				let authToken = self.currentCall!.localAuthenticationToken
				let cacheMismatchFlag = self.currentCall!.zrtpCacheMismatchFlag
				let isDeviceTrusted = !cacheMismatchFlag && self.currentCall!.authenticationTokenVerified && authToken != nil
				let isRemoteDeviceTrustedTmp = self.telecomManager.callInProgress ? isDeviceTrusted : false
				
				if self.currentCall != nil {
					self.callMediaEncryptionModel.update(call: self.currentCall!)
					if self.currentCall!.audioStats != nil {
						self.callStatsModel.update(call: self.currentCall!, stats: self.currentCall!.audioStats!)
					}
				}
				
				var chatEnabledTmp = false
				if self.currentCall?.conference != nil {
					chatEnabledTmp = self.currentCall?.conference?.currentParams?.chatEnabled ?? false
				} else {
					chatEnabledTmp = true
				}
				
				DispatchQueue.main.async {
					self.direction = directionTmp
					self.remoteAddressString = remoteAddressStringTmp
					self.remoteAddressCleanedString = remoteAddressCleanedStringTmp
					self.remoteAddress = remoteAddressTmp
					self.displayName = displayNameTmp
					
					self.micMutted = micMuttedTmp
					self.isRecording = isRecordingTmp
					self.isPaused = isPausedTmp
					self.timeElapsed = timeElapsedTmp
					
					self.isRemoteDeviceTrusted = isRemoteDeviceTrustedTmp
					self.activeSpeakerParticipant = nil
					
					self.isRemoteRecording = false
					self.zrtpPopupDisplayed = false
					self.upperCaseAuthTokenToRead = ""
					self.upperCaseAuthTokenToListen = ""
					self.isNotVerified = false
					
					self.updateEncryption(withToast: false)
					self.isConference = false
					self.participantList = []
					self.activeSpeakerParticipant = nil
					self.activeSpeakerName = ""
					self.myParticipantModel = nil
					
					self.videoDisplayed = videoDisplayedTmp
					self.callerVideoEnabled = callerVideoEnabledTmp
					self.isCallStreaming = self.currentCall?.state == .StreamsRunning
					self.isOneOneCall = isOneOneCallTmp
					self.isEndToEndEncrypted = isEndToEndEncryptedTmp
					self.isMediaEncrypted = isMediaEncryptedTmp
					self.isNotEncrypted = false
					self.isZrtp = isZrtpTmp
					self.cacheMismatch = cacheMismatchFlag
					self.chatEnabled = chatEnabledTmp
					
					self.getCallsList()
					
					self.callsCounter = callsCounterTmp
					
					if self.currentCall?.conference?.state == .Created {
						self.getConference()
					} else {
						self.waitingForCreatedStateConference()
					}
				}
				
				self.callDelegate = CallDelegateStub(onEncryptionChanged: { (_: Call, _: Bool, _: String) in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        self.updateEncryption(withToast: false)
                    }
					if self.currentCall != nil {
						self.callMediaEncryptionModel.update(call: self.currentCall!)
					}
				}, onAuthenticationTokenVerified: { (_, verified: Bool) in
					Log.warn("[CallViewModel][ZRTPPopup] Notified that authentication token is \(verified ? "verified" : "not verified!")")
					if verified {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                            self.updateEncryption(withToast: true)
                            if self.currentCall != nil {
                                self.callMediaEncryptionModel.update(call: self.currentCall!)
                            }
                        }
					} else {
                        DispatchQueue.main.async {
                            self.isNotVerified = true
                            self.zrtpPopupDisplayed = true
                        }
					}
				}, onStateChanged: { (_: Call, state: Call.State, _: String) in
					DispatchQueue.main.async {
						self.isCallStreaming = state == .StreamsRunning
						if state != .StreamsRunning {
							self.resetVideoEmojiEffectState()
						}
					}
					if state == .End || state == .Error || state == .Released {
						self.videoEmojiEffectMessageDelegates.removeAll()
						self.stopScreenRecordingIfNeeded(showToast: false)
					}
				}, onStatsUpdated: { (_: Call, stats: CallStats) in
					DispatchQueue.main.async {
						if self.currentCall != nil {
							self.callStatsModel.update(call: self.currentCall!, stats: stats)
						}
					}
				})
				self.currentCall!.addDelegate(delegate: self.callDelegate!)
				self.updateCallQualityIcon()
			}
		}
	}
	
	func getCallsList() {
		self.callsContactAvatarModel.removeAll()
		self.calls.removeAll()
		coreContext.doOnCoreQueue { core in
			let callsTmp = core.calls
			callsTmp.forEach { call in
				ContactAvatarModel.getAvatarModelFromAddress(address: call.callLog!.remoteAddress!) { avatarResult in
					DispatchQueue.main.async {
						print("getCallsListgetCallsList 00 \(callsTmp.count)")
						self.callsContactAvatarModel.append(avatarResult)
						self.calls.append(call)
					}
				}
			}
		}
	}
	
	func getConference() {
		coreContext.doOnCoreQueue { _ in
			if self.currentCall?.conference != nil {
				let conf = self.currentCall!.conference!
				
				let displayNameTmp = conf.subject ?? ""
				
				var myParticipantModelTmp: ParticipantModel?
				if conf.me?.address != nil {
					myParticipantModelTmp = ParticipantModel(address: conf.me!.address!, isJoining: false, onPause: false, isMuted: false, isAdmin: conf.me!.isAdmin, isScreenSharing: false)
				} else if self.currentCall?.callLog?.localAddress != nil {
					myParticipantModelTmp = ParticipantModel(address: self.currentCall!.callLog!.localAddress!, isJoining: false, onPause: false, isMuted: false, isAdmin: conf.me!.isAdmin, isScreenSharing: false)
				}
				
				var activeSpeakerParticipantTmp: ParticipantModel?
				if conf.activeSpeakerParticipantDevice?.address != nil {
					activeSpeakerParticipantTmp = ParticipantModel(
						address: conf.activeSpeakerParticipantDevice!.address!,
						isJoining: conf.activeSpeakerParticipantDevice!.state == .Joining || conf.activeSpeakerParticipantDevice!.state == .Alerting,
						onPause: conf.activeSpeakerParticipantDevice!.state == .OnHold,
						isMuted: conf.activeSpeakerParticipantDevice!.isMuted,
						isScreenSharing: conf.activeSpeakerParticipantDevice!.screenSharingEnabled
					)
				} else if conf.participantList.first?.address != nil && conf.participantList.first!.address!.clone()!.equal(address2: (conf.me?.address)!) {
					activeSpeakerParticipantTmp = ParticipantModel(
						address: conf.participantDeviceList.first!.address!,
						isJoining: conf.participantDeviceList.first!.state == .Joining || conf.participantDeviceList.first!.state == .Alerting,
						onPause: conf.participantDeviceList.first!.state == .OnHold,
						isMuted: conf.participantDeviceList.first!.isMuted,
						isScreenSharing: conf.participantDeviceList.first!.screenSharingEnabled
					)
				} else if conf.participantList.last?.address != nil {
					activeSpeakerParticipantTmp = ParticipantModel(
						address: conf.participantDeviceList.last!.address!,
						isJoining: conf.participantDeviceList.last!.state == .Joining || conf.participantDeviceList.last!.state == .Alerting,
						onPause: conf.participantDeviceList.last!.state == .OnHold,
						isMuted: conf.participantDeviceList.last!.isMuted,
						isScreenSharing: conf.participantDeviceList.last!.screenSharingEnabled
					)
				}
				
				var activeSpeakerNameTmp = ""
				if activeSpeakerParticipantTmp != nil {
					let friend = ContactsManager.shared.getFriendWithAddress(address: activeSpeakerParticipantTmp?.address)
					if friend != nil && friend!.address != nil && friend!.address!.displayName != nil {
						activeSpeakerNameTmp = friend!.address!.displayName!
					} else {
						if activeSpeakerParticipantTmp!.address.displayName != nil {
							activeSpeakerNameTmp = activeSpeakerParticipantTmp!.address.displayName!
						} else if activeSpeakerParticipantTmp!.address.username != nil {
							activeSpeakerNameTmp = activeSpeakerParticipantTmp!.address.username!
						} else {
							activeSpeakerNameTmp = String(activeSpeakerParticipantTmp!.address.asStringUriOnly().dropFirst(4))
						}
					}
				}
				
				var participantListTmp: [ParticipantModel] = []
				conf.participantDeviceList.forEach({ participantDevice in
                    if participantDevice.address != nil && !conf.isMe(URI: participantDevice.address!.clone()!) {
                        if !conf.isMe(URI: participantDevice.address!.clone()!) {
							let isAdmin = conf.participantList.first(where: {$0.address!.equal(address2: participantDevice.address!.clone()!)})?.isAdmin
							participantListTmp.append(
								ParticipantModel(
									address: participantDevice.address!,
									isJoining: participantDevice.state == .Joining || participantDevice.state == .Alerting,
									onPause: participantDevice.state == .OnHold,
									isMuted: participantDevice.isMuted,
									isAdmin: isAdmin ?? false,
									isScreenSharing: participantDevice.screenSharingEnabled
								)
							)
						}
					}
				})
				
				DispatchQueue.main.async {
					self.displayName = displayNameTmp
					
					self.isConference = true
					
					self.myParticipantModel = myParticipantModelTmp
					
					self.activeSpeakerParticipant = activeSpeakerParticipantTmp
					
					self.activeSpeakerName = activeSpeakerNameTmp
					
					self.participantList = participantListTmp
					
					self.addConferenceCallBacks()
				}
			} else if self.currentCall?.remoteContactAddress != nil {
				self.addConferenceCallBacks()
			}
		}
	}
	
	func waitingForCreatedStateConference() {
		if let conference = self.currentCall?.conference {
			self.waitingForConferenceDelegate = ConferenceDelegateStub(onStateChanged: { (_: Conference, newState: Conference.State) in
				if newState == .Created {
					DispatchQueue.main.async {
						self.getConference()
					}
				}
			})
			conference.addDelegate(delegate: self.waitingForConferenceDelegate!)
		}
	}
	
	func addConferenceCallBacks() {
		coreContext.doOnCoreQueue { _ in
			guard let conference = self.currentCall?.conference else { return }
			
			self.conferenceDelegate = ConferenceDelegateStub(onParticipantDeviceAdded: { (conference: Conference, participantDevice: ParticipantDevice) in
				if participantDevice.address != nil {
					var participantListTmp: [ParticipantModel] = []
					conference.participantDeviceList.forEach({ pDevice in
                        if pDevice.address != nil && !conference.isMe(URI: pDevice.address!.clone()!) {
                            if !conference.isMe(URI: pDevice.address!.clone()!) {
								let isAdmin = conference.participantList.first(where: {$0.address!.equal(address2: pDevice.address!.clone()!)})?.isAdmin
								participantListTmp.append(
									ParticipantModel(
										address: pDevice.address!,
										isJoining: pDevice.state == .Joining || pDevice.state == .Alerting,
										onPause: pDevice.state == .OnHold,
										isMuted: pDevice.isMuted,
										isAdmin: isAdmin ?? false,
										isScreenSharing: pDevice.screenSharingEnabled
									)
								)
							}
						}
					})
					
					var activeSpeakerParticipantTmp: ParticipantModel?
					var activeSpeakerNameTmp = ""
					
					if self.activeSpeakerParticipant == nil {
						if conference.activeSpeakerParticipantDevice?.address != nil {
							activeSpeakerParticipantTmp = ParticipantModel(
								address: conference.activeSpeakerParticipantDevice!.address!,
								isJoining: conference.activeSpeakerParticipantDevice!.state == .Joining || conference.activeSpeakerParticipantDevice!.state == .Alerting,
								onPause: conference.activeSpeakerParticipantDevice!.state == .OnHold,
								isMuted: conference.activeSpeakerParticipantDevice!.isMuted,
								isScreenSharing: conference.activeSpeakerParticipantDevice!.screenSharingEnabled
							)
						} else if conference.participantList.first?.address != nil && conference.participantList.first!.address!.clone()!.equal(address2: (conference.me?.address)!) {
							activeSpeakerParticipantTmp = ParticipantModel(
								address: conference.participantDeviceList.first!.address!,
								isJoining: conference.participantDeviceList.first!.state == .Joining || conference.participantDeviceList.first!.state == .Alerting,
								onPause: conference.participantDeviceList.first!.state == .OnHold,
								isMuted: conference.participantDeviceList.first!.isMuted,
								isScreenSharing: conference.participantDeviceList.first!.screenSharingEnabled
							)
						} else if conference.participantList.last?.address != nil {
							activeSpeakerParticipantTmp = ParticipantModel(
								address: conference.participantDeviceList.last!.address!,
								isJoining: conference.participantDeviceList.last!.state == .Joining || conference.participantDeviceList.last!.state == .Alerting,
								onPause: conference.participantDeviceList.last!.state == .OnHold,
								isMuted: conference.participantDeviceList.last!.isMuted,
								isScreenSharing: conference.participantDeviceList.last!.screenSharingEnabled
							)
						}
						
						if activeSpeakerParticipantTmp != nil {
							let friend = ContactsManager.shared.getFriendWithAddress(address: activeSpeakerParticipantTmp?.address)
							if friend != nil && friend!.address != nil && friend!.address!.displayName != nil {
								activeSpeakerNameTmp = friend!.address!.displayName!
							} else {
								if activeSpeakerParticipantTmp!.address.displayName != nil {
									activeSpeakerNameTmp = activeSpeakerParticipantTmp!.address.displayName!
								} else if activeSpeakerParticipantTmp!.address.username != nil {
									activeSpeakerNameTmp = activeSpeakerParticipantTmp!.address.username!
								} else {
									activeSpeakerNameTmp = String(activeSpeakerParticipantTmp!.address.asStringUriOnly().dropFirst(4))
						  		}
							}
							DispatchQueue.main.async {
								if self.activeSpeakerParticipant == nil {
									self.activeSpeakerName = activeSpeakerNameTmp
								}
							}
						}
					}
					
					DispatchQueue.main.async {
						if self.activeSpeakerParticipant == nil {
							self.activeSpeakerParticipant = activeSpeakerParticipantTmp
							self.activeSpeakerName = activeSpeakerNameTmp
						}
						self.participantList = participantListTmp
					}
				}
			}, onParticipantDeviceRemoved: { (conference: Conference, participantDevice: ParticipantDevice) in
				if participantDevice.address != nil {
					var participantListTmp: [ParticipantModel] = []
					conference.participantDeviceList.forEach({ pDevice in
                        if pDevice.address != nil && !conference.isMe(URI: pDevice.address!.clone()!) {
                            if !conference.isMe(URI: pDevice.address!.clone()!) {
								let isAdmin = conference.participantList.first(where: {$0.address!.equal(address2: pDevice.address!.clone()!)})?.isAdmin
								participantListTmp.append(
									ParticipantModel(
										address: pDevice.address!,
										isJoining: pDevice.state == .Joining || pDevice.state == .Alerting,
										onPause: pDevice.state == .OnHold,
										isMuted: pDevice.isMuted,
										isAdmin: isAdmin ?? false,
										isScreenSharing: pDevice.screenSharingEnabled
									)
								)
							}
						}
					})
					
					let participantDeviceListCount = conference.participantDeviceList.count
					
					DispatchQueue.main.async {
						self.participantList = participantListTmp
						
						if participantDeviceListCount == 1 {
							self.activeSpeakerParticipant = nil
						}
					}
				}
			}, onParticipantAdminStatusChanged: { (_: Conference, participant: Participant) in
				let isAdmin = participant.isAdmin
				if self.myParticipantModel != nil && self.myParticipantModel!.address.clone()!.equal(address2: participant.address!) {
					DispatchQueue.main.async {
						self.myParticipantModel!.isAdmin = isAdmin
					}
				}
				self.participantList.forEach({ participantDevice in
					if participantDevice.address.clone()!.equal(address2: participant.address!) {
						DispatchQueue.main.async {
							participantDevice.isAdmin = isAdmin
						}
					}
				})
			}, onParticipantDeviceStateChanged: { (_: Conference, device: ParticipantDevice, state: ParticipantDevice.State) in
				Log.info(
					"[CallViewModel] Participant device \(device.address!.asStringUriOnly()) state changed \(state)"
				)
				if self.activeSpeakerParticipant != nil && self.activeSpeakerParticipant!.address.equal(address2: device.address!) {
					DispatchQueue.main.async {
						self.activeSpeakerParticipant!.onPause = state == .OnHold
						self.activeSpeakerParticipant!.isJoining = state == .Joining || state == .Alerting
					}
				}
				self.participantList.forEach({ participantDevice in
					if participantDevice.address.equal(address2: device.address!) {
						DispatchQueue.main.async {
							participantDevice.onPause = state == .OnHold
							participantDevice.isJoining = state == .Joining || state == .Alerting
						}
					}
				})
			}, onParticipantDeviceScreenSharingChanged: { (_: Conference, device: ParticipantDevice, enabled: Bool) in
				self.toggleVideoMode(isAudioOnlyMode: false)
				
                let activeSpeakerParticipantTmp = ParticipantModel(
                    address: device.address!,
                    isJoining: device.state == .Joining || device.state == .Alerting,
                    onPause: device.state == .OnHold,
                    isMuted: device.isMuted,
                    isScreenSharing: device.screenSharingEnabled
                )
                
                var activeSpeakerNameTmp = ""
                let friend = ContactsManager.shared.getFriendWithAddress(address: activeSpeakerParticipantTmp.address)
                if friend != nil && friend!.address != nil && friend!.address!.displayName != nil {
                    activeSpeakerNameTmp = friend!.address!.displayName!
                } else {
                    if activeSpeakerParticipantTmp.address.displayName != nil {
                        activeSpeakerNameTmp = activeSpeakerParticipantTmp.address.displayName!
                    } else if activeSpeakerParticipantTmp.address.username != nil {
                        activeSpeakerNameTmp = activeSpeakerParticipantTmp.address.username!
                    } else {
                        activeSpeakerNameTmp = String(activeSpeakerParticipantTmp.address.asStringUriOnly().dropFirst(4))
                    }
                }
                
                var participantListTmp: [ParticipantModel] = []
                conference.participantDeviceList.forEach({ pDevice in
                    if pDevice.address != nil && !conference.isMe(URI: pDevice.address!.clone()!) {
                        if !conference.isMe(URI: pDevice.address!.clone()!) {
                            let isAdmin = conference.participantList.first(where: {$0.address!.equal(address2: pDevice.address!.clone()!)})?.isAdmin
                            
                            participantListTmp.append(
                                ParticipantModel(
                                    address: pDevice.address!,
                                    isJoining: pDevice.state == .Joining || pDevice.state == .Alerting,
                                    onPause: pDevice.state == .OnHold,
                                    isMuted: pDevice.isMuted,
                                    isAdmin: isAdmin ?? false,
                                    isScreenSharing: pDevice.screenSharingEnabled
                                )
                            )
                        }
                    }
                })
                
                DispatchQueue.main.async {
                    self.activeSpeakerParticipant = activeSpeakerParticipantTmp
                    self.activeSpeakerName = activeSpeakerNameTmp
                    self.participantList = participantListTmp
                }
			} , onParticipantDeviceIsSpeakingChanged: { (_: Conference, device: ParticipantDevice, isSpeaking: Bool) in
				let isSpeaking = device.isSpeaking
				if self.myParticipantModel != nil && self.myParticipantModel!.address.clone()!.equal(address2: device.address!) {
					DispatchQueue.main.async {
						self.myParticipantModel!.isSpeaking = isSpeaking
					}
				}
				self.participantList.forEach({ participantDeviceList in
					if participantDeviceList.address.clone()!.equal(address2: device.address!) {
						DispatchQueue.main.async {
							participantDeviceList.isSpeaking = isSpeaking
						}
					}
				})
			}, onParticipantDeviceIsMuted: { (_: Conference, device: ParticipantDevice, isMuted: Bool) in
				if self.activeSpeakerParticipant != nil && self.activeSpeakerParticipant!.address.equal(address2: device.address!) {
					DispatchQueue.main.async {
						self.activeSpeakerParticipant!.isMuted = isMuted
					}
				}
				self.participantList.forEach({ participantDevice in
					if participantDevice.address.equal(address2: device.address!) {
						DispatchQueue.main.async {
							participantDevice.isMuted = isMuted
						}
					}
				})
			}, onActiveSpeakerParticipantDevice: { (conference: Conference, participantDevice: ParticipantDevice?) in
				if participantDevice != nil && participantDevice!.address != nil {
					let activeSpeakerParticipantBis = self.activeSpeakerParticipant
					
					let activeSpeakerParticipantTmp = ParticipantModel(
						address: participantDevice!.address!,
						isJoining: participantDevice!.state == .Joining || participantDevice!.state == .Alerting,
						onPause: participantDevice!.state == .OnHold,
						isMuted: participantDevice!.isMuted,
						isScreenSharing: participantDevice!.screenSharingEnabled
					)
					
					var activeSpeakerNameTmp = ""
					let friend = ContactsManager.shared.getFriendWithAddress(address: activeSpeakerParticipantTmp.address)
					if friend != nil && friend!.address != nil && friend!.address!.displayName != nil {
						activeSpeakerNameTmp = friend!.address!.displayName!
					} else {
						if activeSpeakerParticipantTmp.address.displayName != nil {
							activeSpeakerNameTmp = activeSpeakerParticipantTmp.address.displayName!
						} else if activeSpeakerParticipantTmp.address.username != nil {
							activeSpeakerNameTmp = activeSpeakerParticipantTmp.address.username!
						} else {
							activeSpeakerNameTmp = String(activeSpeakerParticipantTmp.address.asStringUriOnly().dropFirst(4))
						}
					}
					
					var participantListTmp: [ParticipantModel] = []
					if (activeSpeakerParticipantBis != nil && !activeSpeakerParticipantBis!.address.equal(address2: activeSpeakerParticipantTmp.address))
						|| ( activeSpeakerParticipantBis == nil) {
						
						conference.participantDeviceList.forEach({ pDevice in
                            if pDevice.address != nil && !conference.isMe(URI: pDevice.address!.clone()!) {
                                if !conference.isMe(URI: pDevice.address!.clone()!) {
									let isAdmin = conference.participantList.first(where: {$0.address!.equal(address2: pDevice.address!.clone()!)})?.isAdmin
									participantListTmp.append(
										ParticipantModel(
											address: pDevice.address!,
											isJoining: pDevice.state == .Joining || pDevice.state == .Alerting,
											onPause: pDevice.state == .OnHold,
											isMuted: pDevice.isMuted,
											isAdmin: isAdmin ?? false,
											isScreenSharing: pDevice.screenSharingEnabled
										)
									)
								}
							}
						})
					}
					
					DispatchQueue.main.async {
						self.activeSpeakerParticipant = activeSpeakerParticipantTmp
						self.activeSpeakerName = activeSpeakerNameTmp
						if (activeSpeakerParticipantBis != nil && !activeSpeakerParticipantBis!.address.equal(address2: activeSpeakerParticipantTmp.address))
							|| ( activeSpeakerParticipantBis == nil) {
							self.participantList = participantListTmp
						}
					}
				}
			})
			conference.addDelegate(delegate: self.conferenceDelegate!)
		}
	}
	
	func terminateCall() {
		coreContext.doOnCoreQueue { core in
			if self.currentCall != nil {
				self.telecomManager.terminateCall(call: self.currentCall!)
			}
			
			if core.callsNb == 0 {
				DispatchQueue.main.async {
					self.timer.upstream.connect().cancel()
					self.currentCall = nil
				}
			}
		}
	}
	
	func acceptCall() {
		withAnimation {
			telecomManager.outgoingCallStarted = false
			telecomManager.callInProgress = true
			telecomManager.callDisplayed = true
			telecomManager.callStarted = true
		}
		
		coreContext.doOnCoreQueue { core in
			if self.currentCall != nil {
				self.telecomManager.acceptCall(core: core, call: self.currentCall!, hasVideo: false)
			}
		}
		
		timer.upstream.connect().cancel()
	}
	
	func toggleMuteMicrophone() {
		coreContext.doOnCoreQueue { core in
			if self.currentCall != nil {
				if !core.micEnabled && !self.currentCall!.microphoneMuted {
					core.micEnabled = true
				} else {
					self.currentCall!.microphoneMuted = !self.currentCall!.microphoneMuted
				}
				
				let micMuttedTmp = self.currentCall!.microphoneMuted || !core.micEnabled
				DispatchQueue.main.async {
					self.micMutted = micMuttedTmp
				}
				
				Log.info(
					"[CallViewModel] Microphone mute switch \(self.micMutted)"
				)
			}
		}
	}
	
	func displayMyVideo() {
		coreContext.doOnCoreQueue { core in
			guard let call = self.currentCall else { return }

			guard call.state == .StreamsRunning else {
				Log.warn("\(CallViewModel.TAG) displayMyVideo called in invalid state: \(call.state), skipping update")
				return
			}
			
			do {
				let params = try core.createCallParams(call: call)
				let isSending = params.videoEnabled
					&& (params.videoDirection == .SendRecv || params.videoDirection == .SendOnly)
				let isReceiving = params.videoEnabled
					&& (params.videoDirection == .SendRecv || params.videoDirection == .RecvOnly)
				let willSend = !isSending

				params.videoEnabled = willSend || isReceiving
				params.videoDirection = self.videoDirection(sending: willSend, receiving: isReceiving)
				Log.info("\(CallViewModel.TAG) Local video will be \(willSend ? "enabled" : "disabled")")
				
				try call.update(params: params)
				
				DispatchQueue.main.asyncAfter(deadline: .now() + (willSend ? 1 : 0)) {
					if willSend {
						self.videoDisplayed = false
					}
					self.videoDisplayed = willSend
				}
			} catch {
				Log.error("\(CallViewModel.TAG) Failed to update video params: \(error)")
			}
		}
	}

	func cycleVideoMode() {
		coreContext.doOnCoreQueue { core in
			guard let call = self.currentCall else { return }

			guard call.state == .StreamsRunning else {
				Log.warn("\(CallViewModel.TAG) cycleVideoMode called in invalid state: \(call.state), skipping update")
				return
			}

			do {
				let params = try core.createCallParams(call: call)
				let isSending = params.videoEnabled
					&& (params.videoDirection == .SendRecv || params.videoDirection == .SendOnly)
				let isReceiving = params.videoEnabled
					&& (params.videoDirection == .SendRecv || params.videoDirection == .RecvOnly)

				let nextMode: (sending: Bool, receiving: Bool)
				switch (isSending, isReceiving) {
				case (true, true):
					nextMode = (false, true)
				case (false, true):
					nextMode = (true, false)
				default:
					nextMode = (true, true)
				}

				params.videoEnabled = nextMode.sending || nextMode.receiving
				params.videoDirection = self.videoDirection(
					sending: nextMode.sending,
					receiving: nextMode.receiving
				)
				try call.update(params: params)

				DispatchQueue.main.async {
					self.callerVideoEnabled = nextMode.receiving
					if nextMode.sending && !isSending {
						self.videoDisplayed = false
						DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
							self.videoDisplayed = true
						}
					} else {
						self.videoDisplayed = nextMode.sending
					}
				}

				Log.info(
					"\(CallViewModel.TAG) Cycled video mode to sending=\(nextMode.sending), receiving=\(nextMode.receiving)"
				)
			} catch {
				Log.error("\(CallViewModel.TAG) Failed to cycle video mode: \(error)")
			}
		}
	}

	func toggleCallerVideo() {
		coreContext.doOnCoreQueue { core in
			guard let call = self.currentCall else { return }

			guard call.state == .StreamsRunning else {
				Log.warn("\(CallViewModel.TAG) toggleCallerVideo called in invalid state: \(call.state), skipping update")
				return
			}

			do {
				let params = try core.createCallParams(call: call)
				let isSending = params.videoEnabled
					&& (params.videoDirection == .SendRecv || params.videoDirection == .SendOnly)
				let isReceiving = params.videoEnabled
					&& (params.videoDirection == .SendRecv || params.videoDirection == .RecvOnly)
				let willReceive = !isReceiving

				params.videoEnabled = isSending || willReceive
				params.videoDirection = self.videoDirection(sending: isSending, receiving: willReceive)
				try call.update(params: params)

				DispatchQueue.main.async {
					self.callerVideoEnabled = willReceive
				}
				Log.info("\(CallViewModel.TAG) Caller video will be \(willReceive ? "enabled" : "disabled")")
			} catch {
				Log.error("\(CallViewModel.TAG) Failed to update caller video params: \(error)")
			}
		}
	}

	private func videoDirection(sending: Bool, receiving: Bool) -> MediaDirection {
		switch (sending, receiving) {
		case (true, true):
			return .SendRecv
		case (true, false):
			return .SendOnly
		case (false, true):
			return .RecvOnly
		case (false, false):
			return .Inactive
		}
	}

	
	func toggleVideoMode(isAudioOnlyMode: Bool) {
		coreContext.doOnCoreQueue { core in
			if self.currentCall != nil {
				do {
					let params = try core.createCallParams(call: self.currentCall)
					
					params.videoEnabled = !isAudioOnlyMode
					
					try self.currentCall!.update(params: params)
				} catch {
					
				}
			}
		}
	}
	
	func switchCamera() {
		coreContext.doOnCoreQueue { core in
			let currentDevice = core.videoDevice
			Log.info("[CallViewModel] Current camera device is \(currentDevice ?? "nil")")
			
			core.videoDevicesList.forEach { camera in
				if camera != currentDevice && camera != "StaticImage: Static picture" {
					Log.info("[CallViewModel] New camera device will be \(camera)")
					do {
						try core.setVideodevice(newValue: camera)
					} catch _ {
						
					}
				}
			}
		}
	}
	
	func toggleRecording() {
		coreContext.doOnCoreQueue { _ in
			guard let call = self.currentCall, let params = call.params else { return }

			if params.isRecording || self.callScreenRecorder.hasActiveRecording {
				Log.info("[CallViewModel] Stopping call screen and audio recording")
				if params.isRecording {
					call.stopRecording()
				}

				DispatchQueue.main.async {
					self.isRecording = false
				}
				self.stopScreenRecordingIfNeeded(showToast: true)
			} else {
				Log.info("[CallViewModel] Starting call screen and audio recording")
				let audioRecordingPath = params.recordFile
				self.callScreenRecorder.start(audioRecordingPath: audioRecordingPath) { result in
					switch result {
					case .success:
						Log.info("[CallViewModel] Screen recording started")
					case .failure(let error):
						Log.error("[CallViewModel] Screen recording failed to start; recording audio-only: \(error)")
					}

					// Start Linphone's mixed call audio only after ReplayKit is running so
					// the WAV and screen video begin at the same point in time.
					self.coreContext.doOnCoreQueue { _ in
						guard call.state != .End && call.state != .Error && call.state != .Released else { return }
						call.startRecording()
						let audioRecordingStarted = call.params?.isRecording ?? false

						DispatchQueue.main.async {
							self.isRecording = audioRecordingStarted
							if audioRecordingStarted {
								ToastViewModel.shared.show("Success_call_is_being_recorded")
							}
						}

						if !audioRecordingStarted {
							Log.error("[CallViewModel] Linphone audio recording failed to start")
						}
					}
				}
			}
		}
	}

	private func stopScreenRecordingIfNeeded(showToast: Bool) {
		guard callScreenRecorder.hasActiveRecording else {
			if showToast {
				DispatchQueue.main.async {
					ToastViewModel.shared.show("Success_call_has_been_recorded")
				}
			}
			return
		}

		callScreenRecorder.stop { result in
			switch result {
			case .success(let outputURL):
				Log.info("[CallViewModel] Call screen recording saved to \(outputURL.path)")
			case .failure(let error):
				Log.error("[CallViewModel] Failed to save call screen recording; keeping audio fallback: \(error)")
			}

			if showToast {
				DispatchQueue.main.async {
					ToastViewModel.shared.show("Success_call_has_been_recorded")
				}
			}
		}
	}
	
	func togglePause() {
		coreContext.doOnCoreQueue { _ in
			if self.currentCall != nil && self.currentCall!.remoteAddress != nil {
				do {
					if self.isCallPaused() {
						Log.info("[CallViewModel] Resuming call \(self.currentCall!.remoteAddress!.asStringUriOnly())")
						try self.currentCall!.resume()
						
						DispatchQueue.main.async {
							self.isPaused = false
						}
					} else {
						Log.info("[CallViewModel] Pausing call \(self.currentCall!.remoteAddress!.asStringUriOnly())")
						try self.currentCall!.pause()
						
						DispatchQueue.main.async {
							self.isPaused = true
						}
					}
				} catch _ {
					
				}
			}
		}
	}
	
	func isCallPaused() -> Bool {
		var result = false
		if self.currentCall != nil {
			switch self.currentCall!.state {
			case Call.State.Paused, Call.State.Pausing:
				result = true
			default:
				result = false
			}
		}
		return result
	}
	
	func counterToMinutes() -> String {
		let currentTime = timeElapsed
		let seconds = currentTime % 60
		let minutes = String(format: "%02d", Int(currentTime / 60))
		let hours = String(format: "%02d", Int(currentTime / 3600))
		
		if Int(currentTime / 3600) > 0 {
			return "\(hours):\(minutes):\(seconds < 10 ? "0" : "")\(seconds)"
		} else {
			return "\(minutes):\(seconds < 10 ? "0" : "")\(seconds)"
		}
	}
	
	func isHeadPhoneAvailable() -> Bool {
		guard let availableInputs = AVAudioSession.sharedInstance().availableInputs else {return false}
		for inputDevice in availableInputs {
			if inputDevice.portType == .headsetMic  || inputDevice.portType == .headphones {
				return true
			}
		}
		return false
	}
	
	func orientationUpdate(orientation: UIDeviceOrientation) {
		coreContext.doOnCoreQueue { core in
			let oldLinphoneOrientation = core.deviceRotation
			var newRotation = 0
			switch orientation {
			case .portrait:
				newRotation = 0
			case .portraitUpsideDown:
				newRotation = 180
			case .landscapeRight:
				newRotation = 90
			case .landscapeLeft:
				newRotation = 270
			default:
				newRotation = oldLinphoneOrientation
			}
			
			if oldLinphoneOrientation != newRotation {
				core.deviceRotation = newRotation
			}
		}
	}
	
	func skipZrtpAuthentication() {
		Log.info(
			"[ZRTPPopup] User skipped SAS validation in ZRTP call"
		)
		
		coreContext.doOnCoreQueue { core in
			if core.currentCall != nil {
				core.currentCall!.skipZrtpAuthentication()
			}
		}
	}
	
	func updateZrtpSas(authTokenClicked: String) {
		coreContext.doOnCoreQueue { core in
			if core.currentCall != nil {
				if authTokenClicked.isEmpty {
					Log.error(
						"[ZRTPPopup] Doing a fake ZRTP SAS check with empty token because user clicked on 'Not Found' button!"
					)
				} else {
					Log.info(
						"[ZRTPPopup] Checking if ZRTP SAS auth token \(authTokenClicked) is the right one"
					)
				}
				core.currentCall!.checkAuthenticationTokenSelected(selectedValue: authTokenClicked)
			}
		}
	}
	
	func remoteAuthenticationTokens() {
		coreContext.doOnCoreQueue { core in
			if core.currentCall != nil {
				let tokens = core.currentCall!.remoteAuthenticationTokens
				if !tokens.isEmpty {
					DispatchQueue.main.async {
						self.letters1 = tokens[0]
						self.letters2 = tokens[1]
						self.letters3 = tokens[2]
						self.letters4 = tokens[3]
					}
				}
			}
		}
	}
	
	private func updateEncryption(withToast: Bool) {
		coreContext.doOnCoreQueue { _ in
			if self.currentCall != nil && self.currentCall!.currentParams != nil {
				switch self.currentCall!.currentParams!.mediaEncryption {
				case MediaEncryption.ZRTP:
					let authToken = self.currentCall!.localAuthenticationToken
					let isDeviceTrusted = self.currentCall!.authenticationTokenVerified && authToken != nil
					
					Log.info(
						"[CallViewModel] Current call media encryption is ZRTP, auth token is \(isDeviceTrusted ? "trusted" : "not trusted yet")"
					)
					
					let cacheMismatchFlag = self.currentCall!.zrtpCacheMismatchFlag
					let isRemoteDeviceTrustedTmp = !cacheMismatchFlag && isDeviceTrusted
					
					/*
					 let securityLevel = isDeviceTrusted ? SecurityLevel.Safe : SecurityLevel.Encrypted
					 let avatarModel = contact
					 if (avatarModel != nil) {
					 avatarModel.trust.postValue(securityLevel)
					 contact.postValue(avatarModel!!)
					 } else {
					 Log.error("$TAG No avatar model found!")
					 }
					 */
					
					DispatchQueue.main.async {
						self.isRemoteDeviceTrusted = isRemoteDeviceTrustedTmp
						self.isMediaEncrypted = true
						self.isZrtp = true
						self.cacheMismatch = cacheMismatchFlag
						self.isNotEncrypted = false
						
						if isDeviceTrusted && withToast {
							ToastViewModel.shared.show("Info_call_securised")
						}
					}
					
					if !isDeviceTrusted && authToken != nil && !authToken!.isEmpty {
						Log.info("[CallViewModel] Showing ZRTP SAS confirmation dialog")
						self.showZrtpSasDialog(authToken: authToken!)
					}
				case MediaEncryption.SRTP, MediaEncryption.DTLS:
					DispatchQueue.main.async {
						self.isMediaEncrypted = true
						self.isZrtp = false
						self.isNotEncrypted = false
					}
				case MediaEncryption.None:
					let isMediaEncryptedTmp = self.currentCall?.params?.mediaEncryption != .None && self.currentCall?.params?.mediaEncryption != .ZRTP
					let isNotEncryptedTmp = self.currentCall?.params?.mediaEncryption == .None
					
					DispatchQueue.main.async {
						self.isMediaEncrypted = isMediaEncryptedTmp
						self.isZrtp = false
						self.isNotEncrypted = isNotEncryptedTmp
					}
				}
			}
		}
	}
	
	func showZrtpSasDialogIfPossible() {
		if currentCall != nil && currentCall!.currentParams != nil && currentCall!.currentParams!.mediaEncryption == MediaEncryption.ZRTP {
			let authToken = currentCall!.localAuthenticationToken
			let isDeviceTrusted = currentCall!.authenticationTokenVerified && authToken != nil
			Log.info(
				"[CallViewModel] Current call media encryption is ZRTP, auth token is \(isDeviceTrusted ? "trusted" : "not trusted yet")"
			)
			if authToken != nil && !authToken!.isEmpty {
				showZrtpSasDialog(authToken: authToken!)
			}
		}
	}
	
	private func showZrtpSasDialog(authToken: String) {
		if self.currentCall != nil {
			let upperCaseAuthToken = authToken.localizedUppercase
			
			let mySubstringPrefix = upperCaseAuthToken.prefix(2)
			
			let mySubstringSuffix = upperCaseAuthToken.suffix(2)
			
			DispatchQueue.main.async {
				switch self.currentCall!.dir {
				case Call.Dir.Incoming:
					self.upperCaseAuthTokenToRead = String(mySubstringPrefix)
					self.upperCaseAuthTokenToListen = String(mySubstringSuffix)
				default:
					self.upperCaseAuthTokenToRead = String(mySubstringSuffix)
					self.upperCaseAuthTokenToListen = String(mySubstringPrefix)
				}
				
				self.zrtpPopupDisplayed = true
			}
		}
	}
	
	func transferClicked() {
		coreContext.doOnCoreQueue { core in
			let callToTransferTo = core.calls.last { call in
				call.state == Call.State.Paused && call.callLog?.callId != self.currentCall?.callLog?.callId
			}
			
			if callToTransferTo == nil {
				Log.error(
					"[CallViewModel] Couldn't find a call in Paused state to transfer current call to"
				)
			} else {
				if self.currentCall != nil && self.currentCall!.remoteAddress != nil && callToTransferTo!.remoteAddress != nil {
					Log.info(
						"[CallViewModel] Doing an attended transfer between currently displayed call \(self.currentCall!.remoteAddress!.asStringUriOnly()) "
						+ "and paused call \(callToTransferTo!.remoteAddress!.asStringUriOnly())"
					)
					
					do {
						try callToTransferTo!.transferToAnother(dest: self.currentCall!)
						Log.info("[CallViewModel] Attended transfer is successful")
					} catch _ {
						DispatchQueue.main.async {
							ToastViewModel.shared.show("Failed_toast_call_transfer_failed")
						}
						
						Log.error("[CallViewModel] Failed to make attended transfer!")
					}
				}
			}
		}
	}
	
	func blindTransferCallTo(toAddress: Address) {
		if self.currentCall != nil && self.currentCall!.remoteAddress != nil {
			Log.info(
				"[CallViewModel] Call \(self.currentCall!.remoteAddress!.asStringUriOnly()) is being blindly transferred to \(toAddress.asStringUriOnly())"
			)
			
			do {
				try self.currentCall!.transferTo(referTo: toAddress)
				Log.info("[CallViewModel] Blind call transfer is successful")
			} catch _ {
				DispatchQueue.main.async {
					ToastViewModel.shared.show("Failed_toast_call_transfer_failed")
				}
				Log.error("[CallViewModel] Failed to make blind call transfer!")
			}
		}
	}
	
	func attendedTransferCallTo(to: Call) {
		if self.currentCall != nil && self.currentCall!.remoteAddress != nil {
			Log.info(
				"[CallViewModel] Call \(self.currentCall!.remoteAddress!.asStringUriOnly()) is being transferred to \(to.remoteAddress?.asStringUriOnly() ?? "")"
			)
			
			do {
				try self.currentCall!.transferToAnother(dest: to)
				Log.info("[CallViewModel] Blind call transfer is successful")
			} catch _ {
				DispatchQueue.main.async {
					ToastViewModel.shared.show("Failed_toast_call_transfer_failed")
				}
				Log.error("[CallViewModel] Failed to make blind call transfer!")
			}
		}
	}
	
	func toggleAdminParticipant(index: Int) {
		coreContext.doOnCoreQueue { _ in
			self.currentCall?.conference?.participantList.forEach({ participant in
				if participant.address != nil && self.participantList[index].address.clone() != nil && participant.address!.equal(address2: self.participantList[index].address.clone()!) {
					self.currentCall?.conference?.setParticipantAdminStatus(participant: participant, isAdmin: !participant.isAdmin)
				}
			})
		}
	}
	
	func removeParticipant(index: Int) {
		coreContext.doOnCoreQueue { _ in
			self.currentCall?.conference?.participantList.forEach({ participant in
				if participant.address != nil && self.participantList[index].address.clone() != nil && participant.address!.equal(address2: self.participantList[index].address.clone()!) {
					do {
						try self.currentCall?.conference?.removeParticipant(participant: participant)
					} catch {
						
					}
				}
			})
		}
	}
	
	func updateCallQualityIcon() {
		DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
			self.coreContext.doOnCoreQueue { core in
				if self.currentCall != nil {
					let quality = self.currentCall!.currentQuality
					let icon = switch floor(quality) {
					case 4, 5: "cell-signal-full"
					case 3: "cell-signal-high"
					case 2: "cell-signal-medium"
					case 1: "cell-signal-low"
					default: "cell-signal-none"
					}
					
					DispatchQueue.main.async {
						self.qualityValue = quality
						self.qualityIcon = icon
					}
					
					if core.callsNb > 0 {
						self.updateCallQualityIcon()
					}
				}
			}
		}
	}
	
	func mergeCallsIntoConference() {
		self.coreContext.doOnCoreQueue { core in
			let callsCount = core.callsNb
			let defaultAccount = core.defaultAccount
			var subject = ""
			
			if defaultAccount != nil && defaultAccount!.params != nil && defaultAccount!.params!.audioVideoConferenceFactoryAddress != nil {
				Log.info("[CallViewModel] Merging \(callsCount) calls into a remotely hosted conference")
				subject = "Remote group call"
			} else {
				Log.info("[CallViewModel] Merging \(callsCount) calls into a locally hosted conference")
				subject = "Local group call"
			}
			do {
				let params = try core.createConferenceParams(conference: nil)
				params.subject = subject
				// Prevent group call to start in audio only layout
				params.videoEnabled = true
				
				let conference = try core.createConferenceWithParams(params: params)
				try conference.addParticipants(calls: core.calls)
			} catch {
				
			}
		}
	}
	
	func addParticipants(participantsToAdd: [SelectedAddressModel]) {
		var list: [SelectedAddressModel] = []
		for selectedAddr in participantsToAdd {
			if let found = list.first(where: { $0.address.weakEqual(address2: selectedAddr.address) }) {
				Log.info("\(CallViewModel.TAG) Participant \(found.address.asStringUriOnly()) already in list, skipping")
				continue
			}
			
			list.append(selectedAddr)
			Log.info("\(CallViewModel.TAG) Added participant \(selectedAddr.address.asStringUriOnly())")
		}
		
		do {
			try self.currentCall!.conference?.addParticipants(addresses: list.map { $0.address })
		} catch {
			
		}
		
		Log.info("\(CallViewModel.TAG) \(list.count) participants added to conference")
	}
	
	func createConversation() {
		guard let call = currentCall else { return }
		
		self.operationInProgress = true
		CoreContext.shared.doOnCoreQueue { _ in
			if let existingConversation = self.lookupCurrentCallConversation(call: call) {
				Log.info("\(CallViewModel.TAG) Found existing conversation \(LinphoneUtils.getConversationId(chatRoom: existingConversation)), going to it")
				
				let model = ConversationModel(chatRoom: existingConversation)
				DispatchQueue.main.async {
					SharedMainViewModel.shared.displayedConversation = model
					self.operationInProgress = false
				}
			} else {
				Log.info("\(CallViewModel.TAG) No existing conversation was found, let's create it")
				self.createCurrentCallConversation(call: call)
			}
		}
	}

	func sendVideoEmojiEffect(_ effect: VideoEmojiEffect) {
		guard videoEmojiEffectsAvailable,
		      let callID = currentCall?.callLog?.callId,
		      !callID.isEmpty,
		      let peer = VideoEmojiEffectPolicy.normalizedSIPIdentity(remoteAddressString) else {
			return
		}

		let now = ProcessInfo.processInfo.systemUptime
		switch videoEmojiEffectRateLimiter.submit(effect, at: now) {
		case .sendNow(let effectToSend):
			submitVideoEmojiEffect(effectToSend, callID: callID, normalizedPeer: peer)
		case .queued:
			scheduleVideoEmojiEffectDrain(callID: callID, normalizedPeer: peer)
		case .dropped:
			showVideoEmojiEffectFeedback(VideoEmojiEffectFeedback(effect: effect, state: .dropped))
		}
	}

	private func scheduleVideoEmojiEffectDrain(callID: String, normalizedPeer: String) {
		videoEmojiEffectDrainWorkItem?.cancel()
		guard let delay = videoEmojiEffectRateLimiter.nextDelay(at: ProcessInfo.processInfo.systemUptime) else {
			return
		}

		let workItem = DispatchWorkItem { [weak self] in
			guard let self else { return }
			guard self.videoEmojiEffectsAvailable,
			      self.currentCall?.callLog?.callId == callID,
			      VideoEmojiEffectPolicy.normalizedSIPIdentity(self.remoteAddressString) == normalizedPeer else {
				self.resetVideoEmojiEffectState()
				return
			}

			let effects = self.videoEmojiEffectRateLimiter.dequeueAvailable(
				at: ProcessInfo.processInfo.systemUptime
			)
			effects.forEach {
				self.submitVideoEmojiEffect($0, callID: callID, normalizedPeer: normalizedPeer)
			}
			self.scheduleVideoEmojiEffectDrain(callID: callID, normalizedPeer: normalizedPeer)
		}
		videoEmojiEffectDrainWorkItem = workItem
		DispatchQueue.main.asyncAfter(deadline: .now() + max(0.01, delay + 0.005), execute: workItem)
	}

	private func submitVideoEmojiEffect(
		_ effect: VideoEmojiEffect,
		callID: String,
		normalizedPeer: String
	) {
		let body = VideoEmojiEffectPolicy.wireBody(for: effect)
		coreContext.doOnCoreQueue { [weak self] core in
			guard let self else { return }
			guard let call = self.currentCall,
			      call.callLog?.callId == callID,
			      call.state == .StreamsRunning,
			      let remoteAddress = call.remoteAddress,
			      VideoEmojiEffectPolicy.normalizedSIPIdentity(remoteAddress.asStringUriOnly()) == normalizedPeer,
			      let currentParams = call.currentParams,
			      currentParams.videoEnabled,
			      currentParams.videoDirection != .Inactive else {
				return
			}

			do {
				let room = try self.oneToOneBasicChatRoom(
					core: core,
					call: call,
					remoteAddress: remoteAddress
				)
				let message = try room.createMessageFromUtf8(message: body)
				let delegateID = UUID()
				let delegate = ChatMessageDelegateStub(onMsgStateChanged: { [weak self] _, state in
					guard let self else { return }
					switch VideoEmojiEffectDeliveryOutcome.from(state) {
					case .failed:
						self.videoEmojiEffectMessageDelegates.removeValue(forKey: delegateID)
						DispatchQueue.main.async {
							self.showVideoEmojiEffectFeedback(
								VideoEmojiEffectFeedback(effect: effect, state: .failed)
							)
						}
					case .delivered:
						self.videoEmojiEffectMessageDelegates.removeValue(forKey: delegateID)
					case .pending:
						break
					}
				})
				self.videoEmojiEffectMessageDelegates[delegateID] = VideoEmojiEffectMessageDelegateHolder(
					message: message,
					delegate: delegate
				)
				message.send()
				Log.info("\(CallViewModel.TAG) Submitted video emoji effect to \(normalizedPeer)")
				DispatchQueue.main.async {
					self.showVideoEmojiEffectFeedback(
						VideoEmojiEffectFeedback(effect: effect, state: .sent)
					)
				}
			} catch {
				Log.error("\(CallViewModel.TAG) Failed to send video emoji effect: \(error.localizedDescription)")
				DispatchQueue.main.async {
					self.showVideoEmojiEffectFeedback(
						VideoEmojiEffectFeedback(effect: effect, state: .failed)
					)
				}
			}
		}
	}

	private func oneToOneBasicChatRoom(
		core: Core,
		call: Call,
		remoteAddress: Address
	) throws -> ChatRoom {
		let localAddress = call.callLog?.localAddress
		let account = localAddress.flatMap { LinphoneUtils.getAccountForAddress(address: $0) }
			?? core.defaultAccount
		let params = try core.createConferenceParams(conference: nil)
		params.chatEnabled = true
		params.groupEnabled = false
		params.account = account
		params.securityLevel = .None
		params.chatParams?.backend = .Basic

		let participants = [remoteAddress]
		if let existingRoom = core.searchChatRoom(
			params: params,
			localAddr: localAddress ?? account?.params?.identityAddress,
			remoteAddr: nil,
			participants: participants
		) {
			return existingRoom
		}

		return try core.createChatRoom(params: params, participants: participants)
	}

	private func showVideoEmojiEffectFeedback(_ feedback: VideoEmojiEffectFeedback) {
		videoEmojiEffectFeedback = feedback
		let token = UUID()
		videoEmojiEffectFeedbackToken = token
		DispatchQueue.main.asyncAfter(deadline: .now() + 1.25) {
			guard self.videoEmojiEffectFeedbackToken == token else { return }
			self.videoEmojiEffectFeedback = nil
		}
	}

	private func resetVideoEmojiEffectState() {
		videoEmojiEffectDrainWorkItem?.cancel()
		videoEmojiEffectDrainWorkItem = nil
		videoEmojiEffectRateLimiter.reset()
		videoEmojiEffectFeedbackToken = UUID()
		videoEmojiEffectFeedback = nil
	}

	func sendMessageDuringCall(messageText: String) {
		let text = messageText.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !text.isEmpty, let call = currentCall else {
			return
		}

		CoreContext.shared.doOnCoreQueue { [weak self] core in
			guard let self,
			      self.currentCall?.callLog?.callId == call.callLog?.callId else { return }
			do {
				let chatRoom = try self.inCallMessagingRoom(core: core, call: call)
				let message = try chatRoom.createMessageFromUtf8(message: text)
				message.send()
				chatRoom.stopComposing()
				Log.info(
					"\(CallViewModel.TAG) Submitted in-call SIP text to \(chatRoom.peerAddress?.asStringUriOnly() ?? "active peer")"
				)

				DispatchQueue.main.async {
					SoundPlayer.shared.playOutgoingMessage()
				}
			} catch {
				Log.error("\(CallViewModel.TAG) Failed to send in-call message: \(error.localizedDescription)")
				DispatchQueue.main.async {
					ToastViewModel.shared.show("Error: Failed to send message")
				}
			}
		}
	}

	func setInCallComposing(isComposing: Bool) {
		guard let call = currentCall else {
			return
		}

		CoreContext.shared.doOnCoreQueue { [weak self] core in
			guard let self,
			      self.currentCall?.callLog?.callId == call.callLog?.callId else { return }
			do {
				let chatRoom = try self.inCallMessagingRoom(core: core, call: call)
				if isComposing {
					chatRoom.composeTextMessage()
				} else {
					chatRoom.stopComposing()
				}
			} catch {
				Log.warn("\(CallViewModel.TAG) Can't update in-call composing state: \(error.localizedDescription)")
			}
		}
	}

	private func inCallMessagingRoom(core: Core, call: Call) throws -> ChatRoom {
		if call.conference != nil {
			guard let chatRoom = call.conference?.chatRoom else {
				throw InCallMessagingError.missingConferenceChatRoom
			}
			return chatRoom
		}

		guard let remoteAddress = call.remoteAddress else {
			throw InCallMessagingError.missingRemoteAddress
		}
		return try oneToOneBasicChatRoom(core: core, call: call, remoteAddress: remoteAddress)
	}
	
	func lookupCurrentCallConversation(call: Call) -> ChatRoom? {
		let localAddress = call.callLog?.localAddress
		let remoteAddress = call.remoteAddress
		
		let existingConversation: ChatRoom?
		if call.conference != nil {
			existingConversation = call.conference?.chatRoom
		} else {
			let params = getChatRoomParams(call: call)
			let participants = [remoteAddress!]
			existingConversation = call.core?.searchChatRoom(
				params: params,
				localAddr: localAddress,
				remoteAddr: nil,
				participants: participants
			)
		}
		
		if existingConversation != nil {
			Log.info("\(CallViewModel.TAG) Found existing conversation \(existingConversation!.peerAddress?.asStringUriOnly() ?? "") found for current call with local address \(localAddress?.asStringUriOnly() ?? "") and remote address \(remoteAddress?.asStringUriOnly() ?? "")")
		} else {
			Log.warn("\(CallViewModel.TAG) No existing conversation found for current call with local address \(localAddress?.asStringUriOnly() ?? "") and remote address \(remoteAddress?.asStringUriOnly() ?? "")")
		}
		
		return existingConversation
	}
	
	func createCurrentCallConversation(call: Call) {
		if let remoteAddress = call.remoteAddress {
			let participants = [remoteAddress]
			let core = call.core
			DispatchQueue.main.async {
				self.operationInProgress = true
			}
			
			if let params = getChatRoomParams(call: call) {
				do {
					if core != nil {
						let chatRoom = try core!.createChatRoom(params: params, participants: participants)
						if params.chatParams?.backend == ChatRoom.Backend.FlexisipChat {
							if chatRoom.state == ChatRoom.State.Created {
								let chatRoomId = LinphoneUtils.getConversationId(chatRoom: chatRoom)
								Log.info("\(CallViewModel.TAG) 1-1 conversation \(chatRoomId) has been created")
								let model = ConversationModel(chatRoom: chatRoom)
								DispatchQueue.main.async {
									SharedMainViewModel.shared.displayedConversation = model
									self.operationInProgress = false
								}
							} else {
								Log.info("\(CallViewModel.TAG) Conversation isn't in Created state yet, wait for it")
								self.chatRoomAddDelegate(core: core!, chatRoom: chatRoom)
							}
						} else {
							let id = LinphoneUtils.getConversationId(chatRoom: chatRoom)
							Log.info("\(CallViewModel.TAG) Conversation successfully created \(id)")
							
							let model = ConversationModel(chatRoom: chatRoom)
							DispatchQueue.main.async {
								SharedMainViewModel.shared.displayedConversation = model
								self.operationInProgress = false
							}
							
						}
					}
				} catch {
					Log.error(
						"\(CallViewModel.TAG) Failed to create 1-1 conversation with \(remoteAddress.asStringUriOnly())"
					)
					DispatchQueue.main.async {
						self.operationInProgress = false
						ToastViewModel.shared.show("Failed_to_create_conversation_error")
					}
				}
			}
		}
	}
	
	func getChatRoomParams(call: Call) -> ConferenceParams? {
		let localAddress = call.callLog?.localAddress
		let remoteAddress = call.remoteAddress
		let core = call.core
		if let account = LinphoneUtils.getAccountForAddress(address: localAddress!) ?? LinphoneUtils.getDefaultAccount() {
			do {
				let params = try coreContext.mCore.createConferenceParams(conference: call.conference)
				params.chatEnabled = true
				params.groupEnabled = false
				params.subject = NSLocalizedString("conversation_one_to_one_hidden_subject", comment: "")
				params.account = account
				
				if let chatParams = params.chatParams {
					chatParams.ephemeralLifetime = 0 // Make sure ephemeral is disabled by default
					
					let sameDomain = remoteAddress?.domain == AppServices.corePreferences.defaultDomain && remoteAddress?.domain == account.params?.domain
					if account.params != nil && (account.params!.instantMessagingEncryptionMandatory && sameDomain) {
						Log.info(
							"\(CallViewModel.TAG) Account is in secure mode & domain matches, requesting E2E encryption"
						)
						chatParams.backend = ChatRoom.Backend.FlexisipChat
						params.securityLevel = Conference.SecurityLevel.EndToEnd
					} else if account.params != nil && !account.params!.instantMessagingEncryptionMandatory {
						if core != nil && LinphoneUtils.isEndToEndEncryptedChatAvailable(core: core!) {
							Log.info(
								"\(CallViewModel.TAG) Account is in interop mode but LIME is available, requesting E2E encryption"
							)
							chatParams.backend = ChatRoom.Backend.FlexisipChat
							params.securityLevel = Conference.SecurityLevel.EndToEnd
						} else {
							Log.info(
								"\(CallViewModel.TAG) Account is in interop mode but LIME isn't available, disabling E2E encryption"
							)
							chatParams.backend = ChatRoom.Backend.Basic
							params.securityLevel = Conference.SecurityLevel.None
						}
					} else {
						Log.error(
							"\(CallViewModel.TAG) Account is in secure mode, can't chat with SIP address of different domain \(remoteAddress?.asStringUriOnly() ?? "")"
						)
						return nil
					}
					return params
				} else {
					return nil
				}
			} catch {
				Log.error("\(CallViewModel.TAG) Can't create ConferenceParams \(remoteAddress?.asStringUriOnly() ?? "")")
				return nil
			}
		} else {
			return nil
		}
	}
	
	func goToConversation(model: ConversationModel) {
		if 	self.operationInProgress == false {
			DispatchQueue.main.async {
				self.operationInProgress = true
			}
			
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
				SharedMainViewModel.shared.displayedConversation = model
				self.operationInProgress = false
			}
		} else {
			DispatchQueue.main.async {
				SharedMainViewModel.shared.displayedConversation = model
				self.operationInProgress = false
			}
		}
	}
	
	func chatRoomAddDelegate(core: Core, chatRoom: ChatRoom) {
		self.chatRoomDelegate = ChatRoomDelegateStub(onStateChanged: { (chatRoom: ChatRoom, state: ChatRoom.State) in
			let state = chatRoom.state
			let id = LinphoneUtils.getChatRoomId(room: chatRoom)
			if state == ChatRoom.State.CreationFailed {
				Log.error("\(StartConversationViewModel.TAG) Conversation \(id) creation has failed!")
				chatRoom.removeDelegate(delegate: self.chatRoomDelegate!)
				self.chatRoomDelegate = nil
				DispatchQueue.main.async {
					self.operationInProgress = false
					ToastViewModel.shared.show("Failed_to_create_conversation_error")
				}
			}
		}, onConferenceJoined: { (chatRoom: ChatRoom, _: EventLog) in
			let state = chatRoom.state
			let id = LinphoneUtils.getChatRoomId(room: chatRoom)
			Log.info("\(StartConversationViewModel.TAG) Conversation \(id) \(chatRoom.subject ?? "") state changed: \(state)")
			if state == ChatRoom.State.Created {
				Log.info("\(StartConversationViewModel.TAG) Conversation \(id) successfully created")
				chatRoom.removeDelegate(delegate: self.chatRoomDelegate!)
				self.chatRoomDelegate = nil
				
				let model = ConversationModel(chatRoom: chatRoom)
				if 	self.operationInProgress == false {
					DispatchQueue.main.async {
						self.operationInProgress = true
					}
					
					DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
						SharedMainViewModel.shared.displayedConversation = model
						self.operationInProgress = false
					}
				} else {
					DispatchQueue.main.async {
						SharedMainViewModel.shared.displayedConversation = model
						self.operationInProgress = false
					}
				}
			} else if state == ChatRoom.State.CreationFailed {
				Log.error("\(StartConversationViewModel.TAG) Conversation \(id) creation has failed!")
				chatRoom.removeDelegate(delegate: self.chatRoomDelegate!)
				self.chatRoomDelegate = nil
				DispatchQueue.main.async {
					self.operationInProgress = false
					ToastViewModel.shared.show("Failed_to_create_conversation_error")
				}
			}
		})
		chatRoom.addDelegate(delegate: self.chatRoomDelegate!)
	}
	
	func changeDisplayedChatRoom(conversationModel: ConversationModel) {
		CoreContext.shared.doOnCoreQueue { core in
			let nilParams: ConferenceParams? = nil
			if let newChatRoom = core.searchChatRoom(params: nilParams, localAddr: nil, remoteAddr: conversationModel.chatRoom.peerAddress, participants: nil) {
				if LinphoneUtils.getChatRoomId(room: newChatRoom) == conversationModel.id {
					if self.sharedMainViewModel.displayedConversation == nil {
						DispatchQueue.main.async {
							withAnimation {
								self.sharedMainViewModel.displayedConversation = conversationModel
							}
						}
					} else {
						DispatchQueue.main.async {
							self.sharedMainViewModel.displayedConversation = nil
							DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
								withAnimation {
									self.sharedMainViewModel.displayedConversation = conversationModel
								}
							}
						}
					}
				}
			}
		}
	}
}
// swiftlint:enable type_body_length
// swiftlint:enable line_length
// swiftlint:enable cyclomatic_complexity
