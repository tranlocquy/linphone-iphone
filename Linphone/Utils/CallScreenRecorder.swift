/*
 * Copyright (c) 2010-2026 Belledonne Communications SARL.
 *
 * This file is part of linphone-iphone
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 */

import Foundation
import ReplayKit
import AVFoundation

/// Records the visible call UI and combines it with Linphone's mixed call audio.
/// ReplayKit does not expose VoIP-call audio, so its silent audio track is
/// replaced with the WAV produced by Linphone before the final MP4 is saved.
final class CallScreenRecorder {
	static let shared = CallScreenRecorder()

	private enum RecorderError: LocalizedError {
		case unavailable
		case notRecording
		case missingOutputURL
		case missingVideoTrack
		case missingAudioTrack
		case unsupportedAudioFormat
		case exportUnavailable

		var errorDescription: String? {
			switch self {
			case .unavailable:
				return "Screen recording is unavailable"
			case .notRecording:
				return "No screen recording is in progress"
			case .missingOutputURL:
				return "The screen recording output file is unavailable"
			case .missingVideoTrack:
				return "The screen recording has no video track"
			case .missingAudioTrack:
				return "The call recording has no audio track"
			case .unsupportedAudioFormat:
				return "The call recording audio format cannot be normalized"
			case .exportUnavailable:
				return "The video and call audio could not be combined"
			}
		}
	}

	private let recorder = RPScreenRecorder.shared()
	private var outputURL: URL?
	private var screenCaptureURL: URL?
	private var audioFallbackURL: URL?
	private var isStarting = false
	private var stopAfterStarting = false
	private var pendingStopCompletion: ((Result<URL, Error>) -> Void)?

	var hasActiveRecording: Bool {
		isStarting || recorder.isRecording || outputURL != nil
	}

	private init() {}

	func start(
		audioRecordingPath: String?,
		completion: @escaping (Result<Void, Error>) -> Void
	) {
		DispatchQueue.main.async {
			guard self.recorder.isAvailable else {
				completion(.failure(RecorderError.unavailable))
				return
			}

			guard !self.hasActiveRecording else {
				completion(.success(()))
				return
			}

			do {
				let paths = try self.makeOutputURLs(audioRecordingPath: audioRecordingPath)
				self.outputURL = paths.video
				self.screenCaptureURL = paths.screenCapture
				self.audioFallbackURL = paths.audioFallback
				if FileManager.default.fileExists(atPath: paths.video.path) {
					try FileManager.default.removeItem(at: paths.video)
				}
				if FileManager.default.fileExists(atPath: paths.screenCapture.path) {
					try FileManager.default.removeItem(at: paths.screenCapture)
				}
			} catch {
				self.reset()
				completion(.failure(error))
				return
			}

			self.isStarting = true
			self.recorder.isMicrophoneEnabled = true
			self.recorder.startRecording { error in
				DispatchQueue.main.async {
					self.isStarting = false

					if let error {
						self.reset()
						completion(.failure(error))
						self.finishPendingStop(with: .failure(error))
						return
					}

					completion(.success(()))
					if self.stopAfterStarting {
						self.stopAfterStarting = false
						let stopCompletion = self.pendingStopCompletion
						self.pendingStopCompletion = nil
						self.stopNow(completion: stopCompletion ?? { _ in })
					}
				}
			}
		}
	}

	func stop(completion: @escaping (Result<URL, Error>) -> Void) {
		DispatchQueue.main.async {
			if self.isStarting {
				self.stopAfterStarting = true
				self.pendingStopCompletion = completion
				return
			}

			self.stopNow(completion: completion)
		}
	}

	private func stopNow(completion: @escaping (Result<URL, Error>) -> Void) {
		guard recorder.isRecording else {
			reset()
			completion(.failure(RecorderError.notRecording))
			return
		}

		guard let outputURL, let screenCaptureURL else {
			reset()
			completion(.failure(RecorderError.missingOutputURL))
			return
		}

		recorder.stopRecording(withOutput: screenCaptureURL) { error in
			DispatchQueue.main.async {
				if let error {
					self.reset()
					completion(.failure(error))
					return
				}

				guard let audioFallbackURL = self.audioFallbackURL,
				      FileManager.default.fileExists(atPath: audioFallbackURL.path) else {
					self.moveScreenCaptureToFinalOutput(
						from: screenCaptureURL,
						to: outputURL,
						completion: completion
					)
					return
				}

				self.mergeScreenVideo(
					screenCaptureURL: screenCaptureURL,
					audioURL: audioFallbackURL,
					outputURL: outputURL
				) { result in
					DispatchQueue.main.async {
						switch result {
						case .success:
							try? FileManager.default.removeItem(at: screenCaptureURL)
							try? FileManager.default.removeItem(at: audioFallbackURL)
							self.reset()
							completion(.success(outputURL))
						case .failure(let error):
							// Preserve both source files if muxing fails: a silent MP4 and
							// a separate WAV are better than losing either recording.
							try? FileManager.default.removeItem(at: outputURL)
							try? FileManager.default.moveItem(at: screenCaptureURL, to: outputURL)
							self.reset()
							completion(.failure(error))
						}
					}
				}
			}
		}
	}

	private func makeOutputURLs(audioRecordingPath: String?) throws -> (
		video: URL,
		screenCapture: URL,
		audioFallback: URL?
	) {
		let recordingsDirectory = FileUtil.sharedContainerUrl()
			.appendingPathComponent("Library/Recordings", isDirectory: true)
		try FileManager.default.createDirectory(
			at: recordingsDirectory,
			withIntermediateDirectories: true
		)

		if let audioRecordingPath, !audioRecordingPath.isEmpty {
			let audioURL = URL(fileURLWithPath: audioRecordingPath)
			let videoURL = audioURL.deletingPathExtension().appendingPathExtension("mp4")
			return (
				videoURL,
				FileManager.default.temporaryDirectory
					.appendingPathComponent(UUID().uuidString)
					.appendingPathExtension("mp4"),
				audioURL
			)
		}

		let timestamp = Int(Date().timeIntervalSince1970)
		let fileName = LinphoneUtils.RECORDING_FILE_NAME_HEADER
			+ "unknown"
			+ LinphoneUtils.RECORDING_FILE_NAME_URI_TIMESTAMP_SEPARATOR
			+ "\(timestamp).mp4"
		return (
			recordingsDirectory.appendingPathComponent(fileName),
			FileManager.default.temporaryDirectory
				.appendingPathComponent(UUID().uuidString)
				.appendingPathExtension("mp4"),
			nil
		)
	}

	private func mergeScreenVideo(
		screenCaptureURL: URL,
		audioURL: URL,
		outputURL: URL,
		completion: @escaping (Result<Void, Error>) -> Void
	) {
		DispatchQueue.global(qos: .userInitiated).async {
			let normalizedAudioURL: URL
			do {
				normalizedAudioURL = try self.makeNormalizedAudioFile(from: audioURL)
			} catch {
				// Mux the original WAV if normalization is unavailable. The call
				// recording is still more useful than ReplayKit's silent audio.
				Log.error("[CallScreenRecorder] Audio normalization failed, using original level: \(error)")
				normalizedAudioURL = audioURL
			}

			let cleanupNormalizedAudio = {
				if normalizedAudioURL != audioURL {
					try? FileManager.default.removeItem(at: normalizedAudioURL)
				}
			}

			let videoAsset = AVURLAsset(url: screenCaptureURL)
			let audioAsset = AVURLAsset(url: normalizedAudioURL)
			let composition = AVMutableComposition()

			guard let sourceVideoTrack = videoAsset.tracks(withMediaType: .video).first,
			      let compositionVideoTrack = composition.addMutableTrack(
					withMediaType: .video,
					preferredTrackID: kCMPersistentTrackID_Invalid
			      ) else {
				cleanupNormalizedAudio()
				completion(.failure(RecorderError.missingVideoTrack))
				return
			}

			guard let sourceAudioTrack = audioAsset.tracks(withMediaType: .audio).first,
			      let compositionAudioTrack = composition.addMutableTrack(
					withMediaType: .audio,
					preferredTrackID: kCMPersistentTrackID_Invalid
			      ) else {
				cleanupNormalizedAudio()
				completion(.failure(RecorderError.missingAudioTrack))
				return
			}

			do {
				let videoDuration = videoAsset.duration
				let audioDuration = audioAsset.duration
				let audioInsertDuration = CMTimeMinimum(videoDuration, audioDuration)

				try compositionVideoTrack.insertTimeRange(
					CMTimeRange(start: .zero, duration: videoDuration),
					of: sourceVideoTrack,
					at: .zero
				)
				compositionVideoTrack.preferredTransform = sourceVideoTrack.preferredTransform

				try compositionAudioTrack.insertTimeRange(
					CMTimeRange(start: .zero, duration: audioInsertDuration),
					of: sourceAudioTrack,
					at: .zero
				)
			} catch {
				cleanupNormalizedAudio()
				completion(.failure(error))
				return
			}

			guard let exporter = AVAssetExportSession(
				asset: composition,
				presetName: AVAssetExportPresetHighestQuality
			) else {
				cleanupNormalizedAudio()
				completion(.failure(RecorderError.exportUnavailable))
				return
			}

			exporter.outputURL = outputURL
			exporter.outputFileType = .mp4
			exporter.shouldOptimizeForNetworkUse = true
			exporter.exportAsynchronously {
				cleanupNormalizedAudio()
				if exporter.status == .completed {
					completion(.success(()))
				} else {
					completion(.failure(exporter.error ?? RecorderError.exportUnavailable))
				}
			}
		}
	}

	/// Applies speech-level RMS normalization with soft limiting. A transient
	/// spike cannot prevent the much quieter conversation from being amplified.
	private func makeNormalizedAudioFile(from sourceURL: URL) throws -> URL {
		let inputFile = try AVAudioFile(forReading: sourceURL)
		let format = inputFile.processingFormat
		guard format.commonFormat == .pcmFormatFloat32 else {
			throw RecorderError.unsupportedAudioFormat
		}

		let frameCapacity: AVAudioFrameCount = 4096
		guard let scanBuffer = AVAudioPCMBuffer(
			pcmFormat: format,
			frameCapacity: frameCapacity
		) else {
			throw RecorderError.unsupportedAudioFormat
		}

		var peak: Float = 0
		var sumOfSquares: Double = 0
		var sampleCount = 0

		while inputFile.framePosition < inputFile.length {
			let framesRemaining = inputFile.length - inputFile.framePosition
			let framesToRead = AVAudioFrameCount(min(Int64(frameCapacity), framesRemaining))
			try inputFile.read(into: scanBuffer, frameCount: framesToRead)

			try forEachFloatSample(in: scanBuffer, format: format) { sample in
				let magnitude = abs(sample)
				peak = max(peak, magnitude)
				// Exclude digital silence from the speech loudness estimate.
				if magnitude > 0.000_1 {
					sumOfSquares += Double(sample * sample)
					sampleCount += 1
				}
			}
		}

		guard sampleCount > 0, peak > 0.000_01 else {
			return sourceURL
		}

		let rms = Float(sqrt(sumOfSquares / Double(sampleCount)))
		let targetRMS: Float = 0.20
		let maximumGain: Float = 20.0
		let rmsGain = targetRMS / max(rms, 0.000_01)
		let gain = min(max(rmsGain, 1.0), maximumGain)

		guard gain > 1.05 else {
			return sourceURL
		}

		Log.info(
			"[CallScreenRecorder] Normalizing call audio by \(String(format: "%.2f", gain))x "
			+ "(RMS \(String(format: "%.4f", rms)), peak \(String(format: "%.4f", peak)))"
		)

		inputFile.framePosition = 0
		let normalizedURL = FileManager.default.temporaryDirectory
			.appendingPathComponent(UUID().uuidString)
			.appendingPathExtension("wav")
		let outputFile = try AVAudioFile(
			forWriting: normalizedURL,
			settings: inputFile.fileFormat.settings,
			commonFormat: format.commonFormat,
			interleaved: format.isInterleaved
		)

		guard let writeBuffer = AVAudioPCMBuffer(
			pcmFormat: format,
			frameCapacity: frameCapacity
		) else {
			throw RecorderError.unsupportedAudioFormat
		}

		do {
			while inputFile.framePosition < inputFile.length {
				let framesRemaining = inputFile.length - inputFile.framePosition
				let framesToRead = AVAudioFrameCount(min(Int64(frameCapacity), framesRemaining))
				try inputFile.read(into: writeBuffer, frameCount: framesToRead)
				try mutateFloatSamples(in: writeBuffer, format: format) { sample in
					self.softLimited(sample * gain)
				}
				try outputFile.write(from: writeBuffer)
			}
		} catch {
			try? FileManager.default.removeItem(at: normalizedURL)
			throw error
		}

		return normalizedURL
	}

	private func softLimited(_ sample: Float) -> Float {
		let threshold: Float = 0.72
		let magnitude = abs(sample)
		guard magnitude > threshold else { return sample }

		let headroom = 1.0 - threshold
		let compressed = threshold + headroom * (1.0 - exp(-(magnitude - threshold) / headroom))
		return copysign(min(compressed, 0.98), sample)
	}

	private func forEachFloatSample(
		in buffer: AVAudioPCMBuffer,
		format: AVAudioFormat,
		body: (Float) -> Void
	) throws {
		guard let channelData = buffer.floatChannelData else {
			throw RecorderError.unsupportedAudioFormat
		}

		let channelCount = Int(format.channelCount)
		let frameCount = Int(buffer.frameLength)
		if format.isInterleaved {
			for index in 0..<(frameCount * channelCount) {
				body(channelData[0][index])
			}
		} else {
			for channel in 0..<channelCount {
				for frame in 0..<frameCount {
					body(channelData[channel][frame])
				}
			}
		}
	}

	private func mutateFloatSamples(
		in buffer: AVAudioPCMBuffer,
		format: AVAudioFormat,
		body: (Float) -> Float
	) throws {
		guard let channelData = buffer.floatChannelData else {
			throw RecorderError.unsupportedAudioFormat
		}

		let channelCount = Int(format.channelCount)
		let frameCount = Int(buffer.frameLength)
		if format.isInterleaved {
			for index in 0..<(frameCount * channelCount) {
				channelData[0][index] = body(channelData[0][index])
			}
		} else {
			for channel in 0..<channelCount {
				for frame in 0..<frameCount {
					channelData[channel][frame] = body(channelData[channel][frame])
				}
			}
		}
	}

	private func moveScreenCaptureToFinalOutput(
		from screenCaptureURL: URL,
		to outputURL: URL,
		completion: @escaping (Result<URL, Error>) -> Void
	) {
		do {
			try FileManager.default.moveItem(at: screenCaptureURL, to: outputURL)
			reset()
			completion(.success(outputURL))
		} catch {
			reset()
			completion(.failure(error))
		}
	}

	private func finishPendingStop(with result: Result<URL, Error>) {
		stopAfterStarting = false
		let completion = pendingStopCompletion
		pendingStopCompletion = nil
		completion?(result)
	}

	private func reset() {
		outputURL = nil
		screenCaptureURL = nil
		audioFallbackURL = nil
		isStarting = false
	}
}
