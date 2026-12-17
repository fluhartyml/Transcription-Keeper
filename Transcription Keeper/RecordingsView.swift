//
//  RecordingsView.swift
//  Transcription Keeper
//
//  One list for everything kept on this iPhone: every take, and every text shared into the app.
//
// REM  TK.003, locked 2026 DEC 17 — his words: "The saved and earlier transcripts aren't intuitive. I only made one
// REM  recording." Build 62 showed "Saved 1" and "Earlier 1" for that one take: Saved counted documents, Earlier counted
// REM  audio files, and the same take was in both. Locked: "Merge the separate 'Saved' and 'Earlier' pills into one
// REM  standard navigation-bar Recordings button that opens a single list showing each take's status (Transcribed vs.
// REM  Audio Only)."
// REM  TK.009 (1), locked 2026 DEC 17: each row shows local start–end time, duration, document name, a transcript
// REM  preview, a Transcribed / Audio Only badge, and a Play button. Earlier Recordings showed only the minute the file
// REM  was finished and its length, so 1 of 2 and 2 of 2 could not be told apart.
// REM  Replaces EarlierRecordingsView (2026-10-27) and SavedDocumentsView (2026-10-27); their rules carry over: a take
// REM  is deleted only after a confirm (it may be the only copy of something never transcribed), and documents expire
// REM  on the clock picked here.

import SwiftUI
import AVFoundation

/// Plays one take at a time, inline in the list.
@Observable
final class TakePlayer: NSObject, AVAudioPlayerDelegate {
    private(set) var playing: URL?
    private var player: AVAudioPlayer?

    func toggle(_ url: URL) {
        if playing == url { stop(); return }
        stop()
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        try? session.setActive(true)
        guard let player = try? AVAudioPlayer(contentsOf: url) else { return }
        player.delegate = self
        player.play()
        self.player = player
        playing = url
    }

    func stop() {
        player?.stop()
        player = nil
        playing = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.stop() }
    }
}

struct RecordingsView: View {
    /// Transcribes the chosen take on the main screen. A take already in a document is transcribed again in place.
    let transcribe: (URL) -> Void
    /// Opens a saved document as the current one, to read, share or add paragraphs to.
    let open: (SavedDocument) -> Void

    @AppStorage(TranscriptStore.lifetimeKey) private var days = 7
    @State private var takes: [Take] = []
    @State private var texts: [SavedDocument] = []
    @State private var lengths: [URL: TimeInterval] = [:]
    @State private var player = TakePlayer()
    @State private var sharing: Take?
    @State private var confirmDelete: Take?
    @State private var confirmDeleteText: SavedDocument?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Delete after", selection: $days) {
                        ForEach(TranscriptStore.lifetimes, id: \.days) { Text($0.label).tag($0.days) }
                    }
                } footer: {
                    Text("A document and its recordings are deleted this long after its last change.")
                }

                Section(takes.count == 1 ? "1 Recording" : "\(takes.count) Recordings") {
                    if takes.isEmpty {
                        Text("No recordings are on this iPhone.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(takes) { take in
                        row(take)
                    }
                }

                if !texts.isEmpty {
                    Section("Shared Text") {
                        ForEach(texts) { document in
                            textRow(document)
                        }
                    }
                }
            }
            .navigationTitle("Recordings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onAppear(perform: reload)
            .onDisappear { player.stop() }
            .onChange(of: days) { reload() }
            .sheet(item: $sharing) { take in ShareSheet(items: [take.url]) }
            .alert("Delete this recording?", isPresented: Binding(get: { confirmDelete != nil },
                                                               set: { if !$0 { confirmDelete = nil } })) {
                Button("Delete", role: .destructive) {
                    if let take = confirmDelete {
                        if player.playing == take.url { player.stop() }
                        Take.delete(take)
                        reload()
                    }
                    confirmDelete = nil
                }
                Button("Cancel", role: .cancel) { confirmDelete = nil }
            } message: {
                Text("The audio is removed from this iPhone and can't be brought back. Its transcript stays in its document.")
            }
            .alert("Delete this document?", isPresented: Binding(get: { confirmDeleteText != nil },
                                                              set: { if !$0 { confirmDeleteText = nil } })) {
                Button("Delete", role: .destructive) {
                    if let document = confirmDeleteText { TranscriptStore.delete(document) }
                    confirmDeleteText = nil
                    reload()
                }
                Button("Cancel", role: .cancel) { confirmDeleteText = nil }
            }
        }
    }

    private func reload() {
        TranscriptStore.receiveShared()
        TranscriptStore.purgeExpired()
        takes = Take.all()
        texts = TranscriptStore.all().filter { $0.audio.isEmpty }
    }

    // MARK: - A take

    private func row(_ take: Take) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Button {
                player.toggle(take.url)
            } label: {
                Image(systemName: player.playing == take.url ? "stop.circle.fill" : "play.circle.fill")
                    .font(.system(size: 36))
                    .symbolRenderingMode(.hierarchical)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(player.playing == take.url ? "Stop" : "Play")

            VStack(alignment: .leading, spacing: 6) {
                Text(timeSpan(take))
                    .font(.headline)
                Text(details(take))
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                if let name = take.documentName {
                    Label(name, systemImage: "doc.text")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                statusBadge(take)
                if let transcript = take.transcript {
                    Text(transcript)
                        .font(.subheadline)
                        .lineLimit(2)
                }
                HStack(spacing: 12) {
                    if take.isTranscribed {
                        Button("Transcribe Again", systemImage: "arrow.clockwise") { transcribeTake(take) }
                            .buttonStyle(.bordered)
                    } else {
                        Button("Transcribe", systemImage: "text.bubble") { transcribeTake(take) }
                            .buttonStyle(.borderedProminent)
                    }
                    Menu {
                        if let name = take.documentName, let document = TranscriptStore.all().first(where: { $0.name == name }) {
                            Button("Open Document", systemImage: "doc.text") { player.stop(); dismiss(); open(document) }
                        }
                        Button("Share Audio", systemImage: "square.and.arrow.up") { sharing = take }
                        Button("Delete Recording", systemImage: "trash", role: .destructive) { confirmDelete = take }
                    } label: {
                        Label("More", systemImage: "ellipsis.circle")
                            .labelStyle(.iconOnly)
                            .font(.title2)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .buttonStyle(.borderless)
                }
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
            }
        }
        .padding(.vertical, 4)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { confirmDelete = take } label: { Label("Delete", systemImage: "trash") }
        }
        .task {
            if lengths[take.url] == nil,
               let length = try? await AVURLAsset(url: take.url).load(.duration).seconds, length.isFinite {
                lengths[take.url] = length
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func transcribeTake(_ take: Take) {
        player.stop()
        dismiss()
        transcribe(take.url)
    }

    @ViewBuilder
    private func statusBadge(_ take: Take) -> some View {
        if take.isTranscribed {
            Label("Transcribed", systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.green)
        } else {
            Label("Audio Only", systemImage: "waveform")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
        }
    }

    /// "11:39 AM – 12:00 PM", local time.
    private func timeSpan(_ take: Take) -> String {
        let length = lengths[take.url]
        let start = take.started ?? length.flatMap { l in take.finished.map { $0.addingTimeInterval(-l) } }
        let end = take.started.flatMap { s in length.map { s.addingTimeInterval($0) } } ?? take.finished
        switch (start, end) {
        case let (s?, e?): return s.formatted(date: .omitted, time: .shortened) + " – " + e.formatted(date: .omitted, time: .shortened)
        case let (s?, nil): return s.formatted(date: .omitted, time: .shortened)
        case let (nil, e?): return e.formatted(date: .omitted, time: .shortened)
        default: return "Recording"
        }
    }

    /// "Dec 16, 2026 · 21:10".
    private func details(_ take: Take) -> String {
        let day = (take.started ?? take.finished)?.formatted(date: .abbreviated, time: .omitted) ?? ""
        guard let length = lengths[take.url] else { return day }
        let duration = Duration.seconds(length).formatted(.time(pattern: length >= 3600 ? .hourMinuteSecond : .minuteSecond))
        return day.isEmpty ? duration : day + " · " + duration
    }

    // MARK: - A shared text

    private func textRow(_ document: SavedDocument) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(document.name).font(.headline)
            Text(document.paragraphs.first ?? "")
                .font(.subheadline)
                .lineLimit(2)
                .foregroundStyle(.secondary)
            Text("Deleted \(TranscriptStore.expires(document, days: days).formatted(date: .abbreviated, time: .shortened))")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Open", systemImage: "doc.text") { player.stop(); dismiss(); open(document) }
                .buttonStyle(.bordered)
        }
        .padding(.vertical, 4)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { confirmDeleteText = document } label: { Label("Delete", systemImage: "trash") }
        }
    }
}
