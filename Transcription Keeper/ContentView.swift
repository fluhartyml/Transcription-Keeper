//
//  ContentView.swift
//  Transcription Keeper
//
//  Created by Michael Fluharty on 11/27/25.
//

import SwiftUI

struct ContentView: View {
    @State private var recorder = SmartAudioRecorder()
    @State private var transcriptionService = TranscriptionService()
    @State private var hasPermission = false
    @State private var showingPermissionAlert = false
    @State private var showingAbout = false
    /// The document being built, one paragraph per take, and the takes still waiting to be transcribed.
    @State private var documentParagraphs: [String] = []
    @State private var documentAudio: [URL] = []
    @State private var takeQueue: [URL] = []
    @State private var queueRunning = false
    /// The saved copy of the document being built — nil until its first take (SavedDocuments.swift).
    @State private var currentDocument: SavedDocument?
    /// TK.003: one Recordings list replaces Saved Documents and Earlier Recordings.
    @State private var showingRecordings = false
    /// The document text as edited on the document screen.
    @State private var editText = ""
    /// Every take on this phone, counted once each (RecordingsView).
    @State private var recordingsCount = 0
    /// What the share sheet will send — captured when it opens, so it can never show another document's files.
    @State private var sharePayload: SharePayload?
    /// Share Audio with more than one take: pick one take or all of them (TK.009 (2)).
    @State private var choosingAudio = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    // Results state
    @State private var lastRecordingURL: URL?

    // MARK: - Push to talk
    //
    // Michael, 2026-09-08: "i would imagine it replaces the gain slider and the record
    // shutter." It does, and the slider went with it on purpose — a threshold is the app
    // GUESSING when you meant to speak. Push to talk is you saying so. Once the finger is
    // the switch there is nothing left for a sensitivity control to decide.
    /// Which instrument is on screen. Remembered between launches — a mode you have to
    /// re-pick every time is a mode you stop using.
    @AppStorage("usePushToTalk") private var usePushToTalk = true

    @State private var isTalking = false

    // REM  TK.014 + TK.015, locked 2026 DEC 17: the counter is a Dynamic Type size now (48 pt at the default text size,
    // REM  capped so it never pushes the record button off the 16e), and the rows around it use minHeight, not height.
    @ScaledMetric(relativeTo: .largeTitle) private var scaledCounterSize: CGFloat = 48
    private var counterSize: CGFloat { min(scaledCounterSize, 64) }
    private var counterHeight: CGFloat { counterSize * 58 / 48 }

    // TK.011: the opened transcript's own Copy / Re-transcribe / Delete.
    @State private var copied = false
    @State private var choosingRetranscribe = false
    @State private var confirmingDeleteDocument = false
    // TK.027: inline audio playback on the Transcript screen.
    @State private var transcriptPlayer = TakePlayer()
    @State private var selectedTakeIndex = 0
    // TK.028: inline transcript editing toggle and document renaming.
    @State private var isEditingTranscript = false
    @FocusState private var isTranscriptEditorFocused: Bool
    @State private var showingRenameAlert = false
    @State private var renameDraft = ""

    /// Squelch's setting, held while push to talk borrows the gate. Zeroing the threshold
    /// and not putting it back would hand the slider back to him sitting at 0.
    @State private var savedThreshold: Float?
    @State private var dragOffset: CGFloat = 0

    /// How far down the finger travels before letting go throws the take away.
    private let cancelDistance: CGFloat = 90

    /// ⚠️ THE ABORT IS NOT A NICETY. His rule, 2026-09-07: "if I say never mind it should
    /// cancel" / "can the PTT have a pull mouse away cancel action equivilant?"
    /// A push to talk with no cancel sends every misfire.
    private var willCancel: Bool { isTalking && dragOffset > cancelDistance }

    /// At rest these are drawn in clear — present, sized, invisible. His fix.
    private var statusDotColor: Color {
        guard recorder.isSessionActive else { return .clear }
        return recorder.isCapturing ? .red : .orange
    }

    private var statusTextColor: Color {
        guard recorder.isSessionActive else { return .clear }
        return recorder.isCapturing ? AppColors.accessibleRed : AppColors.audioOnlyOrange
    }

    /// "Listening..." is the widest of the three, so it is what holds the row open.
    private var statusText: String {
        guard recorder.isSessionActive else { return "Listening..." }
        return recorder.isCapturing ? "Recording" : "Listening..."
    }

    private var pushToTalkLabel: String {
        if !isTalking { return "Hold to Talk" }
        return willCancel ? "Release to cancel" : "Slide down to cancel"
    }
    @State private var showingResults = false

    /// How many voices to expect. **1 by default, and that default is load-bearing:**
    /// asking for two when only one person spoke FORCES a split — Michael proved that
    /// by recording himself alone and coming back as two people. At 1 the diarizer is
    /// skipped entirely, which is both faster and correct for the common case.
    @State private var expectedSpeakers = 1

    /// The generic labels the last transcript actually used ("Speaker 1", "Speaker 2").
    @State private var detectedSpeakers: [String] = []

    private var mainColumn: some View {
        // REM  12, not 24. His report, 2026-10-28, on the 11 Pro: "everything is too spread out."
        // REM  TK.001 + TK.002, locked 2026 DEC 17: on the iPhone 16e the Meeting tab pushed the red record button and
        // REM  "Tap to Record" off the bottom, and scrolling to it slid the title under the clock and battery. The boxed
        // REM  microphone hero (100 pt) and the large title are gone from this column: the title is the navigation bar's,
        // REM  the (i) and Recordings are its buttons, and the system keeps all three clear of the status bar on every
        // REM  iPhone. What is left — mode, meter, counter, record button — fits the 16e on both tabs without scrolling.
        VStack(spacing: 8) {
            // REM  TK.021, locked 2026 DEC 17: "recordings and transcription keeper should not be on the same line."
            // REM  Keep Recordings (N) and (i) in the top bar; place "Transcription Keeper" on its own line below.
            if !showingResults {
                Text("Transcription Keeper")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }

            statusRow

            // Show results or recording UI
            if showingResults {
                resultsView
            } else {
                recordingView
                documentRow
            }

            errorText
        }
        .padding(.horizontal)
        .padding(.bottom)
    }



    private var infoButton: some View {
        Button {
            showingAbout = true
        } label: {
            Label("About", systemImage: "info.circle")
                .labelStyle(.iconOnly)
        }
        .accessibilityLabel("About Transcription Keeper")
    }

    /// The (i) on the wide layouts' rail, where there is no navigation bar — his 2026-10-26 placement.
    private var railInfoButton: some View {
        Button {
            showingAbout = true
        } label: {
            Image(systemName: "info.circle")
                .font(.title)
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .accessibilityLabel("About Transcription Keeper")
    }

    // REM  TK.002, his update 2026 DEC 17 (12:00 PM): "try flooding the main recording screen with the hero microphone
    // REM  image as a full-bleed background image and tune from there", strictly within Apple's HIG. The boxed hero is
    // REM  still gone from the column (TK.001 keeps that height); the same artwork now sits behind the whole screen as a
    // REM  faint watermark over a tinted base — warm charcoal in Dark Mode, soft warm white in Light Mode — so every label
    // REM  stays system-coloured (light on dark, dark on light) and well above 4.5:1. Increase Contrast or Reduce
    // REM  Transparency removes the picture and leaves the plain system background. TUNING: the two opacities below.
    private var heroWatermarkOpacity: Double { colorScheme == .dark ? 0.12 : 0.08 }

    private var heroBaseColor: Color {
        colorScheme == .dark
            ? Color(red: 0.13, green: 0.10, blue: 0.09)   // warm charcoal, a breath of red-brown
            : Color(red: 0.98, green: 0.96, blue: 0.95)   // soft warm white
    }

    @ViewBuilder
    private var heroBackground: some View {
        if colorSchemeContrast == .increased || reduceTransparency {
            Color(uiColor: .systemBackground).ignoresSafeArea()
        } else {
            heroBaseColor
                .overlay {
                    // The artwork is dark line art on white. Multiply drops the white in Light Mode (dark lines on
                    // warm white); in Dark Mode it is inverted and screened, so the black drops and the lines glow
                    // faintly on charcoal. Either way no white box shows — only the microphone.
                    Group {
                        if colorScheme == .dark {
                            Image("KnightMicWaveform").resizable().scaledToFill()
                                .colorInvert()
                                .blendMode(.screen)
                        } else {
                            Image("KnightMicWaveform").resizable().scaledToFill()
                                .blendMode(.multiply)
                        }
                    }
                    .saturation(0.4)
                    .opacity(heroWatermarkOpacity)
                }
                .clipped()
                .ignoresSafeArea()
                .accessibilityHidden(true)
        }
    }

    /// TK.003 + TK.009 (4): one Recordings button for every take on this iPhone, counted once each.
    private var recordingsButton: some View {
        Button {
            showingRecordings = true
        } label: {
            Label(recordingsCount > 0 ? "Recordings (\(recordingsCount))" : "Recordings", systemImage: "list.bullet")
                .labelStyle(.titleOnly)
        }
        // Nothing changes under a held button: disabled, not hidden, while a take is being recorded.
        .disabled(recorder.isSessionActive)
        .accessibilityLabel(recordingsCount == 1 ? "Recordings, 1 recording" : "Recordings, \(recordingsCount) recordings")
    }

    /// The open document's recordings, counted once each (TK.009 (3)).
    private var documentTakeCount: Int { Set(documentAudio.map(\.lastPathComponent)).count }

    // REM  TK.009 (3), locked 2026 DEC 17: "Document (2)" counted PARAGRAPHS, so one take transcribed twice read as two
    // REM  recordings. The button now names what it counts: its recordings.
    private var documentLabel: String {
        switch documentTakeCount {
        case 0: return "Document"
        case 1: return "Document · 1 Recording"
        default: return "Document · \(documentTakeCount) Recordings"
        }
    }

    private var hasDocument: Bool { !documentParagraphs.isEmpty || !documentAudio.isEmpty }

    @ViewBuilder
    private var documentButton: some View {
        if hasDocument && !queueRunning && !recorder.isSessionActive {
            Button { showingResults = true } label: {
                Label(documentLabel, systemImage: "doc.text")
            }
            .buttonStyle(.bordered)
        }
    }

    /// Always in the layout at one height, so the record button above it never moves.
    private var documentRow: some View {
        // REM  TK.013, locked 2026 DEC 17: back to the 44 pt minimum touch target (build 65's compact pass had made it 32).
        documentButton
            .oneLineUnlessAccessibility()
            .frame(minHeight: 44)
            .frame(maxWidth: .infinity)
    }

    // REM: one line, shrunk to fit. At his phone's larger text size the title
    // wrapped to two lines, and that extra line helped push Meeting mode off the
    // top (his report, 2026-10-23: "the hero image is cut off at the top").
    private var titleText: some View {
        Text("Transcription Keeper")
            .font(.largeTitle)
            .fontWeight(.bold)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }


    /// Transcribes an earlier take exactly as a new one is — same path, same results screen.
    // REM  TK.007: a take that already belongs to a document opens THAT document and is transcribed again in place —
    // REM  build 62 appended it to whatever document was open, which is how one take landed in its document twice.
    private func transcribeEarlier(_ url: URL) {
        transcriptPlayer.stop()
        selectedTakeIndex = 0
        isEditingTranscript = false
        isTranscriptEditorFocused = false
        if let owner = TranscriptStore.document(containing: url.lastPathComponent), owner.name != currentDocument?.name {
            currentDocument = owner
            documentParagraphs = owner.paragraphs
            documentAudio = owner.audioURLs
        }
        showingResults = false
        enqueue(url)
    }

    private func refreshCounts() {
        recordingsCount = Take.all().count
    }

    @ViewBuilder
    private var errorText: some View {
        if let error = recorder.errorMessage ?? transcriptionService.errorMessage {
            Text(error)
                .font(.caption)
                .foregroundStyle(AppColors.accessibleRed)
                .padding(.horizontal)
        } else if let warning = transcriptionService.warningMessage {
            Label(warning, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(AppColors.audioOnlyOrange)
                .padding(.horizontal)
        }
    }

    private var statusRow: some View {
        // ⭐ STATUS ROW — ALWAYS PRESENT, INVISIBLE WHEN IDLE.
        //
        // MICHAEL FOUND THIS, 2026-09-08, after three wrong diagnoses from me:
        // "i found it, its the 'listening. ..' it causes everything to slide down."
        // It was wrapped in `if recorder.isSessionActive`, so starting a take INSERTED
        // a row at the top of the screen and pushed the entire layout down — including
        // the push-to-talk button, under a thumb that had not moved, in the direction
        // that means cancel.
        //
        // And the fix is his too: "maybe have invisable letters." The row is now always
        // in the layout at a fixed height; at rest the dot and the letters are simply
        // drawn in clear. The space is occupied whether or not anything is showing, so
        // there is nothing left that can move.
        HStack(spacing: 8) {
            if transcriptionService.isTranscribing {
                ProgressView()
                    .scaleEffect(0.8)
                Text(transcriptionService.statusMessage)
                    .font(.headline)
                    .foregroundStyle(.blue)
            } else {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 12, height: 12)
                Text(statusText)
                    .font(.headline)
                    .foregroundStyle(statusTextColor)
            }
        }
        // REM  TK.023, locked 2026 DEC 17: keep the invisible status row out of VoiceOver and accessibility audits.
        .opacity(transcriptionService.isTranscribing || recorder.isSessionActive ? 1 : 0)
        .accessibilityHidden(!transcriptionService.isTranscribing && !recorder.isSessionActive)
        // ⚠️ NO FORCED HEIGHT. Clamping this to 22pt made ".headline" text draw OUTSIDE
        // its frame — SwiftUI overflows rather than shrinking — and "Listening..."
        // landed on top of the mode picker. His report: "listening appears over the
        // tabs." The row does not need a clamp: it is always in the layout now, with
        // the same font in every state, so its height is already constant.
    }

    // MARK: - Wide layout (iPhone Duo, landscape, iPad)
    //
    // His layout, 2026-10-26, looking at the iPhone Duo simulator: "that red button needs
    // to be close to the human finger. on the duo the optomization language has setting
    // buttons and tools often used on the right under the wifi batteryy and signal dots" ·
    // "lets move the red record button under the time just shift right but not up and
    // lower the transcription keeper below the audio level with the hero image below that"
    // · "the 00:00:00 would be in the center above transcription keeper".
    //
    // Centre, top to bottom: mode, audio level, status, counter, title, hero.
    // Right rail: the (i) under the status bar, the record button at the bottom where the
    // thumb is. The rail is its own column, so nothing in the centre can move the button.
    //
    // His, after seeing all four front-screen positions: "the i should be under the time
    // signal strength column probably the tabs to so you can navigate with your thumb" ·
    // asked whether the (i) belongs at the bottom, he kept it at the top — it is the
    // least-used control, and next to a hold-to-talk button a slip would open About
    // mid-take.
    //
    // ⭐ TWO FRAMES ON THE FRONT SCREEN. His design, 2026-10-26: "left frame would have
    // everyentity that you see on my screen now and thr right frame has the clock the
    // battery circle with signal strenth circle thing where you could move the (i) tabs
    // and revord button to live in the right tab".
    //
    // iOS reports that right frame as a trailing safe-area inset (84 pt on the front
    // screen upright) but gives no height for the clock at its top — the status-bar frame
    // reads 466 × 2. So the controls are stacked UP FROM THE BOTTOM: red button, then
    // Meeting/PTT, then (i). They land under the clock without anyone knowing its height,
    // which is the guess that once put the (i) under the battery.
    //
    // No strip (sideways, the Duo open, iPad): the 130 pt rail beside the centre, (i) on top.
    //
    // ⚠️ THE ONE MEASURED NUMBER: the (i) sits 150 pt down, right under the Wi-Fi/battery
    // circle. His, 2026-10-26: "the (i) needs to be up right under the signal strength" —
    // the side button with the fingerprint reader is at that height, so the thumb is
    // already there. 150 was measured off the iPhone Duo simulator (iOS 27.1); a real Duo
    // or a larger text size may put the clock lower. He accepted that risk: "we will
    // probably have to redo all of this in november."
    private let clockStripClearance: CGFloat = 155

    /// His, 2026-10-26: "the (i) is off center and a few points too close to the circle,
    /// the ciecle should have close to the same distance from the time to the top as the
    /// (i) to the bottom". Measured off the simulator at 3x: clock 86–99 pt, circle top
    /// 110 (an 11 pt gap), its dots end at 151, the (i) glyph started at 157 — 6 pt. So
    /// 150 → 155. The system centres the circle at x 418, the strip's middle is 424, so
    /// the (i) moves 6 pt left to sit under it.
    private let clockStripCentreCorrection: CGFloat = -6

    private func wideLayout(screenHeight: CGFloat, strip: CGFloat, topInset: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 0) {
            if strip > 0 {
                stripCenterColumn
            } else {
                ViewThatFits(in: .vertical) {
                    wideCenterColumn(screenHeight: screenHeight)
                    ScrollView { wideCenterColumn(screenHeight: screenHeight) }
                        .scrollBounceBehavior(.basedOnSize)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }

            if strip == 0 {
                VStack(spacing: 16) {
                    railInfoButton
                    if showsRecordControls {
                        stackedModePicker(width: 100)
                    }
                    Spacer(minLength: 24)
                    if showsRecordControls {
                        recordControl(diameter: 96, narrow: false)
                    }
                }
                .frame(width: 130)
                .padding(.vertical)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) {
            if strip > 0 {
                // His, 2026-10-26: "now the tabs and PTT are too low", then "have the red
                // PTT below the (i) but above (meeting)(PTT)". One stack from under the
                // clock: (i), red button, Meeting, PTT.
                //
                // Into the strip: the overlay is laid out inside the safe area, and the
                // strip is the trailing inset, so it moves right by exactly that inset.
                VStack(spacing: 16) {
                    railInfoButton
                        .offset(x: clockStripCentreCorrection)
                    if showsRecordControls {
                        recordControl(diameter: strip - 16, narrow: true)
                        stackedModePicker(width: strip - 8)
                    }
                }
                    .frame(width: strip)
                    .padding(.top, max(0, clockStripClearance - topInset))
                    .offset(x: strip)
            }
        }
    }

    /// The left frame on the Duo's front screen. His, 2026-10-26: "Transcription Keeper
    /// title should be on the bottom with the hero image center screen". Meter and counter
    /// stay at the top, the hero takes the middle, the title sits at the bottom beside the
    /// record button.
    private var stripCenterColumn: some View {
        VStack(spacing: 20) {
            if showingResults {
                resultsView
                errorText
            } else {
                if usePushToTalk {
                    pushToTalkMeter
                } else {
                    classicMeter
                    speakerCount
                }
                statusRow
                durationDisplay
                documentStrip
                errorText
                Spacer(minLength: 0)
                titleText
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var showsRecordControls: Bool { !showingResults }


    /// A thin bar under the status line — drawn over the space below it, so it adds no height.
    @ViewBuilder
    private var transcribingBar: some View {
        if transcribingLine != nil {
            ProgressView(value: transcriptionService.progress)
                .tint(.red)
                .frame(width: 160)
                .offset(y: 8)
        }
    }

    /// While a take transcribes, the words under the record button say so — same line, same height.
    private var transcribingLine: String? {
        guard queueRunning, !recorder.isSessionActive else { return nil }
        let length = transcriptionService.audioLength
        let place = takeQueue.count > 1 ? " · \(takeQueue.count - 1) waiting" : ""
        guard length > 0 else { return "Transcribing…" + place }
        return "Transcribing \(formatDuration(transcriptionService.progress * length)) of \(formatDuration(length))" + place
    }

    private var documentStrip: some View {
        VStack(spacing: 6) {
            if queueRunning {
                Text(takeQueue.count > 1
                     ? "Transcribing paragraph \(documentParagraphs.count + 1) · \(takeQueue.count - 1) waiting"
                     : "Transcribing paragraph \(documentParagraphs.count + 1)")
                    .font(.title3.weight(.semibold))
                ProgressView(value: transcriptionService.progress)
                    .tint(.red)
                    .padding(.horizontal, 24)
                Text("Keep recording, or lock your iPhone.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .oneLineUnlessAccessibility()
            } else if !recorder.isSessionActive {
                // REM  His, 2026-10-27: "earlier recordings should be up closer to the red button" · then "the earlier
                // REM  recordings button is so far down i had to scroll the top is gone now". So ONE row, pinned to the top
                // REM  of a shorter strip: Document · Saved · Earlier, short labels so all three fit an iPhone's width.
                // TK.003: on the wide layouts (no navigation bar) Recordings sits beside Document, one button for both
                // the old Saved and Earlier.
                HStack(spacing: 8) {
                    documentButton
                    Button { showingRecordings = true } label: {
                        Label(recordingsCount > 0 ? "Recordings (\(recordingsCount))" : "Recordings", systemImage: "list.bullet")
                    }
                    .buttonStyle(.bordered)
                }
                .oneLineUnlessAccessibility()
            }
        }
        .frame(minHeight: 72, alignment: .top)
        .frame(maxWidth: .infinity)
    }

    /// Where the open document sits among the saved ones, newest first by when each was made.
    private var documentPlace: (index: Int, count: Int)? {
        let all = TranscriptStore.all().sorted { $0.created > $1.created }
        guard let name = currentDocument?.name, let index = all.firstIndex(where: { $0.name == name }) else { return nil }
        return (index, all.count)
    }

    /// Left (by: 1) = the next older document; right (by: -1) = the next newer.
    private func swipeDocument(_ by: Int) {
        guard !queueRunning else { return }
        let all = TranscriptStore.all().sorted { $0.created > $1.created }
        guard let name = currentDocument?.name, let index = all.firstIndex(where: { $0.name == name }),
              all.indices.contains(index + by) else { return }
        transcriptPlayer.stop()
        selectedTakeIndex = 0
        isEditingTranscript = false
        isTranscriptEditorFocused = false
        let next = all[index + by]
        currentDocument = next
        documentParagraphs = next.paragraphs
        documentAudio = next.audioURLs
    }

    /// The edited text back into paragraphs, saved as typed.
    private static func paragraphs(of text: String) -> [String] {
        text.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func applyEdit() {
        let paragraphs = Self.paragraphs(of: editText)
        guard paragraphs != documentParagraphs else { return }
        documentParagraphs = paragraphs
        if var document = currentDocument {
            document.paragraphs = paragraphs
            if document.audio.count == 1, let onlyTake = document.audio.first {
                var texts = document.takeText ?? [:]
                texts[onlyTake] = document.text
                document.takeText = texts
            } else if document.audio.count == paragraphs.count {
                var texts = document.takeText ?? [:]
                for (fileName, paragraph) in zip(document.audio, paragraphs) {
                    texts[fileName] = paragraph
                }
                document.takeText = texts
            }
            document.changed = .now
            TranscriptStore.save(document)
            TranscriptStore.mirrorToICloud(document)
            currentDocument = document
        }
    }

    private func renameCurrentDocument() {
        guard let document = currentDocument else { return }
        if let updated = TranscriptStore.rename(document, to: renameDraft) {
            currentDocument = updated
            refreshCounts()
        }
    }

    /// A finished take joins the queue. Record stays live; the queue transcribes one take at a time, in order.
    // REM  ONE DOCUMENT, MANY TAKES — his design 2026-10-27: each take becomes its own paragraph of one document.
    // REM  TK.007, locked 2026 DEC 17: "Re-transcribe in place automatically (replacing the existing paragraph rather
    // REM  than duplicating the audio file or paragraph)". A take already in the document is not added again; its new
    // REM  text replaces the paragraph it made before.
    private func enqueue(_ taken: URL) {
        // Saved with its document: out of the temporary folder, into the document's record.
        let url = TranscriptStore.keep(taken)
        let name = url.lastPathComponent
        var document = currentDocument ?? SavedDocument(name: TranscriptStore.newName(), created: .now, changed: .now,
                                                        paragraphs: documentParagraphs, audio: [])
        if !document.audio.contains(name) {
            document.audio.append(name)
        }
        document.changed = .now
        TranscriptStore.save(document)
        currentDocument = document
        lastRecordingURL = url
        if !documentAudio.contains(where: { $0.lastPathComponent == name }) {
            documentAudio.append(url)
        }
        guard !takeQueue.contains(url) else { return }
        takeQueue.append(url)
        recorder.startMonitoring()
        refreshCounts()
        guard !queueRunning else { return }
        queueRunning = true
        Task {
            while let next = takeQueue.first {
                // What this take said last time, if it was transcribed before — the paragraph to replace.
                let previous = currentDocument.flatMap { Take.transcript(of: next.lastPathComponent, in: $0) }
                await transcribeAndSeparate(url: next)
                let text = transcriptionService.transcription.trimmingCharacters(in: .whitespacesAndNewlines)
                if transcriptionService.errorMessage == nil, !text.isEmpty, text != "(No speech detected)" {
                    if let previous, let index = documentParagraphs.firstIndex(of: previous) {
                        documentParagraphs[index] = text
                    } else {
                        documentParagraphs.append(text)
                    }
                    if var document = currentDocument {
                        document.paragraphs = documentParagraphs
                        var texts = document.takeText ?? [:]
                        texts[next.lastPathComponent] = text
                        document.takeText = texts
                        document.changed = .now
                        TranscriptStore.save(document)
                        TranscriptStore.mirrorToICloud(document)
                        currentDocument = document
                    }
                }
                takeQueue.removeFirst()
            }
            transcriptionService.transcription = documentParagraphs.joined(separator: "\n\n")
            refreshCounts()
            queueRunning = false
        }
    }

    @ViewBuilder
    private func recordControl(diameter: CGFloat, narrow: Bool) -> some View {
        if usePushToTalk {
            pushToTalkControl(diameter: diameter, narrow: narrow)
        } else {
            classicRecordControl(diameter: narrow ? diameter : 80, narrow: narrow)
        }
    }

    /// Meeting / PTT stacked, because the rail is too narrow for side-by-side tabs.
    /// Same rule as the segmented picker: no switching mid-take.
    private func stackedModePicker(width: CGFloat) -> some View {
        VStack(spacing: 8) {
            modeButton("Meeting", pushToTalk: false, width: width)
            modeButton("PTT", pushToTalk: true, width: width)
        }
        .disabled(recorder.isSessionActive || transcriptionService.isTranscribing)
    }

    private func modeButton(_ title: String, pushToTalk: Bool, width: CGFloat) -> some View {
        let selected = usePushToTalk == pushToTalk
        return Button {
            usePushToTalk = pushToTalk
        } label: {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: width, height: 44)
                .background(selected ? Color.accentColor.opacity(0.15) : Color.gray.opacity(0.12),
                            in: Capsule())
                .foregroundStyle(selected ? Color.accentColor : Color.primary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// REM: the hero scales with the screen height. Sideways on the Duo's front screen
    /// (his screens 2 and 4) a fixed 100 pt image touched the bottom edge; on the Duo open
    /// he asked "can you make the hero larger?". A sixth of the height: about 78 pt
    /// sideways on the front screen, about 158 on the Duo open. Claude's number, not his.
    /// Then his: "can you do four times what it was?" — 400 pt (4 × the original 100)
    /// on screens at least 900 pt tall, the Duo open in portrait (951) and large iPads.
    /// Shorter screens keep the sixth; 400 cannot fit sideways on the front screen (466).
    private func wideCenterColumn(screenHeight: CGFloat) -> some View {
        VStack(spacing: 20) {
            if showingResults {
                resultsView
            } else {
                if usePushToTalk {
                    pushToTalkMeter
                } else {
                    classicMeter
                    speakerCount
                }
                statusRow
                durationDisplay
                documentStrip
            }

            errorText

            Spacer(minLength: 0)
            titleText
        }
        .padding()
    }

    var body: some View {
        // ⛔ THE HERO MUST NEVER LEAVE THE TOP OF THE SCREEN.
        //
        // His report, 2026-10-23, build 30 on the 16e: "it cuts off for the meeting tab but
        // comes back for the ptt tab." Meeting mode adds the sensitivity slider and the
        // speaker count; at his text size the column became taller than the screen, and a
        // too-tall stack centres — so it spilled off the TOP, hero and (i) first.
        //
        // REM: no guessed spacing numbers (the (i) history below shows where that leads).
        // If the column fits, it is drawn exactly as before. If it does not, the same
        // column goes in a scroll view, which starts at the top — so the hero is always
        // seen first and the rest is a scroll away instead of off the edge.
        //
        // REM: which layout is decided by the SHAPE of the space, not the device name —
        // the iPhone Duo notes: "size classes not idioms". A regular iPhone in portrait is
        // about twice as tall as it is wide (0.46 on the largest); the Duo's outer screen,
        // the Duo open, landscape and iPad are all wider than 0.6, and get the side rail.
        // The 0.6 line is Claude's choice, not his.
        //
        // ⚠️ MEASURE THE WHOLE SCREEN, SAFE AREA INCLUDED. The Duo's front screen puts the
        // clock and Wi-Fi in a column down the right side, which comes off the safe width —
        // measured inside it, the front screen (466 × 678 pt, 0.69) read as a regular
        // iPhone and kept the old layout. His screen, 2026-10-26, caught it.
        NavigationStack {
        GeometryReader { geometry in
            let insets = geometry.safeAreaInsets
            let screenWidth = geometry.size.width + insets.leading + insets.trailing
            let screenHeight = geometry.size.height + insets.top + insets.bottom
            if screenWidth > screenHeight * 0.6 {
                // Only upright: sideways, the trailing inset is the camera's, not a clock strip.
                wideLayout(screenHeight: screenHeight,
                           strip: screenHeight > screenWidth ? insets.trailing : 0,
                           topInset: insets.top)
                    // The wide layouts keep his rail: the (i) under the clock strip, the record button by the thumb,
                    // Recordings beside Document. No navigation bar there.
                    .toolbar(.hidden, for: .navigationBar)
            } else {
                // Fits on every current iPhone at the default text size; at the largest accessibility sizes the
                // same column scrolls — under the navigation bar, never under the status bar (TK.001).
                // REM  TK.026, locked 2026 DEC 17: resultsView (Transcript) must always live in a top-anchored ScrollView
                // REM  so its header never overflows upward underneath the Liquid Glass Recordings (N) toolbar pill or status bar
                // REM  at Accessibility Dynamic Type sizes.
                Group {
                    if showingResults {
                        ScrollView {
                            mainColumn
                                .padding(.top, 8)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .clipped()
                    } else {
                        ViewThatFits(in: .vertical) {
                            mainColumn
                            ScrollView {
                                mainColumn
                            }
                            .scrollBounceBehavior(.basedOnSize)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { recordingsButton }
                    ToolbarItem(placement: .topBarTrailing) { infoButton }
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Done") {
                            isEditingTranscript = false
                            isTranscriptEditorFocused = false
                        }
                    }
                }
            }
        }
        .background { heroBackground }
        }
        .tint(AppColors.accessibleBlue)
        // ⛔ THE CONTAINER MUST BE THE SCREEN, OR THE INSET RIDES THE CONTENT.
        //
        // His report, 2026-09-14, on an iPhone 16e: "the (i) is under the battery and i can
        // not tap it" — and only in PTT mode. The transcript screens placed it correctly.
        //
        // ⚠️ `.safeAreaInset` BELOW IS ATTACHED TO THIS VSTACK, NOT TO THE WINDOW. A VStack
        // sizes to its content and centres, so when PTT mode makes the content taller —
        // level meter, session counter, the big hold-to-talk button — the stack overflows
        // UPWARD and the inset goes with it, straight under the status bar. Outside the
        // safe area there is nothing to tap: the hit test never reaches it.
        //
        // Filling the container first pins the inset to the SCREEN's safe area, which is
        // what the earlier fix intended. It works the same on a notch and on the Dynamic
        // Island — "the island messed things up," and the point of an inset is that the
        // island's height stops being a number anyone has to know.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            hasPermission = await recorder.requestPermission()
            let speechPermission = await transcriptionService.requestPermission()
            if hasPermission {
                recorder.startMonitoring()
            } else {
                showingPermissionAlert = true
            }
            if !speechPermission {
                transcriptionService.errorMessage = "Speech recognition permission required"
            }
        }
        .onDisappear {
            transcriptPlayer.stop()
            recorder.stopMonitoring()
        }
        .alert("Microphone Access Required", isPresented: $showingPermissionAlert) {
            Button("OK") { }
        } message: {
            Text("Please enable microphone access in Settings to record audio.")
        }
        // REM  TK.007 + TK.009 (2): the sheet shares exactly what was chosen, captured when it opens.
        .sheet(item: $sharePayload) { payload in
            ShareSheet(items: payload.items)
        }
        .confirmationDialog(shareAudioTitle, isPresented: $choosingAudio, titleVisibility: .visible) {
            Button("Share All \(shareableAudio.count) Recordings") { sharePayload = SharePayload(items: shareableAudio) }
            ForEach(Array(shareableAudio.enumerated()), id: \.element) { index, url in
                Button(takeTitle(url, number: index + 1)) { sharePayload = SharePayload(items: [url]) }
            }
            Button("Cancel", role: .cancel) { }
        }
        .confirmationDialog("Re-transcribe which recording?", isPresented: $choosingRetranscribe, titleVisibility: .visible) {
            ForEach(Array(shareableAudio.enumerated()), id: \.element) { index, url in
                Button(takeTitle(url, number: index + 1)) { transcribeEarlier(url) }
            }
            Button("Cancel", role: .cancel) { }
        }
        .alert("Delete this document?", isPresented: $confirmingDeleteDocument) {
            Button("Delete", role: .destructive) { deleteCurrentDocument() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("The document and its recordings are removed from this iPhone and can't be brought back.")
        }
        .alert("Rename Document", isPresented: $showingRenameAlert) {
            TextField("Document name", text: $renameDraft)
            Button("Save") { renameCurrentDocument() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Enter a new name for this transcript.")
        }
        .sheet(isPresented: $showingAbout) {
            AboutView()
        }
        .sheet(isPresented: $showingRecordings, onDismiss: refreshCounts) {
            RecordingsView(transcribe: transcribeEarlier) { document in
                transcriptPlayer.stop()
                selectedTakeIndex = 0
                isEditingTranscript = false
                isTranscriptEditorFocused = false
                currentDocument = document
                documentParagraphs = document.paragraphs
                documentAudio = document.audioURLs
                showingResults = true
            }
        }
        .onChange(of: showingResults) {
            if !showingResults {
                transcriptPlayer.stop()
                isEditingTranscript = false
                isTranscriptEditorFocused = false
            }
        }
        .onChange(of: recorder.isSessionActive, initial: true) {
            if recorder.isSessionActive {
                transcriptPlayer.stop()
                isEditingTranscript = false
                isTranscriptEditorFocused = false
            }
            refreshCounts()
        }
        .onAppear {
            TranscriptStore.receiveShared()
            TranscriptStore.repairDuplicates()
            TranscriptStore.purgeExpired()
            refreshCounts()
        }
        // REM  B-031.4: "yes add share to transcription keeper too." A text shared while the app sat in the background
        // REM  is picked up when you come back to it, so Saved shows it without a relaunch.
        .onChange(of: scenePhase) {
            if scenePhase != .active {
                transcriptPlayer.pause()
            } else if TranscriptStore.receiveShared() > 0 {
                refreshCounts()
            }
        }
        // His report, 2026-09-08: "the (i) is too small and squished under the battery."
        // Then, after more padding: "top of the (i) circle is under the battery."
        //
        // ⚠️ PADDING WAS THE WRONG TOOL. An overlay is positioned against the view's own
        // bounds, which run up under the status bar, so clearing the battery meant guessing
        // a number — and the number that works on one phone is wrong on the next, because
        // the Dynamic Island is a different height from a notch and different again from
        // neither.
        //
        // safeAreaInset places the button INSIDE the safe area by construction. It clears
        // the status bar on every device without a magic number, and because it reserves
        // its own row it cannot overlap anything below it either.
    }

    // ⚠️ THIS BLOCK IS ALWAYS IN THE LAYOUT, EVEN WHEN IT SHOWS NOTHING.
    //
    // Michael, 2026-09-08: "before recording on either the squelch slider or the ptt
    // while recording the counter appears sliding the ptt under your finger, looks like
    // an accidental undo."
    //
    // It was inserted with `if recorder.isSessionActive`, so starting a take grew the
    // stack and pushed everything below it DOWN — including the push-to-talk button,
    // which travels down for exactly one reason: cancel. The finger never moved. The
    // instrument moved under it, and it looked like the take had just been thrown away.
    //
    // His follow-up, same minute: "the counter should always be there." So it is not
    // hidden and spaced — it is ALWAYS SHOWING, reading zero when idle. An instrument's
    // display stays lit; a readout that appears when you start is a readout you cannot
    // check BEFORE you start.
    // Reserving the height costs nothing and means the button is nailed to the glass.
    // An instrument you operate without looking cannot move while you are holding it.
    /// The DIGITS are the glass, not a card behind them.
    ///
    /// Michael, 2026-09-08, correcting the first attempt: "i was describing the actual
    /// numbers being glass almost clear not a card with the nubers zero because the card
    /// dissapears and then the numbers turn red."
    ///
    /// The first version put a glass panel around the counter, so starting a take made a
    /// whole card vanish — a second thing moving on screen at the exact moment he is
    /// holding a button that cancels on movement. Now nothing appears or disappears.
    /// The same numerals are always in the same place and only their MATERIAL changes:
    /// near-clear glass at rest, solid colour once a take is being kept.
    private var counterStack: some View {
        VStack(spacing: 4) {
            Group {
                if recorder.isSessionActive {
                    // ⚠️ SAME HEIGHT AS THE GLASS BRANCH, EXPLICITLY. Letting this one take
                    // its intrinsic size made the two states differ by a few points, and
                    // those points moved the button under his finger the moment a take
                    // started. Reported twice — the second time as "on the push to talk the
                    // counter makes the pt button slide down."
                    counterText
                        .foregroundStyle(counterColor)
                        .frame(minHeight: counterHeight)
                } else {
                    // Glass in the shape of the glyphs: the effect is masked BY the text,
                    // so the numerals themselves are the window rather than sitting on one.
                    //
                    // REM: a faint copy of the digits sits under the glass. On a white
                    // background glass has nothing to bend and the counter vanished (seen
                    // on the iPhone Duo simulator, 2026-10-26). Same place, same size —
                    // nothing moves.
                    // REM  Build 64 check, 2026-12-17 1:07 PM, Michael's iPhone 16e: over the flooded microphone art the
                    // REM  idle glass counter was too faint to read in Light Mode. Idle numerals are now drawn in the
                    // REM  system secondary label colour — readable on the tinted background in Light and Dark Mode — and
                    // REM  turn solid red only while a take is being kept, so idle and recording still look different.
                    counterText
                        .foregroundStyle(AppColors.secondaryInk)
                        .frame(minHeight: counterHeight)
                }
            }
            .frame(minHeight: counterHeight)

            Text("Session: \(formatDuration(recorder.sessionDuration))")
                .font(.caption)
                .foregroundStyle(AppColors.secondaryInk)
        }
        .frame(minHeight: counterHeight + 28)
        .frame(maxWidth: .infinity)
    }

    private var counterText: Text {
        Text(formatDuration(recorder.capturedDuration))
            .font(.system(size: counterSize, weight: .light, design: .monospaced))
    }

    /// Red only while a take is actually being kept.
    private var counterColor: Color {
        if willCancel { return AppColors.secondaryInk }
        return recorder.isSessionActive ? AppColors.accessibleRed : AppColors.secondaryInk
    }

    private var durationDisplay: some View { counterStack }

    // MARK: - Recording View

    // MARK: - Recording View
    //
    // ⚠️ TWO MODES, AND THE TOGGLE IS THE POINT. Michael, 2026-09-08, after the first
    // build shipped with the old mode deleted: "where is the toggle to switch between
    // squelch record shutter and PTT it only says hold to talk and is no slider."
    // The branch is called ptt-toggle. "Replaces the gain slider and the record shutter"
    // meant replaces them WHILE PUSH TO TALK IS ON, not instead of them forever.
    //
    // His labels, 2026-09-08: "meeting and PTT". Meeting is the voice-activated mode —
    // set the squelch and let it run through a conversation. PTT is deliberate: nothing is
    // kept unless a finger is down. The names say what the mode is FOR, not how it works.

    private var recordingView: some View {
        VStack(spacing: 0) {
            modePicker

            if usePushToTalk {
                pushToTalkRecordingView
            } else {
                classicRecordingView
            }
        }
    }

    private var modePicker: some View {
        Picker("Mode", selection: $usePushToTalk) {
            Text("Meeting").tag(false)
            Text("PTT").tag(true)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 30)
        .padding(.top, 8)
        // Switching modes mid-take would leave a recording running with no control
        // on screen to stop it. Close the take first, then change the instrument.
        .disabled(recorder.isSessionActive || transcriptionService.isTranscribing)
    }

    private var pushToTalkRecordingView: some View {
        VStack(spacing: 12) {
            Spacer()

            pushToTalkMeter

            durationDisplay

            Spacer()

            pushToTalkControl

            Spacer()
        }
    }

    // The level meter STAYS. With the threshold gone it is no longer a control,
    // it is the only proof the microphone is hearing anything at all.
    private var pushToTalkMeter: some View {
        VStack(spacing: 8) {
            Text("Audio Level")
                .font(.caption)
                .foregroundStyle(AppColors.secondaryInk)

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.gray.opacity(0.3))

                    RoundedRectangle(cornerRadius: 4)
                        .fill(levelColor)
                        .frame(width: geometry.size.width * CGFloat(recorder.currentLevel))
                }
            }
            .frame(height: 24)
        }
        .padding(.horizontal, 30)
    }

    private var pushToTalkControl: some View { pushToTalkControl(diameter: 96) }

    /// `narrow` is the Duo's 84 pt clock strip: the wording gets two lines at a fixed
    /// height there, so "Slide down to cancel" fits without the label changing size.
    //
    // ⭐ IN THE STRIP THE LABEL GOES ABOVE THE BUTTON. His, 2026-10-26: "hold to talk can
    // represent the line do break your eyes from seeing the record button is not centered
    // with the (i)". It also stays readable while held — the thumb and hand cover what is
    // below the button, and "Slide down to cancel" is the line you need to see then.
    private func pushToTalkControl(diameter: CGFloat, narrow: Bool = false) -> some View {
        VStack(spacing: narrow ? 12 : 24) {
            if narrow { pushToTalkText(narrow: true) }
            pushToTalkButton(diameter: diameter)
            if !narrow { pushToTalkText(narrow: false) }
        }
    }

    private func pushToTalkText(narrow: Bool) -> some View {
        Text(transcribingLine ?? pushToTalkLabel)
            .font(narrow ? .caption2 : .caption)
            .fontWeight(transcribingLine == nil ? .regular : .semibold)
            .multilineTextAlignment(.center)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : (narrow ? 2 : 1))
            .foregroundStyle(willCancel || transcribingLine != nil ? AppColors.accessibleRed : AppColors.secondaryInk)
            .frame(minHeight: narrow ? 30 : 18)
            .overlay(alignment: .bottom) { transcribingBar }
            .animation(.easeInOut(duration: 0.15), value: willCancel)
    }

    /// ⚠️ THIS VIEW DOES NOT MOVE. NOT BY A POINT, NOT FOR A MOMENT.
    ///
    /// Michael reported it four times on 2026-09-08 — "sliding the ptt under your finger",
    /// "the counter makes the pt button slide down", "the counter still slides", and
    /// finally "it moves in some sort of animation". Three different causes were found and
    /// fixed and it still moved, because each fix removed one mover and left another:
    /// a conditional counter that changed the layout height, two counter states of
    /// different sizes, a frame that grew from 80 to 104 when held, a spring that settled
    /// afterwards, and an offset that followed his thumb.
    ///
    /// The lesson is the one his Skills Lab already had: fixing the interesting mover and
    /// leaving the boring one is not a fix. So every source of motion is gone rather than
    /// tuned. **The only things that change are colour and wording.**
    ///
    /// The cancel still works exactly as before — the gesture measures how far his thumb
    /// has travelled. It simply no longer drags the instrument along with it. A machine
    /// you operate without looking has to be where you left it.
    private func pushToTalkButton(diameter: CGFloat) -> some View {
        ZStack {
            Circle()
                .fill(willCancel ? Color.gray : Color.red)
                .frame(width: diameter, height: diameter)

            Image(systemName: willCancel ? "xmark" : "mic.fill")
                .font(.system(size: diameter * 0.35, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: diameter + 14, height: diameter + 14)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if !isTalking { beginTalking() }
                    dragOffset = value.translation.height
                }
                .onEnded { _ in
                    endTalking(cancelled: willCancel)
                }
        )
        // REM  TK.017, locked 2026 DEC 17: VoiceOver cannot press and hold a drag gesture, so the button is one element
        // REM  named Record / Stop whose double-tap starts the take and a second double-tap keeps it.
        .accessibilityElement()
        .accessibilityLabel(isTalking ? "Stop" : "Record")
        .accessibilityHint(isTalking ? "Double-tap to stop and keep this take." : "Push to talk. Double-tap to start recording.")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            if isTalking { endTalking(cancelled: false) } else { beginTalking() }
        }
        .disabled(transcriptionService.isTranscribing)
    }

    private func beginTalking() {
        isTalking = true
        dragOffset = 0
        showingResults = false

        // ⚠️ OPEN THE GATE. The recorder only captures above its threshold, which is
        // correct for voice activation and wrong here — the finger already said "now".
        // Leaving it at 0.15 would silently drop quiet speech while the button is held.
        savedThreshold = recorder.threshold
        recorder.threshold = 0
        recorder.startRecording()
    }

    /// Transcribe, then — only if more than one voice was asked for — separate the
    /// speakers and re-lay the transcript with labels.
    ///
    /// Both recording modes funnel through here on purpose. The push-to-talk path and
    /// the classic path each used to call `transcribe` themselves, and a feature wired
    /// into one of them would simply not exist in the other.
    private func transcribeAndSeparate(url: URL) async {
        await transcriptionService.transcribe(audioURL: url)
        detectedSpeakers = []

        // Nothing to separate: one voice, no words, or the transcriber failed.
        guard expectedSpeakers > 1,
              !transcriptionService.tokens.isEmpty,
              transcriptionService.errorMessage == nil else { return }

        #if canImport(FluidAudio)
        transcriptionService.statusMessage = "Separating speakers…"
        do {
            let spans = try await DiarizationService.diarize(fileAt: url,
                                                             expectedSpeakers: expectedSpeakers)
            let laid = SpeakerLayout.layOutDetectingSpeakers(
                tokens: transcriptionService.tokens, spans: spans)
            // Only replace the transcript if the layout produced something. A silent
            // swap to an empty string would read as "the recording was lost".
            if !laid.text.isEmpty {
                transcriptionService.transcription = laid.text
                detectedSpeakers = laid.speakers
            }
            transcriptionService.statusMessage = "Transcription complete"
        } catch {
            // The words are already transcribed and on screen. Losing the speaker
            // labels must not take the transcript with it — say so and keep the text.
            transcriptionService.statusMessage = "Speakers could not be separated"
            transcriptionService.errorMessage =
                "Speakers could not be separated: \(error.localizedDescription). The transcript is still here."
        }
        #endif
    }

    private func endTalking(cancelled: Bool) {
        isTalking = false
        dragOffset = 0

        // Give squelch its setting back before anything else can read it.
        if let savedThreshold { recorder.threshold = savedThreshold }
        savedThreshold = nil

        let url = recorder.stopRecording()

        if cancelled {
            // Throw the take away rather than transcribing it. Deleting the file is the
            // point — a cancelled recording that stays on disk is not cancelled.
            if let url { try? FileManager.default.removeItem(at: url) }
            recorder.startMonitoring()
            return
        }

        guard let url else {
            recorder.startMonitoring()
            return
        }

        enqueue(url)
    }

    /// How many people are about to talk.
    ///
    /// ⚠️ THIS IS SET BEFORE RECORDING, NOT AFTER, and that is not a limitation — the
    /// diarizer is told how many voices to cluster into, so the number has to be a
    /// decision rather than something inferred from the audio. Michael's own phrasing
    /// on the Lighthouse version — "Just me talking" / "N people talking" — is kept
    /// word for word, because it asks the question in the terms the user is in.
    ///
    /// Hidden entirely when FluidAudio is not linked: a control that cannot do
    /// anything is worse than no control.
    @ViewBuilder
    private var speakerCount: some View {
        if diarizationAvailable {
            VStack(spacing: 4) {
                Stepper(value: $expectedSpeakers, in: 1...8) {
                    Text(expectedSpeakers == 1 ? "Just me talking" : "\(expectedSpeakers) people talking")
                        .font(.subheadline)
                        .oneLineUnlessAccessibility()
                }
                Text(expectedSpeakers == 1
                     ? "Speakers will not be separated."
                     : "Labels are a guess you can correct afterwards.")
                    .font(.caption2)
                    .oneLineUnlessAccessibility()
                    .foregroundStyle(AppColors.secondaryInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 30)
            // Changing it mid-recording would apply to audio already captured.
            .disabled(recorder.isSessionActive || transcriptionService.isTranscribing)
        }
    }

    // REM  Build 64 check, 2026-12-17, Michael's iPhone 16e at his larger text size: "8 people talking" and its caption
    // REM  wrapped to two lines each and Meeting scrolled. Tighter gaps (6, not 12) between meter, speakers, counter and
    // REM  record button, and labels kept on one line, so Meeting fits like PTT; at accessibility sizes it still scrolls.
    private var classicRecordingView: some View {
        VStack(spacing: 6) {
            Spacer(minLength: 4)

            classicMeter

            speakerCount

            // Duration display
            durationDisplay

            Spacer()

            classicRecordControl

            Spacer(minLength: 4)
        }
    }

    private var classicMeter: some View {
        // Level Meter with Threshold
        VStack(spacing: 8) {
            Text("Audio Level")
                .font(.caption)
                .foregroundStyle(AppColors.secondaryInk)

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    // Background
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.gray.opacity(0.3))

                    // Level indicator
                    RoundedRectangle(cornerRadius: 4)
                        .fill(levelColor)
                        .frame(width: geometry.size.width * CGFloat(recorder.currentLevel))

                    // Threshold line
                    Rectangle()
                        .fill(Color.white)
                        .frame(width: 2)
                        .offset(x: geometry.size.width * CGFloat(recorder.threshold) - 1)
                }
            }
            .frame(height: 24)

            // Threshold Slider
            HStack {
                Image(systemName: "speaker.fill")
                    .foregroundStyle(.secondary)
                    .font(.caption)
                Slider(value: $recorder.threshold, in: 0.05...0.8)
                    .tint(.orange)
                Image(systemName: "speaker.wave.3.fill")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }

            Text("Sensitivity Threshold: \(Int(recorder.threshold * 100))%")
                .font(.caption2)
                .foregroundStyle(AppColors.secondaryInk)
        }
        .padding(.horizontal, 30)
    }

    private var classicRecordControl: some View { classicRecordControl(diameter: 80) }

    private func classicRecordControl(diameter: CGFloat, narrow: Bool = false) -> some View {
        VStack(spacing: 12) {
            if narrow { classicRecordText(narrow: true) }

            // Record Button
            Button(action: toggleRecording) {
                ZStack {
                    Circle()
                        .fill(recorder.isSessionActive ? Color.red : Color.red.opacity(0.8))
                        .frame(width: diameter, height: diameter)

                    if recorder.isSessionActive {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.white)
                            .frame(width: diameter * 0.375, height: diameter * 0.375)
                    } else {
                        Circle()
                            .fill(Color.white)
                            .frame(width: diameter * 0.375, height: diameter * 0.375)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(recorder.isSessionActive ? "Stop" : "Record")
            .disabled(transcriptionService.isTranscribing)

            if !narrow { classicRecordText(narrow: false) }
        }
    }

    private func classicRecordText(narrow: Bool) -> some View {
        Text(transcribingLine ?? (recorder.isSessionActive ? "Tap to Stop" : "Tap to Record"))
            .font(narrow ? .caption2 : .caption)
            .fontWeight(transcribingLine == nil ? .regular : .semibold)
            .multilineTextAlignment(.center)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : (narrow ? 2 : 1))
            .foregroundStyle(transcribingLine == nil ? AppColors.secondaryInk : AppColors.accessibleRed)
            .frame(minHeight: narrow ? 30 : nil)
            .overlay(alignment: .bottom) { transcribingBar }
    }

    // MARK: - Results View

    /// Share Text and Share Audio as one matched pair: same style, shape, size, one line each.
    // REM  TK.018, locked 2026 DEC 17: Apple's ShareLink wherever what is shared is known when the button is drawn — the
    // REM  text, or a document's one recording. The UIActivityViewController wrapper stays only behind "Share which
    // REM  recording?", where the file is chosen at tap time.
    @ViewBuilder
    private var shareButtons: some View {
        ShareLink(item: documentParagraphs.joined(separator: "\n\n")) {
            Label("Share Text", systemImage: "doc.text")
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(AccessibleCapsuleButtonStyle(foreground: AppColors.accessibleBlue))
        .accessibilityLabel("Share text")

        // REM  B-031.4: a text shared into the app is a saved document with no recordings. Share Audio is
        // REM  left off for it rather than offered with nothing (or another document's audio) behind it.
        if !(currentDocument != nil && documentAudio.isEmpty) {
            // REM  TK.009 (2), locked 2026 DEC 17: Share Audio says how many files it sends, and with more than one take
            // REM  asks which — one take, or all of them. Build 62 sent the same 21:10 file twice with no hint of either.
            Group {
                if shareableAudio.count == 1, let url = shareableAudio.first {
                    ShareLink(item: url) { shareAudioLabel }
                } else {
                    Button(action: shareAudio) { shareAudioLabel }
                }
            }
            // REM  Amber 01.001 + TK.022: matched capsule pair with accessible Light Mode surface over the watermark.
            .buttonStyle(AccessibleCapsuleButtonStyle(foreground: AppColors.accessibleBlue))
            .accessibilityLabel(shareableAudio.count > 1 ? "Share audio, \(shareableAudio.count) recordings" : "Share audio, 1 recording")
        }
    }

    private var shareAudioLabel: some View {
        Label(shareableAudio.count > 1 ? "Share Audio (\(shareableAudio.count))" : "Share Audio", systemImage: "waveform")
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }

    // REM  TK.011, locked 2026 DEC 17: the opened transcript carries its own labeled actions — Share (above), Copy,
    // REM  Re-transcribe and Delete — so the Recordings list needs no ⋯ menu at all.
    @ViewBuilder
    private var documentActions: some View {
        Button(action: copyText) {
            Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(AccessibleCapsuleButtonStyle(foreground: AppColors.accessibleBlue))
        .disabled(documentParagraphs.isEmpty)
        .accessibilityLabel(copied ? "Copied" : "Copy text")

        if !shareableAudio.isEmpty {
            Button(action: retranscribe) {
                Label("Re-transcribe", systemImage: "arrow.clockwise")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(AccessibleCapsuleButtonStyle(foreground: AppColors.accessibleBlue))
            .disabled(queueRunning || recorder.isSessionActive)
        }

        if currentDocument != nil {
            Button(role: .destructive) { confirmingDeleteDocument = true } label: {
                Label("Delete", systemImage: "trash")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(AccessibleCapsuleButtonStyle(foreground: AppColors.accessibleRed))
            .disabled(queueRunning)
        }
    }

    private func copyText() {
        UIPasteboard.general.string = documentParagraphs.joined(separator: "\n\n")
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }

    /// One recording: transcribed again in place. More than one: asks which, like Share Audio.
    private func retranscribe() {
        let audio = shareableAudio
        if audio.count > 1 {
            choosingRetranscribe = true
        } else if let url = audio.first {
            transcribeEarlier(url)
        }
    }

    private func deleteCurrentDocument() {
        transcriptPlayer.stop()
        isEditingTranscript = false
        isTranscriptEditorFocused = false
        if let document = currentDocument { TranscriptStore.delete(document) }
        startNewRecording()
        refreshCounts()
    }

    /// The open document's recordings, each once, in the order they were made (TK.007: no file twice).
    private var shareableAudio: [URL] {
        var seen = Set<String>()
        let audio = documentAudio.isEmpty ? (lastRecordingURL.map { [$0] } ?? []) : documentAudio
        return audio.filter { seen.insert($0.lastPathComponent).inserted && FileManager.default.fileExists(atPath: $0.path) }
    }

    private var shareAudioTitle: String { "Share which recording?" }

    private func shareAudio() {
        let audio = shareableAudio
        if audio.count > 1 {
            choosingAudio = true
        } else if !audio.isEmpty {
            sharePayload = SharePayload(items: audio)
        }
    }

    /// "Recording 2 · 11:39 AM" — the take's number in the document and when it started.
    private func takeTitle(_ url: URL, number: Int) -> String {
        guard let start = Take.startDate(of: url.lastPathComponent) else { return "Recording \(number)" }
        return "Recording \(number) · " + start.formatted(date: .omitted, time: .shortened)
    }

    private var activePlaybackURL: URL? {
        let audio = shareableAudio
        guard !audio.isEmpty else { return nil }
        let safeIndex = min(max(selectedTakeIndex, 0), audio.count - 1)
        return audio[safeIndex]
    }

    private func formatPlaybackTime(_ time: TimeInterval) -> String {
        let total = max(0, Int(time.rounded(.down)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }

    @ViewBuilder
    private var transcriptEditControls: some View {
        if let doc = currentDocument {
            Button {
                renameDraft = doc.name
                showingRenameAlert = true
            } label: {
                Label("Rename", systemImage: "pencil")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(AccessibleCapsuleButtonStyle(foreground: AppColors.accessibleBlue))
            .accessibilityLabel("Rename document")
            .disabled(queueRunning)
        }

        Button {
            isEditingTranscript.toggle()
            isTranscriptEditorFocused = isEditingTranscript
        } label: {
            Label(isEditingTranscript ? "Done" : "Edit",
                  systemImage: isEditingTranscript ? "checkmark" : "square.and.pencil")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(AccessibleCapsuleButtonStyle(foreground: AppColors.accessibleBlue))
        .accessibilityLabel(isEditingTranscript ? "Done editing transcript" : "Edit transcript")
    }

    @ViewBuilder
    private var transcriptPlaybackCard: some View {
        let audio = shareableAudio
        if !audio.isEmpty, let url = activePlaybackURL {
            let safeIndex = min(max(selectedTakeIndex, 0), audio.count - 1)
            let isPlayingThis = transcriptPlayer.activeURL == url && transcriptPlayer.isPlaying
            let current = transcriptPlayer.activeURL == url ? transcriptPlayer.currentTime : 0
            let total = transcriptPlayer.activeURL == url ? transcriptPlayer.duration : 0

            VStack(alignment: .leading, spacing: 10) {
                if audio.count > 1 {
                    HStack(spacing: 8) {
                        Button {
                            selectedTakeIndex = max(0, safeIndex - 1)
                            transcriptPlayer.stop()
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.body.weight(.semibold))
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.bordered)
                        .tint(AppColors.accessibleBlue)
                        .disabled(safeIndex == 0)
                        .accessibilityLabel("Previous recording")

                        Text("Take \(safeIndex + 1) of \(audio.count)")
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .frame(maxWidth: .infinity)
                            .fixedSize(horizontal: false, vertical: true)

                        Button {
                            selectedTakeIndex = min(audio.count - 1, safeIndex + 1)
                            transcriptPlayer.stop()
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.body.weight(.semibold))
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.bordered)
                        .tint(AppColors.accessibleBlue)
                        .disabled(safeIndex >= audio.count - 1)
                        .accessibilityLabel("Next recording")
                    }
                }

                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 10) {
                        Button {
                            transcriptPlayer.togglePlayPause(url)
                        } label: {
                            Label(isPlayingThis ? "Pause" : "Play",
                                  systemImage: isPlayingThis ? "pause.fill" : "play.fill")
                                .font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AppColors.accessibleBlue)
                        .accessibilityLabel(isPlayingThis ? "Pause recording" : "Play recording")

                        Slider(
                            value: Binding(
                                get: { current },
                                set: { transcriptPlayer.seek(to: $0, url: url) }
                            ),
                            in: 0...max(total, 0.01)
                        )
                        .tint(AppColors.accessibleBlue)
                        .accessibilityLabel("Playback position")
                        .accessibilityValue("\(formatPlaybackTime(current)) of \(formatPlaybackTime(total))")

                        Text("\(formatPlaybackTime(current)) / \(formatPlaybackTime(total))")
                            .font(.footnote)
                            .monospacedDigit()
                            .foregroundStyle(AppColors.secondaryInk)
                    }
                } else {
                    HStack(spacing: 12) {
                        Button {
                            transcriptPlayer.togglePlayPause(url)
                        } label: {
                            Image(systemName: isPlayingThis ? "pause.fill" : "play.fill")
                                .font(.title3.weight(.semibold))
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AppColors.accessibleBlue)
                        .accessibilityLabel(isPlayingThis ? "Pause recording" : "Play recording")

                        VStack(spacing: 4) {
                            Slider(
                                value: Binding(
                                    get: { current },
                                    set: { transcriptPlayer.seek(to: $0, url: url) }
                                ),
                                in: 0...max(total, 0.01)
                            )
                            .tint(AppColors.accessibleBlue)
                            .accessibilityLabel("Playback position")
                            .accessibilityValue("\(formatPlaybackTime(current)) of \(formatPlaybackTime(total))")

                            HStack {
                                Text(formatPlaybackTime(current))
                                Spacer()
                                Text(formatPlaybackTime(total))
                            }
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(AppColors.secondaryInk)
                        }
                    }
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(AppColors.actionSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(AppColors.actionBorder, lineWidth: 1)
                    )
            )
            .task(id: url) {
                transcriptPlayer.load(url)
            }
        }
    }

    private var resultsView: some View {
        VStack(spacing: 16) {
            // REM  EDITABLE, AND SWIPE BETWEEN DOCUMENTS — his ask 2026-10-27: "can it have swipe left and right between
            // REM  open transcripts? are transcripts editable incase the stt mis heard the speaker". The text is edited in
            // REM  place and saved as typed; a blank line splits paragraphs. Swipe left = older document, right = newer,
            // REM  in the order they were made (editing would reorder a list sorted by last change). Not while a take is
            // REM  still transcribing into this one.
            VStack(alignment: .leading, spacing: 10) {
                // REM  TK.024, locked 2026 DEC 17: let the document title stack above "1 of 1" instead of clipping.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(currentDocument?.name ?? "Transcription")
                            .font(.title3.weight(.semibold))
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 8)
                        if let place = documentPlace {
                            Text("\(place.index + 1) of \(place.count)")
                                .font(.body)
                                .monospacedDigit()
                                .foregroundStyle(AppColors.secondaryInk)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(currentDocument?.name ?? "Transcription")
                            .font(.title3.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        if let place = documentPlace {
                            Text("\(place.index + 1) of \(place.count)")
                                .font(.body)
                                .monospacedDigit()
                                .foregroundStyle(AppColors.secondaryInk)
                        }
                    }
                }

                // TK.028: Rename document and Edit/Done transcript toggle.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { transcriptEditControls }
                    VStack(spacing: 10) { transcriptEditControls }
                }

                // TK.027: Inline audio playback bar for the document's audio take(s).
                transcriptPlaybackCard

                // TK.028: Readable card in view mode; accessible TextEditor in edit mode.
                Group {
                    if isEditingTranscript {
                        TextEditor(text: $editText)
                            .focused($isTranscriptEditorFocused)
                            .font(.body)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 160, maxHeight: 320)
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(AppColors.actionSurface)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .stroke(AppColors.accessibleBlue, lineWidth: 1.5)
                                    )
                            )
                            .accessibilityLabel("Transcript text")
                    } else {
                        Text(editText.isEmpty ? "No transcript text yet." : editText)
                            .font(.body)
                            .foregroundStyle(editText.isEmpty ? AppColors.secondaryInk : .primary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(AppColors.actionSurface)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .stroke(AppColors.actionBorder, lineWidth: 1)
                                    )
                            )
                    }
                }
                .onChange(of: editText) { applyEdit() }
                .onChange(of: documentParagraphs, initial: true) {
                    // Only a change from elsewhere (a new take, a swipe) rewrites the editor — never the typing itself,
                    // or a fresh blank line for a new paragraph would vanish as it is typed.
                    if Self.paragraphs(of: editText) != documentParagraphs {
                        editText = documentParagraphs.joined(separator: "\n\n")
                    }
                }
            }
            .padding(.horizontal)
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 40).onEnded { drag in
                    guard !isEditingTranscript else { return }
                    guard abs(drag.translation.width) > abs(drag.translation.height) * 2 else { return }
                    swipeDocument(drag.translation.width < 0 ? 1 : -1)
                }
            )

            // REM  LAYOUT FIX — his screenshot 2026-11-27 17:29 (iPhone), relayed by Grok 17:31: Share Audio came out a
            // REM  circle with its label broken "Shar / e / Au- / dio", taller than Share Text, and all four buttons the
            // REM  same weight. Now: the Share pair is one matched set (same style, same width, one line each) that
            // REM  stacks instead of wrapping at large text sizes; Record Next Paragraph is the only prominent button;
            // REM  New Document is the quiet one. Words never break mid-word.
            // TK.008: a transcript far shorter than its recording says so here, next to the text it is about.
            if let warning = transcriptionService.warningMessage {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .padding(.horizontal)
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { shareButtons }
                VStack(spacing: 12) { shareButtons }
            }
            .padding(.horizontal)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { documentActions }
                VStack(spacing: 12) { documentActions }
            }
            .padding(.horizontal)

            // New recording button — the main action, so the only prominent one.
            Button {
                transcriptPlayer.stop()
                isEditingTranscript = false
                isTranscriptEditorFocused = false
                showingResults = false
            } label: {
                Label("Record Next Paragraph", systemImage: "mic.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .tint(AppColors.accessibleRed)
            .accessibilityLabel("Record next paragraph")
            .padding(.horizontal)

            Button(action: startNewRecording) {
                Label("New Document", systemImage: "doc.badge.plus")
                    .frame(maxWidth: .infinity)
            }
            // REM  Amber 01.001 + TK.022: quieter bottom capsule with accessible Light Mode contrast over the watermark.
            .buttonStyle(AccessibleCapsuleButtonStyle(foreground: .primary))
            .accessibilityLabel("New document")
            .padding(.horizontal)
            .disabled(queueRunning)
        }
    }

    // MARK: - Helpers

    private var levelColor: Color {
        // Red when above threshold (capturing), green when below (not capturing)
        if recorder.currentLevel >= recorder.threshold {
            return .red  // Above threshold - capturing
        } else {
            return .green  // Below threshold - not capturing
        }
    }

    private func toggleRecording() {
        if recorder.isSessionActive {
            if let url = recorder.stopRecording() {
                print("Recording saved to: \(url)")
                print("Captured \(recorder.capturedDuration)s of \(recorder.sessionDuration)s session")
                enqueue(url)
            } else {
                print("No audio captured")
                recorder.startMonitoring()
            }
        } else {
            showingResults = false
            recorder.startRecording()
        }
    }

    private func startNewRecording() {
        transcriptPlayer.stop()
        selectedTakeIndex = 0
        isEditingTranscript = false
        isTranscriptEditorFocused = false
        showingResults = false
        documentParagraphs = []
        documentAudio = []
        currentDocument = nil
        transcriptionService.transcription = ""
        transcriptionService.errorMessage = nil
        recorder.startMonitoring()
    }

    private func formatDuration(_ duration: TimeInterval) -> String {
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        let tenths = Int((duration.truncatingRemainder(dividingBy: 1)) * 10)
        return String(format: "%02d:%02d.%d", minutes, seconds, tenths)
    }
}

/// What one share sheet sends.
struct SharePayload: Identifiable {
    let id = UUID()
    let items: [Any]
}

#Preview {
    ContentView()
}

// REM  TK.016, locked 2026 DEC 17: one line, shrunk a little, at the standard and larger text sizes so the 16e does not
// REM  scroll; at the accessibility sizes the label wraps instead of shrinking against the size he chose.
private struct OneLineUnlessAccessibility: ViewModifier {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        content
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            .minimumScaleFactor(dynamicTypeSize.isAccessibilitySize ? 1 : 0.8)
    }
}

extension View {
    func oneLineUnlessAccessibility() -> some View { modifier(OneLineUnlessAccessibility()) }
}


/// High-contrast adaptive palette passing WCAG 4.5:1 in both Light Mode and Dark Mode (TK.022).
enum AppColors {
    static let secondaryInk = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.72, green: 0.72, blue: 0.75, alpha: 1.0)
            : UIColor(red: 0.28, green: 0.28, blue: 0.31, alpha: 1.0)
    })

    static let transcribedGreen = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.25, green: 0.85, blue: 0.42, alpha: 1.0)
            : UIColor(red: 0.08, green: 0.42, blue: 0.19, alpha: 1.0)
    })

    static let audioOnlyOrange = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1.0, green: 0.65, blue: 0.20, alpha: 1.0)
            : UIColor(red: 0.64, green: 0.28, blue: 0.0, alpha: 1.0)
    })

    static let accessibleBlue = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.40, green: 0.70, blue: 1.0, alpha: 1.0)
            : UIColor(red: 0.0, green: 0.34, blue: 0.78, alpha: 1.0)
    })

    static let accessibleRed = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1.0, green: 0.42, blue: 0.40, alpha: 1.0)
            : UIColor(red: 0.75, green: 0.08, blue: 0.10, alpha: 1.0)
    })

    static let actionSurface = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.secondarySystemBackground
            : UIColor.white
    })

    static let actionBorder = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 1.0, alpha: 0.16)
            : UIColor(white: 0.0, alpha: 0.14)
    })
}

/// Capsule button surface that maintains >= 4.5:1 contrast over the hero watermark (TK.022).
struct AccessibleCapsuleButtonStyle: ButtonStyle {
    let foreground: Color
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .foregroundStyle(isEnabled ? foreground : AppColors.secondaryInk)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .background(AppColors.actionSurface, in: Capsule())
            .overlay(Capsule().strokeBorder(AppColors.actionBorder, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.75 : 1.0)
    }
}
