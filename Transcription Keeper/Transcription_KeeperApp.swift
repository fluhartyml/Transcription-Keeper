//
//  Transcription_KeeperApp.swift
//  Transcription Keeper
//
//  Created by Michael Fluharty on 11/27/25.
//

import AVFoundation
import SwiftUI

@main
struct Transcription_KeeperApp: App {
    init() {
        if ProcessInfo.processInfo.arguments.contains("-UITestSeedRecording") {
            Self.seedUITestRecordings()
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }

    /// Test-only fixture triggered exclusively by the -UITestSeedRecording launch argument.
    /// Seeds one transcribed take + document and one audio-only take deterministically so
    /// XCUITest shakedowns can verify populated Recordings rows, swipe actions, and the Transcript view.
    private static func seedUITestRecordings() {
        let fm = FileManager.default
        let transcribedFile = "TranscriptionKeeper-2026-12-17T19:46:00Z.m4a"
        let audioOnlyFile = "TranscriptionKeeper-2026-12-17T19:48:00Z.m4a"
        let docName = "Transcript 2026-12-17 1:46 PM"
        let sampleText = "Speaker 1: Hello. Hey what's up? Testing the new Recordings screen."

        let transcribedURL = TranscriptStore.recordings.appendingPathComponent(transcribedFile)
        let audioOnlyURL = TranscriptStore.recordings.appendingPathComponent(audioOnlyFile)

        // Clean prior fixture copies so repeat runs are idempotent.
        for name in [transcribedFile, audioOnlyFile] {
            try? fm.removeItem(at: TranscriptStore.recordings.appendingPathComponent(name))
            try? fm.removeItem(at: fm.temporaryDirectory.appendingPathComponent(name))
        }

        writeSilentM4A(to: transcribedURL)
        writeSilentM4A(to: audioOnlyURL)

        let timestamp = ISO8601DateFormatter().date(from: "2026-12-17T19:46:00Z") ?? .now
        let doc = SavedDocument(
            name: docName,
            created: timestamp,
            changed: timestamp,
            paragraphs: [sampleText],
            audio: [transcribedFile],
            takeText: [transcribedFile: sampleText]
        )
        TranscriptStore.save(doc)
    }

    private static func writeSilentM4A(to url: URL) {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44100.0,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64000
        ]
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 44100.0, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100),
              let file = try? AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        else { return }
        buffer.frameLength = 44100
        try? file.write(from: buffer)
    }
}
