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
    @AppStorage(TranscriptStore.syncToICloudKey) private var syncToICloud = false
    @AppStorage(TranscriptionService.serverFallbackKey) private var allowServerFallback = false
    @State private var takes: [Take] = []
    @State private var texts: [SavedDocument] = []
    @State private var lengths: [URL: TimeInterval] = [:]
    @State private var player = TakePlayer()
    @State private var confirmDelete: Take?
    @State private var confirmDeleteText: SavedDocument?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Delete after", selection: $days) {
                        ForEach(TranscriptStore.lifetimes, id: \.days) { Text($0.label).tag($0.days) }
                    }
                } footer: {
                    Text("A document and its recordings are deleted this long after its last change.")
                        .foregroundStyle(AppColors.secondaryInk)
                }

                // Privacy (Michael, 2026-12-17 1:45 PM): both off by default, so the app keeps everything on this iPhone
                // and transcribes on it unless he turns one on.
                Section("Privacy & Storage") {
                    Toggle(isOn: $syncToICloud) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Sync to iCloud Drive")
                            Text(syncToICloud
                                 ? "Copies of your documents and recordings are kept in iCloud Drive › Transcription Keeper."
                                 : "Off: documents and recordings are stored only on this iPhone.")
                                .font(.footnote)
                                .foregroundStyle(AppColors.secondaryInk)
                        }
                    }
                    Toggle(isOn: $allowServerFallback) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Allow Apple Server Transcription Fallback")
                            Text(allowServerFallback
                                 ? "If on-device transcription isn't available, audio may be sent to Apple's servers."
                                 : "Off: transcription happens only on this iPhone; nothing is sent to Apple's servers.")
                                .font(.footnote)
                                .foregroundStyle(AppColors.secondaryInk)
                        }
                    }
                }

                Section(takes.count == 1 ? "1 Recording" : "\(takes.count) Recordings") {
                    if takes.isEmpty {
                        Text("No recordings are on this iPhone.")
                            .foregroundStyle(AppColors.secondaryInk)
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
            // Turned on: copy what is already saved into the iCloud Drive folder now, not only the next document.
            .onChange(of: syncToICloud) { if syncToICloud { TranscriptStore.mirrorAllToICloud() } }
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
            .tint(AppColors.accessibleBlue)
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

    // REM  TK.010 + TK.011, locked 2026 DEC 17 — his words: "i dont like them can you find a way not to have them while
    // REM  complying with HIG?" (the ⋯ menu). No ⋯ anywhere in this list. A transcribed row is one tap target with the
    // REM  standard disclosure chevron and opens its transcript, where Share, Copy, Re-transcribe and Delete are labeled
    // REM  buttons. An audio-only row has one Transcribe button that never truncates. Play stays on the left. Share Audio
    // REM  and Delete are the standard left-swipe actions (VoiceOver offers them as actions on the row).
    // REM  TK.026, locked 2026 DEC 17: fix Accessibility Dynamic Type squeezing on RecordingsView.
    // REM  (1) Never use a greedy Color.clear inside the Play button (it expanded to ~45% of the row width).
    // REM  (2) At Accessibility Dynamic Type sizes, stack the row vertically so every text line gets 100% of
    // REM      the card width with zero mid-word wrapping.
    private func row(_ take: Take) -> some View {
        let document = take.isTranscribed ? TranscriptStore.document(containing: take.url.lastPathComponent) : nil
        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                accessibilityRow(take, document: document)
            } else {
                standardRow(take, document: document)
            }
        }
        .padding(.vertical, 4)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { confirmDelete = take } label: { Label("Delete", systemImage: "trash") }
            ShareLink(item: take.url) { Label("Share Audio", systemImage: "square.and.arrow.up") }
                .tint(.blue)
        }
        .task {
            if lengths[take.url] == nil,
               let length = try? await AVURLAsset(url: take.url).load(.duration).seconds, length.isFinite {
                lengths[take.url] = length
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func standardRow(_ take: Take, document: SavedDocument?) -> some View {
        HStack(alignment: .top, spacing: 12) {
            playButton(for: take, labeled: false)

            if let document {
                Button { openDocument(document) } label: {
                    HStack(alignment: .center, spacing: 8) {
                        takeDetails(take)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(AppColors.secondaryInk)
                            .accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the transcript.")
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    takeDetails(take)
                    transcribeButton(for: take)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func accessibilityRow(_ take: Take, document: SavedDocument?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let document {
                Button { openDocument(document) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(timeSpan(take))
                                .font(.headline)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(AppColors.secondaryInk)
                                .accessibilityHidden(true)
                        }
                        takeSecondaryDetails(take)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the transcript.")

                playButton(for: take, labeled: true)
            } else {
                takeDetails(take)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        playButton(for: take, labeled: true)
                        transcribeButton(for: take)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        playButton(for: take, labeled: true)
                        transcribeButton(for: take)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func playButton(for take: Take, labeled: Bool) -> some View {
        let isPlaying = player.playing == take.url
        if labeled {
            Button {
                player.toggle(take.url)
            } label: {
                Label(isPlaying ? "Stop" : "Play", systemImage: isPlaying ? "stop.circle.fill" : "play.circle.fill")
                    .font(.body.weight(.semibold))
                    .frame(minHeight: 44)
            }
            .buttonStyle(.bordered)
            .tint(AppColors.accessibleBlue)
            .accessibilityLabel(isPlaying ? "Stop" : "Play")
        } else {
            Button {
                player.toggle(take.url)
            } label: {
                Image(systemName: isPlaying ? "stop.circle.fill" : "play.circle.fill")
                    .font(.largeTitle)
                    .symbolRenderingMode(.hierarchical)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .fixedSize()
            .accessibilityLabel(isPlaying ? "Stop" : "Play")
        }
    }

    private func transcribeButton(for take: Take) -> some View {
        // REM  TK.025, locked 2026 DEC 17: .controlSize(.large) guarantees >= 44 pt hit target on the button itself.
        ViewThatFits(in: .horizontal) {
            Button { transcribeTake(take) } label: {
                Label("Transcribe", systemImage: "text.bubble")
                    .labelStyle(.titleAndIcon)
            }
            Button { transcribeTake(take) } label: {
                Text("Transcribe")
            }
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .tint(AppColors.accessibleBlue)
    }

    /// Time, date and length, document, status and transcript preview — the same on every row.
    private func takeDetails(_ take: Take) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(timeSpan(take))
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            takeSecondaryDetails(take)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func takeSecondaryDetails(_ take: Take) -> some View {
        Text(details(take))
            .font(.subheadline)
            .monospacedDigit()
            .foregroundStyle(AppColors.secondaryInk)
            .fixedSize(horizontal: false, vertical: true)
        // REM  TK.012, locked 2026 DEC 17: every name starts "Transcript 2026-", so one clipped line hid the part
        // REM  that tells takes apart. Full-width wrapping shows the whole date and time at every text size.
        if let name = take.documentName {
            Label(name, systemImage: "doc.text")
                .font(.subheadline)
                .foregroundStyle(AppColors.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        statusBadge(take)
        if let transcript = take.transcript {
            Text(transcript)
                .font(.subheadline)
                .lineLimit(2)
        }
    }

    private func openDocument(_ document: SavedDocument) {
        player.stop()
        dismiss()
        open(document)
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
                .foregroundStyle(AppColors.transcribedGreen)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Label("Audio Only", systemImage: "waveform")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppColors.audioOnlyOrange)
                .fixedSize(horizontal: false, vertical: true)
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
                .foregroundStyle(AppColors.secondaryInk)
            Text("Deleted \(TranscriptStore.expires(document, days: days).formatted(date: .abbreviated, time: .shortened))")
                .font(.caption)
                .foregroundStyle(AppColors.secondaryInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .trailing) {
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .onTapGesture { openDocument(document) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens the document.")
        .padding(.vertical, 4)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { confirmDeleteText = document } label: { Label("Delete", systemImage: "trash") }
        }
    }
}
