//
//  SharedText.swift
//  Transcription Keeper — compiled into the app AND the Share extension.
//
// REM  B-031.4, locked by him 2026-11-09: "yes add share to transcription keeper too." Shared text — a Siri Recap of a
// REM  meeting, a Live Rewind snippet, any text — lands next to the recordings. Recap is why the app exists: "so I can
// REM  transcribe meetings with people."
// REM  ONE MODEL, NO SECOND STORE. The extension cannot reach the app's own Application Support folder, so it writes the
// REM  received text as an ordinary SavedDocument into the App Group's Inbox. The app moves each one into its normal
// REM  Transcripts store (TranscriptStore.receiveShared) the next time it is opened, and deletes the Inbox copy only after
// REM  the move is on disk — so a shared text is never lost between the two. From then on it is a saved document like any
// REM  other: listed in Saved Documents, editable, expiring on the same clock.

import Foundation

struct SavedDocument: Codable, Identifiable, Hashable {
    var name: String
    var created: Date
    var changed: Date
    var paragraphs: [String]
    /// File names in TranscriptStore.recordings. Empty for a received text.
    var audio: [String]
    /// Each take's own transcript, keyed by its file name in `audio` — so a take transcribed again replaces its
    /// paragraph instead of adding a second copy (TK.007), and the Recordings list can show what each take said.
    /// Optional so documents saved by earlier builds (and the Share extension) still decode.
    var takeText: [String: String]? = nil
    var id: String { name }
    var text: String { paragraphs.joined(separator: "\n\n") }
}

enum SharedInbox {
    static let group = "group.com.NightGard.Transcription-Keeper"

    /// Where the Share extension leaves received texts for the app. Nil only if the App Group entitlement is missing.
    static var folder: URL? {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return nil }
        let url = container.appendingPathComponent("Inbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Paragraphs the same way the document screen splits them: a blank line starts a new one.
    static func paragraphs(of text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    // REM  Named "first line + date" so it reads like the recordings' "Transcript 2026-10-27 4:10 PM" names: e.g.
    // REM  "Budget review with the team 2026-11-13 4:10 PM". The first line is cut at a word, with no ellipsis.
    static func name(for text: String, at date: Date) -> String {
        let firstLine = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        var title = firstLine
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        while title.hasPrefix(".") { title.removeFirst() }
        if title.count > 40 {
            let cut = String(title.prefix(40))
            title = cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? cut
        }
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        let stamp = day.string(from: date) + " " + date.formatted(date: .omitted, time: .shortened)
        return title.isEmpty ? "Shared Text " + stamp : title + " " + stamp
    }

    /// Share extension side: leaves the text in the Inbox as a saved document. Throws if it could not be written.
    static func drop(_ text: String, at date: Date = .now) throws {
        guard let folder else { throw CocoaError(.fileNoSuchFile) }
        let document = SavedDocument(name: name(for: text, at: date), created: date, changed: date,
                                     paragraphs: paragraphs(of: text), audio: [])
        let data = try JSONEncoder().encode(document)
        try data.write(to: folder.appendingPathComponent(UUID().uuidString + ".json"), options: .atomic)
    }

    /// App side: every received text still waiting, oldest first, with the Inbox file it came from.
    static func waiting() -> [(file: URL, document: SavedDocument)] {
        guard let folder else { return [] }
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { file in
                guard let data = try? Data(contentsOf: file),
                      let document = try? JSONDecoder().decode(SavedDocument.self, from: data) else { return nil }
                return (file, document)
            }
            .sorted { $0.document.created < $1.document.created }
    }
}
