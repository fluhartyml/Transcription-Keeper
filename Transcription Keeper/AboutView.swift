//
//  AboutView.swift
//  Transcription Keeper
//
//  Created by Michael Fluharty on 4/6/26.
//

import SwiftUI
import MessageUI

struct AboutView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(TranscriptStore.syncToICloudKey) private var syncToICloud = false
    @AppStorage(TranscriptionService.serverFallbackKey) private var allowServerFallback = false
    @State private var showingFeedback = false
    @State private var storage = TranscriptStore.StorageSummary(recordingCount: 0, documentCount: 0, totalBytes: 0)

    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "v\(v) (\(b))"
    }

    private var formattedStorageSize: String {
        ByteCountFormatter.string(fromByteCount: storage.totalBytes, countStyle: .file)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        Image("KnightMicWaveform")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 60, height: 60)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Transcription Keeper")
                                .font(.headline)
                            Text(version)
                                .font(.body)
                                .foregroundStyle(AppColors.secondaryInk)

                            // The standard: version, build number, short SHA, build time —
                            // all four readable OUT LOUD off the device by someone who
                            // cannot see Xcode. That is the whole point of it existing.
                            if BuildStamp.isStamped {
                                Text("\(BuildStamp.commit) · \(BuildStamp.branch)")
                                    .font(.footnote.monospaced())
                                    .foregroundStyle(AppColors.secondaryInk)
                                Text(BuildStamp.built)
                                    .font(.footnote)
                                    .foregroundStyle(AppColors.secondaryInk)
                            } else {
                                Text("unstamped build")
                                    .font(.footnote)
                                    .foregroundStyle(AppColors.audioOnlyOrange)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("On-Device & Privacy") {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Audio & Transcripts Stay On Device", systemImage: "lock.shield")
                            .font(.body)
                        Text(syncToICloud
                             ? "Stored locally and mirrored to iCloud Drive › Transcription Keeper."
                             : "All recordings and transcripts stay on this device. Nothing is uploaded unless you turn on iCloud Drive sync in Recordings.")
                            .font(.footnote)
                            .foregroundStyle(AppColors.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 2)

                    VStack(alignment: .leading, spacing: 4) {
                        Label("On-Device Speech Recognition", systemImage: "waveform.badge.mic")
                            .font(.body)
                        Text(allowServerFallback
                             ? "Runs on device first; Apple server fallback is enabled in Recordings."
                             : "Transcription runs entirely on this device with no audio sent to Apple's servers.")
                            .font(.footnote)
                            .foregroundStyle(AppColors.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 2)
                }

                Section("Storage") {
                    LabeledContent {
                        Text("\(storage.recordingCount)")
                            .monospacedDigit()
                            .foregroundStyle(AppColors.secondaryInk)
                    } label: {
                        Label("Saved Recordings", systemImage: "waveform")
                    }

                    LabeledContent {
                        Text("\(storage.documentCount)")
                            .monospacedDigit()
                            .foregroundStyle(AppColors.secondaryInk)
                    } label: {
                        Label("Transcript Documents", systemImage: "doc.text")
                    }

                    LabeledContent {
                        Text(formattedStorageSize)
                            .monospacedDigit()
                            .foregroundStyle(AppColors.secondaryInk)
                    } label: {
                        Label("Disk Space Used", systemImage: "internaldrive")
                    }
                }

                Section("Credits") {
                    Label("Michael Lee Fluharty", systemImage: "person.fill")
                        .font(.body)
                    Label("Engineered with Claude and Grok", systemImage: "cpu")
                        .font(.body)
                        .foregroundStyle(AppColors.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Section {
                    Button {
                        showingFeedback = true
                    } label: {
                        Label("Send Feedback", systemImage: "envelope.fill")
                            .font(.body)
                    }
                }
            }
            .navigationTitle("About")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .font(.body)
                }
            }
            .tint(AppColors.accessibleBlue)
            .onAppear {
                storage = TranscriptStore.storageSummary()
            }
            .sheet(isPresented: $showingFeedback) {
                FeedbackView(appName: "Transcription Keeper")
                    .adaptiveFormSheet()
            }
        }
    }
}

extension View {
    /// Presents form-style sheets at a natural, balanced size on wide screens (unfolded iPhone Duo, iPad)
    /// and with clean detents on compact screens, while preserving the iOS 17.0 deployment floor.
    @ViewBuilder
    func adaptiveFormSheet() -> some View {
        if #available(iOS 18.0, *) {
            self
                .presentationSizing(.form)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        } else {
            self
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }
}
