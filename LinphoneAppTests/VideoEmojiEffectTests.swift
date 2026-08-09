/*
 * Copyright (c) 2010-2026 Belledonne Communications SARL.
 *
 * This file is part of linphone-iphone.
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 */

import XCTest
import linphonesw
@testable import LinphoneApp

final class VideoEmojiEffectTests: XCTestCase {
	func testPaletteContainsOnlyCanonicalEffectsInDisplayOrder() {
		XCTAssertEqual(
			VideoEmojiEffect.allCases.map(\.rawValue),
			[
				"❤️", "✨", "❓", "💦", "🎵",
				"🎉", "🌧️", "🎆", "😇", "👑",
				"🦋", "🫧", "🌸", "⭐", "💡",
				"💤", "🌈", "❄️", "⚡", "❗"
			]
		)
	}

	func testWireBodyIsExactlyOneSelectedUTF8Emoji() {
		let body = VideoEmojiEffectPolicy.wireBody(for: .hearts)

		XCTAssertEqual(body, "❤️")
		XCTAssertEqual(Array(body.utf8), Array("❤️".utf8))
		XCTAssertFalse(body.contains("\n"))
		XCTAssertEqual(body.trimmingCharacters(in: .whitespacesAndNewlines), body)
	}

	func testPeerGatingUsesNormalizedSIPAddressAndActiveVideoState() {
		let decoratedAddress = "Sophia <sips:Sophia67051226@SIP.Linphone.org;transport=tls>"

		XCTAssertEqual(
			VideoEmojiEffectPolicy.normalizedSIPIdentity(decoratedAddress),
			"sophia67051226@sip.linphone.org"
		)
		XCTAssertTrue(
			VideoEmojiEffectPolicy.isEligible(
				remoteAddress: decoratedAddress,
				isOneToOne: true,
				isStreaming: true,
				hasActiveVideo: true,
				isPaused: false
			)
		)
		XCTAssertFalse(
			VideoEmojiEffectPolicy.isEligible(
				remoteAddress: decoratedAddress,
				isOneToOne: true,
				isStreaming: true,
				hasActiveVideo: false,
				isPaused: false
			)
		)
		XCTAssertFalse(
			VideoEmojiEffectPolicy.isEligible(
				remoteAddress: "Sophia",
				isOneToOne: true,
				isStreaming: true,
				hasActiveVideo: true,
				isPaused: false
			)
		)
	}

	func testRateLimiterCapsFourPerSecondAndBoundsQueueAtEight() {
		var limiter = VideoEmojiEffectRateLimiter()
		let start = 100.0

		for _ in 0..<4 {
			XCTAssertEqual(limiter.submit(.sparkles, at: start), .sendNow(.sparkles))
		}
		for _ in 0..<8 {
			XCTAssertEqual(limiter.submit(.confetti, at: start), .queued)
		}
		XCTAssertEqual(limiter.pendingCount, 8)
		XCTAssertEqual(limiter.submit(.snow, at: start), .dropped)
		XCTAssertTrue(limiter.dequeueAvailable(at: start + 0.5).isEmpty)

		XCTAssertEqual(limiter.dequeueAvailable(at: start + 1.01), Array(repeating: .confetti, count: 4))
		XCTAssertEqual(limiter.pendingCount, 4)
		XCTAssertEqual(limiter.dequeueAvailable(at: start + 2.02), Array(repeating: .confetti, count: 4))
		XCTAssertEqual(limiter.pendingCount, 0)
	}

	func testDeliveryFailureIsTerminalAndNotRetried() {
		XCTAssertEqual(VideoEmojiEffectDeliveryOutcome.from(.InProgress), .pending)
		XCTAssertEqual(VideoEmojiEffectDeliveryOutcome.from(.DeliveredToUser), .delivered)
		XCTAssertEqual(VideoEmojiEffectDeliveryOutcome.from(.NotDelivered), .failed)
		XCTAssertEqual(VideoEmojiEffectDeliveryOutcome.from(.FileTransferError), .failed)
	}
}
