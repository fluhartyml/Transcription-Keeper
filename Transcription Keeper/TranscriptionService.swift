//
//  TranscriptionService.swift
//  Transcription Keeper
//
//  Created by Michael Fluharty on 11/27/25.
//

import Foundation
import Speech
import AVFoundation
import BackgroundTasks
import CoreMedia
import UIKit

/// Service for transcribing audio files using SFSpeechRecognizer
@MainActor
@Observable
class TranscriptionService {

    // MARK: - Published State

    /// Whether transcription is in progress
    var isTranscribing = false

    /// The transcribed text result
    var transcription: String = ""

    /// Error message if transcription fails
    var errorMessage: String?

    /// A warning that does not throw the transcript away — set when the text came back far shorter than the
    /// recording, so a truncated transcript never sits in a document looking complete.
    // REM  TK.008, locked 2026 DEC 17: build 62 saved 43 characters for a 21:10 recording with sound in every minute,
    // REM  and said nothing. A transcript that short for that long a take now says so on screen.
    var warningMessage: String?

    /// Progress message during transcription
    var statusMessage: String = ""

    /// How far through the recording the transcriber has heard, 0…1, and the recording's length in seconds.
    // REM  HIS REPORT, 2026-10-27: testers on cell at a doctor's office "didnt look obvious it was transcribing after
    // REM  the people pressed stop", and they "had to see the doctor". So progress is shown big (ContentView's
    // REM  transcribingPanel) and the work carries on with the phone locked or another app open (the background task below).
    var progress: Double = 0
    var audioLength: TimeInterval = 0

    /// The system's continued-processing task — keeps transcribing with the app in the background or the phone
    /// locked, and shows its own progress on the Lock Screen. Nil when the system declined it; transcribing still works
    /// in the foreground either way.
    // REM  TK.019, locked 2026 DEC 17: floor is iOS 17.0. BGContinuedProcessingTask is iOS 26, so it is held as AnyObject
    // REM  and only touched inside #available(iOS 26, *); iOS 17–25 use UIApplication's ordinary background time instead.
    private var backgroundTask: AnyObject?
    private var legacyBackgroundTask: UIBackgroundTaskIdentifier = .invalid

    /// The recognised words WITH their timings, kept so speaker separation has
    /// something to attach names to. `formattedString` throws the timings away, and
    /// the diarizer answers "who spoke between 4.1s and 7.8s" — without these the two
    /// halves cannot be joined at all.
    var tokens: [Token] = []

    // MARK: - Private Properties

    private let speechRecognizer = SFSpeechRecognizer(locale: Locale.current)

    // MARK: - Public Methods

    /// Request speech recognition permission
    func requestPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    /// Transcribe audio file at URL
    // REM  TK.008, locked 2026 DEC 17: "Move to on-device iOS 26 SpeechAnalyzer (gated with #available(iOS 26, *) per
    // REM  the standing OS-floor rule, with a chunked fallback on older OS versions) and show a clear warning whenever a
    // REM  transcript comes back suspiciously short for the recording length."
    // REM  Order: SpeechAnalyzer + SpeechTranscriber on the phone (no length cap). If that cannot run — an older OS, a
    // REM  language it does not offer, or its model could not be downloaded — the old recognizer runs: on the phone in
    // REM  one pass when the phone supports it, otherwise in ~50-second slices so Apple's ~1-minute server cap can
    // REM  never again cut a 21-minute take down to its first sentence.
    func transcribe(audioURL: URL) async {
        isTranscribing = true
        transcription = ""
        tokens = []
        errorMessage = nil
        warningMessage = nil
        statusMessage = "Preparing transcription..."
        progress = 0
        audioLength = (try? await AVURLAsset(url: audioURL).load(.duration).seconds).flatMap { $0.isFinite ? $0 : nil } ?? 0
        beginBackgroundTask()

        var heard: (text: String, tokens: [Token])?
        var lastError: Error?

        if #available(iOS 26, *) {
            do {
                statusMessage = "Transcribing on this iPhone..."
                heard = try await transcribeWithAnalyzer(audioURL)
            } catch {
                lastError = error
            }
        }

        // Privacy (Michael, 2026-12-17): on-device unless "Allow Apple Server Transcription Fallback" is on.
        var onDeviceUnavailable = false
        if heard == nil {
            do {
                heard = try await transcribeWithRecognizer(audioURL)
            } catch is OnDeviceUnavailable {
                onDeviceUnavailable = true
            } catch {
                lastError = error
            }
        }

        guard let heard else {
            if onDeviceUnavailable {
                errorMessage = "On-device transcription isn't available right now. Nothing was sent to Apple's servers. "
                    + "The recording is kept — try Transcribe again later, or turn on “Allow Apple Server Transcription Fallback” in Recordings."
                statusMessage = ""
                endBackgroundTask(success: false)
                isTranscribing = false
                return
            }
            // REM  Say plainly that the recording is safe and where to retry — a bare "0" read as "lost".
            let reason = lastError?.localizedDescription ?? "Speech recognition is not available"
            errorMessage = "Transcription failed: \(reason). The recording is kept — open Recordings and tap Transcribe to try again."
            statusMessage = ""
            endBackgroundTask(success: false)
            isTranscribing = false
            return
        }

        tokens = heard.tokens
        transcription = heard.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if transcription.isEmpty {
            transcription = "(No speech detected)"
        } else if Self.looksTruncated(words: transcription.split(whereSeparator: \.isWhitespace).count, seconds: audioLength) {
            warningMessage = "This transcript looks short for a \(Self.spoken(audioLength)) recording — part of it may be missing. "
                + "The recording is kept: open Recordings and tap Transcribe to try again."
        }
        statusMessage = "Transcription complete"
        setProgress(1)
        endBackgroundTask(success: true)
        isTranscribing = false
    }

    /// True when the words are far too few for the length. Conversation runs 100–160 words a minute; this only
    /// fires under 10 a minute on takes longer than a minute and a half, so a quiet room does not cry wolf.
    nonisolated static func looksTruncated(words: Int, seconds: TimeInterval) -> Bool {
        guard seconds > 90 else { return false }
        return Double(words) < (seconds / 60) * 10
    }

    nonisolated static func spoken(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide, maximumUnitCount: 2))
    }

    // MARK: - iOS 26: SpeechAnalyzer, on the phone, no length cap

    @available(iOS 26, *)
    private func transcribeWithAnalyzer(_ url: URL) async throws -> (text: String, tokens: [Token]) {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) else {
            throw AnalyzerUnavailable()
        }
        let transcriber = SpeechTranscriber(locale: locale,
                                            transcriptionOptions: [],
                                            reportingOptions: [],
                                            attributeOptions: [.audioTimeRange])
        // The language model lives on the phone; the first use downloads it once.
        if let install = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            statusMessage = "Downloading the speech model..."
            try await install.downloadAndInstall()
            statusMessage = "Transcribing on this iPhone..."
        }

        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let file = try AVAudioFile(forReading: url)
        let length = audioLength

        let collector = Task { @MainActor [weak self] () throws -> (String, [Token]) in
            var text = ""
            var words: [Token] = []
            for try await result in transcriber.results {
                let piece = String(result.text.characters)
                text += piece
                for run in result.text.runs {
                    guard let range = run.audioTimeRange else { continue }
                    let word = String(result.text[run.range].characters).trimmingCharacters(in: .whitespaces)
                    guard !word.isEmpty else { continue }
                    words.append(Token(text: word, start: range.start.seconds, end: range.end.seconds))
                }
                if length > 0, let self {
                    let end = result.range.end.seconds
                    if end.isFinite { self.setProgress(min(1, end / length)) }
                }
            }
            return (text, words)
        }

        do {
            if let last = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
        } catch {
            collector.cancel()
            throw error
        }
        let (text, words) = try await collector.value
        return (text, words)
    }

    private struct AnalyzerUnavailable: LocalizedError {
        var errorDescription: String? { "On-device transcription is not available for this language" }
    }

    // MARK: - Fallback: SFSpeechRecognizer — one pass on the phone, or ~50-second slices on Apple's servers

    private func transcribeWithRecognizer(_ url: URL) async throws -> (text: String, tokens: [Token]) {
        guard let recognizer = speechRecognizer, recognizer.isAvailable else {
            throw RecognizerUnavailable()
        }
        statusMessage = "Transcribing..."

        // REM  HIS REPORT, 2026-11-26 (TestFlight): a ~14-minute FaceTime call with Smitty saved as "0" — the
        // REM  audio was fine (transcribed on the Mac afterwards). The request went to Apple's servers, which cap
        // REM  each request at about a minute of audio. On device has no length cap — his word: "on device is
        // REM  unlimited". So stay on the phone whenever the phone can do it.
        if recognizer.supportsOnDeviceRecognition {
            do {
                return try await recognizeOnDevice(url, recognizer)
            } catch {
                // On-device failed (for example its language model isn't downloaded): servers only if opted in.
                guard Self.serverFallbackAllowed else { throw OnDeviceUnavailable() }
            }
        } else if !Self.serverFallbackAllowed {
            throw OnDeviceUnavailable()
        }
        return try await recognizeOnServer(url, recognizer)
    }

    /// Privacy (Michael, 2026-12-17 1:45 PM): 100% on-device by default; Apple's servers only if the user opts in.
    nonisolated static let serverFallbackKey = "allowServerTranscriptionFallback"
    nonisolated static var serverFallbackAllowed: Bool { UserDefaults.standard.bool(forKey: serverFallbackKey) }

    private struct OnDeviceUnavailable: Error {}

    private func recognizeOnDevice(_ url: URL, _ recognizer: SFSpeechRecognizer) async throws -> (text: String, tokens: [Token]) {
        let request = SFSpeechURLRecognitionRequest(url: url)
            request.shouldReportPartialResults = true
            request.requiresOnDeviceRecognition = true
            let result = try await recognizer.recognitionTask(with: request) { [weak self] partial in
                guard let self, self.audioLength > 0, let last = partial.bestTranscription.segments.last else { return }
                self.setProgress(min(1, (last.timestamp + last.duration) / self.audioLength))
            }
        return (result.bestTranscription.formattedString, Self.tokens(of: result, offset: 0))
    }

    private func recognizeOnServer(_ url: URL, _ recognizer: SFSpeechRecognizer) async throws -> (text: String, tokens: [Token]) {
        // REM  His question, 2026-11-26: "send one-minute slices to the server and splice them?" — built now as the
        // REM  fallback (TK.008). Slices are 50 s, safely under the cap; each slice's timings are shifted by its start.
        let sliceLength: TimeInterval = 50
        let total = max(audioLength, 1)
        var texts: [String] = []
        var words: [Token] = []
        var start: TimeInterval = 0
        let asset = AVURLAsset(url: url)
        while start < total {
            let length = min(sliceLength, total - start)
            let slice = try await Self.exportSlice(of: asset, from: start, length: length)
            defer { try? FileManager.default.removeItem(at: slice) }
            let request = SFSpeechURLRecognitionRequest(url: slice)
            request.shouldReportPartialResults = false
            if let result = try? await recognizer.recognitionTask(with: request) {
                let text = result.bestTranscription.formattedString
                if !text.isEmpty { texts.append(text) }
                words += Self.tokens(of: result, offset: start)
            }
            start += length
            setProgress(min(1, start / total))
        }
        return (texts.joined(separator: " "), words)
    }

    private struct RecognizerUnavailable: LocalizedError {
        var errorDescription: String? { "Speech recognition not available" }
    }

    // Keep the timed segments BEFORE flattening to a string. Each SFTranscriptionSegment carries its own
    // timestamp and duration; the formatted string carries neither.
    private static func tokens(of result: SFSpeechRecognitionResult, offset: TimeInterval) -> [Token] {
        result.bestTranscription.segments.map {
            Token(text: $0.substring, start: offset + $0.timestamp, end: offset + $0.timestamp + $0.duration)
        }
    }

    /// Cuts one slice of the take into its own temporary .m4a for a server request.
    private static func exportSlice(of asset: AVURLAsset, from start: TimeInterval, length: TimeInterval) async throws -> URL {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("tk-slice-\(UUID().uuidString).m4a")
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw RecognizerUnavailable()
        }
        export.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                       duration: CMTime(seconds: length, preferredTimescale: 600))
        try await export.export(to: out, as: .m4a)
        return out
    }

    private func setProgress(_ value: Double) {
        progress = value
        if #available(iOS 26, *), let task = backgroundTask as? BGContinuedProcessingTask {
            task.progress.completedUnitCount = Int64(value * 100)
        }
    }

    // MARK: - Keep going in the background (iOS 26 continued processing)

    private static let taskPrefix = "com.NightGard.Transcription-Keeper.transcribe"

    /// Asks the system to let this transcription finish with the app in the background. Registered just before it is
    /// submitted — continued-processing tasks are exempt from register-at-launch (BGTaskScheduler.h).
    private func beginBackgroundTask() {
        if #available(iOS 26, *) {
            beginContinuedProcessingTask()
        } else {
            // iOS 17–25: the ordinary few minutes of background time, ended when the transcript is done.
            legacyBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Transcribing") { [weak self] in
                MainActor.assumeIsolated { self?.endLegacyBackgroundTask() }
            }
        }
    }

    private func endLegacyBackgroundTask() {
        guard legacyBackgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(legacyBackgroundTask)
        legacyBackgroundTask = .invalid
    }

    @available(iOS 26, *)
    private func beginContinuedProcessingTask() {
        let identifier = "\(Self.taskPrefix).\(UUID().uuidString.prefix(8))"
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            guard let task = task as? BGContinuedProcessingTask else { task.setTaskCompleted(success: false); return }
            MainActor.assumeIsolated {
                task.progress.totalUnitCount = 100
                task.progress.completedUnitCount = Int64(self.progress * 100)
                task.expirationHandler = { task.setTaskCompleted(success: false) }
                if self.isTranscribing { self.backgroundTask = task } else { task.setTaskCompleted(success: self.errorMessage == nil) }
            }
        }
        guard registered else { return }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: "Transcribing",
                                                       subtitle: "Your recording is being turned into text.")
        request.strategy = .fail
        try? BGTaskScheduler.shared.submit(request)
    }

    private func endBackgroundTask(success: Bool) {
        if #available(iOS 26, *), let task = backgroundTask as? BGContinuedProcessingTask {
            task.setTaskCompleted(success: success)
        }
        backgroundTask = nil
        endLegacyBackgroundTask()
    }
}

// MARK: - SFSpeechRecognizer Extension

extension SFSpeechRecognizer {
    /// Async wrapper for recognition task
    func recognitionTask(with request: SFSpeechRecognitionRequest,
                         partial: @escaping @MainActor (SFSpeechRecognitionResult) -> Void = { _ in }) async throws -> SFSpeechRecognitionResult {
        try await withCheckedThrowingContinuation { continuation in
            var finished = false
            recognitionTask(with: request) { result, error in
                guard !finished else { return }
                if let error = error {
                    finished = true
                    continuation.resume(throwing: error)
                } else if let result = result, result.isFinal {
                    finished = true
                    continuation.resume(returning: result)
                } else if let result {
                    Task { @MainActor in partial(result) }
                }
            }
        }
    }
}
