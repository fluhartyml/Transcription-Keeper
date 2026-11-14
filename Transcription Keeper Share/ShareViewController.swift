//
//  ShareViewController.swift
//  Transcription Keeper Share
//
// REM  B-031.4, locked by him 2026-11-09: "yes add share to transcription keeper too." Until now the app only shared
// REM  OUT (ShareSheet.swift). This is the way IN: choose Transcription Keeper in any Share sheet and the text — a Siri
// REM  Recap summary of a meeting, a Live Rewind snippet, any text — is saved next to the recordings, as its own saved
// REM  document. You see the text and its name before it is saved; Save keeps it, Cancel leaves nothing behind.

import SwiftUI
import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
    private let model = ShareModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        model.finish = { [weak self] saved in
            guard let context = self?.extensionContext else { return }
            if saved {
                context.completeRequest(returningItems: nil)
            } else {
                context.cancelRequest(withError: CocoaError(.userCancelled))
            }
        }
        let host = UIHostingController(rootView: ShareView(model: model))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)

        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        Task { await model.load(from: items) }
    }
}

@Observable
final class ShareModel {
    enum Stage { case loading, ready, empty }
    var stage: Stage = .loading
    var text = ""
    var failed = false
    let received = Date.now
    var finish: (Bool) -> Void = { _ in }

    var name: String { SharedInbox.name(for: text, at: received) }

    /// Every piece of text in what was shared, in order. Plain text first; a text file is read; a link is kept as its address.
    func load(from items: [NSExtensionItem]) async {
        var pieces: [String] = []
        for item in items {
            var found = false
            for provider in item.attachments ?? [] {
                if let piece = await Self.text(from: provider), !piece.isEmpty {
                    pieces.append(piece)
                    found = true
                }
            }
            if !found, let content = item.attributedContentText?.string, !content.isEmpty {
                pieces.append(content)
            }
        }
        text = pieces.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        stage = text.isEmpty ? .empty : .ready
    }

    private static func text(from provider: NSItemProvider) async -> String? {
        for type in [UTType.plainText, .text, .url] where provider.hasItemConformingToTypeIdentifier(type.identifier) {
            guard let item = try? await provider.loadItem(forTypeIdentifier: type.identifier) else { continue }
            switch item {
            case let string as String: return string
            case let attributed as NSAttributedString: return attributed.string
            case let data as Data: if let string = String(data: data, encoding: .utf8) { return string }
            case let url as URL:
                if url.isFileURL { if let string = try? String(contentsOf: url, encoding: .utf8) { return string } }
                else { return url.absoluteString }
            default: break
            }
        }
        return nil
    }

    func save() {
        do {
            try SharedInbox.drop(text, at: received)
            finish(true)
        } catch {
            failed = true
        }
    }
}

struct ShareView: View {
    let model: ShareModel

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch model.stage {
                    case .loading:
                        ProgressView().frame(maxWidth: .infinity)
                    case .empty:
                        Text("There is no text here to save.")
                            .font(.system(size: 18))
                    case .ready:
                        Text(model.name)
                            .font(.system(size: 20, weight: .semibold))
                        Text("Saves with your recordings, under Saved.")
                            .font(.system(size: 18))
                            .foregroundStyle(.secondary)
                        if model.failed {
                            Text("This text could not be saved. Try again.")
                                .font(.system(size: 18))
                                .foregroundStyle(.red)
                        }
                        Text(model.text)
                            .font(.system(size: 18))
                            .textSelection(.enabled)
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("Transcription Keeper")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { model.finish(false) }
                        .font(.system(size: 18))
                }
                if model.stage == .ready {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { model.save() }
                            .font(.system(size: 18, weight: .semibold))
                    }
                }
            }
        }
    }
}
