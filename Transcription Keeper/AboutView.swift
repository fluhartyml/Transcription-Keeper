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
    @State private var showingFeedback = false

    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "v\(v) (\(b))"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Image("KnightMicWaveform")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 60, height: 60)
                            .cornerRadius(12)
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
                                // Not a blank — an answer. This binary predates stamping,
                                // which makes it older than any stamped build.
                                Text("unstamped build")
                                    .font(.footnote)
                                    .foregroundStyle(AppColors.audioOnlyOrange)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section {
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
            .sheet(isPresented: $showingFeedback) {
                FeedbackView(appName: "Transcription Keeper")
            }
        }
    }
}
