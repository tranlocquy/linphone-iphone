/*
 * Copyright (c) 2010-2025 Belledonne Communications SARL.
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

import AVFoundation
import Combine

final class SoundPlayer: ObservableObject {
	static let shared = SoundPlayer()

	private static let messageSoundVolumeKey = "messageSoundVolume"
	private static let defaultMessageSoundVolume = 0.35

	@Published private(set) var messageSoundVolume: Double
	private var player: AVAudioPlayer?

	private init() {
		if UserDefaults.standard.object(forKey: Self.messageSoundVolumeKey) != nil {
			messageSoundVolume = min(
				max(UserDefaults.standard.double(forKey: Self.messageSoundVolumeKey), 0),
				1
			)
		} else {
			messageSoundVolume = Self.defaultMessageSoundVolume
		}
	}

	func setMessageSoundVolume(_ volume: Double) {
		let clampedVolume = min(max(volume, 0), 1)
		messageSoundVolume = clampedVolume
		player?.volume = Float(clampedVolume)
		UserDefaults.standard.set(clampedVolume, forKey: Self.messageSoundVolumeKey)
	}

	func playIncomingMessage() {
		guard let url = Bundle.main.url(
			forResource: "incoming_chat",
			withExtension: "wav"
		) else {
			print("Sound not found")
			return
		}

		play(url: url)
	}

	func playOutgoingMessage() {
		playIncomingMessage()
	}

	private func play(url: URL) {
		guard messageSoundVolume > 0 else { return }
		configureNotificationAudioSession()

		do {
			player = try AVAudioPlayer(contentsOf: url)
			player?.volume = Float(messageSoundVolume)
			player?.prepareToPlay()
			player?.play()
		} catch {
			print("Audio error:", error)
		}
	}

	private func configureNotificationAudioSession() {
		do {
			try configureAudio(.notification)
		} catch {
			print("Audio session error: \(error)")
		}
	}
}
