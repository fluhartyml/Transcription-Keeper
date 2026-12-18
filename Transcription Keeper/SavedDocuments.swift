//
//  SavedDocuments.swift
//  Transcription Keeper
//
//  Documents are saved as they are built, and deleted — with their recordings — after the time the user picks.
//
// REM  HIS ASK, 2026-10-27: "can you save them and have them expire after a user set time? 24 hrs a week or month?" ·
// REM  named by date and time, not an ID — "is it or can it be date and time stamped?" → "Transcript 2026-10-27 4:10 PM",
// REM  local time. A document's clock runs from its LAST change, so one still being added to does not expire mid-report.
// REM  Its recordings move out of the temporary folder (which iOS may empty) into Application Support/Recordings, so a
// REM  saved document keeps its audio until it expires. Earlier Recordings lists both places.

import Foundation

// The SavedDocument model itself lives in Transcription Keeper Shared/SharedText.swift, so the Share extension
// writes the same type (B-031.4). Only the part that needs the app's own folders stays here.
extension SavedDocument {
    var audioURLs: [URL] { audio.map { TranscriptStore.recordings.appendingPathComponent($0) } }
}

enum TranscriptStore {
    /// How long a document is kept after its last change, in days. 1, 7 or 30.
    static let lifetimeKey = "documentLifetimeDays"
    static let lifetimes: [(days: Int, label: String)] = [(1, "24 Hours"), (7, "1 Week"), (30, "1 Month")]

    private static var support: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }
    static var recordings: URL { folder("Recordings") }
    private static var documents: URL { folder("Transcripts") }

    private static func folder(_ name: String) -> URL {
        let url = support.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// "Transcript 2026-10-27 4:10 PM" — local time, unique (a second document in the same minute gets its seconds).
    static func newName(at date: Date = .now) -> String {
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        var name = "Transcript " + day.string(from: date) + " " + date.formatted(date: .omitted, time: .shortened)
        if FileManager.default.fileExists(atPath: file(name).path) {
            name += " " + date.formatted(.dateTime.second(.twoDigits)) + "s"
        }
        return name
    }

    private static func file(_ name: String) -> URL { documents.appendingPathComponent(name + ".json") }

    /// Moves a take out of the temporary folder so it lives as long as its document.
    static func keep(_ url: URL) -> URL {
        let target = recordings.appendingPathComponent(url.lastPathComponent)
        guard url.deletingLastPathComponent().standardizedFileURL != recordings.standardizedFileURL else { return url }
        do { try FileManager.default.moveItem(at: url, to: target); return target } catch { return url }
    }

    @discardableResult
    static func save(_ document: SavedDocument) -> Bool {
        guard let data = try? JSONEncoder().encode(document) else { return false }
        return (try? data.write(to: file(document.name), options: .atomic)) != nil
    }

    // REM  B-031.4: "yes add share to transcription keeper too." Texts shared into the app wait in the App Group Inbox
    // REM  (SharedText.swift). Each becomes a saved document here, beside the recordings' transcripts; its Inbox copy is
    // REM  removed only once the saved copy is written, so nothing shared is lost. A name already taken gets " 2", " 3".
    /// Moves every received text into the saved documents. Returns how many arrived.
    @discardableResult
    static func receiveShared() -> Int {
        var arrived = 0
        for (inboxFile, received) in SharedInbox.waiting() {
            var document = received
            var number = 2
            while FileManager.default.fileExists(atPath: file(document.name).path) {
                document.name = received.name + " \(number)"
                number += 1
            }
            guard save(document) else { continue }
            try? FileManager.default.removeItem(at: inboxFile)
            arrived += 1
        }
        return arrived
    }

    struct StorageSummary {
        let recordingCount: Int
        let documentCount: Int
        let totalBytes: Int64
    }

    /// Live count of recordings, documents, and total disk space used on this device.
    static func storageSummary() -> StorageSummary {
        let fm = FileManager.default
        let takes = Take.all()
        let docs = all()
        var bytes: Int64 = 0
        var seen = Set<URL>()
        for take in takes {
            let url = take.url.standardizedFileURL
            if seen.insert(url).inserted,
               let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                bytes += Int64(size)
            }
        }
        let docFiles = (try? fm.contentsOfDirectory(at: documents, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        for url in docFiles where url.pathExtension == "json" {
            if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                bytes += Int64(size)
            }
        }
        return StorageSummary(recordingCount: takes.count, documentCount: docs.count, totalBytes: bytes)
    }

    static func all() -> [SavedDocument] {
        let files = (try? FileManager.default.contentsOfDirectory(at: documents, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(SavedDocument.self, from: Data(contentsOf: $0)) }
            .sorted { $0.changed > $1.changed }
    }

    /// Cleans a user-typed document title so it is always a safe filename.
    static func sanitizeName(_ raw: String) -> String {
        var cleaned = raw
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // REM  TK.028, locked 2026 DEC 17: rename a saved document cleanly on disk so RecordingsView and iCloud stay in sync.
    @discardableResult
    static func rename(_ document: SavedDocument, to rawName: String) -> SavedDocument? {
        let base = sanitizeName(rawName)
        guard !base.isEmpty else { return nil }
        if base == document.name { return document }

        var candidate = base
        var number = 2
        while FileManager.default.fileExists(atPath: file(candidate).path) {
            candidate = "\(base) \(number)"
            number += 1
        }

        var updated = document
        updated.name = candidate
        updated.changed = .now
        guard save(updated) else { return nil }
        try? FileManager.default.removeItem(at: file(document.name))
        mirrorToICloud(updated)
        return updated
    }

    static func delete(_ document: SavedDocument) {
        for url in document.audioURLs { try? FileManager.default.removeItem(at: url) }
        try? FileManager.default.removeItem(at: file(document.name))
    }

    /// Deletes every document — and its recordings — whose time is up. Run at launch and when the list opens.
    static func purgeExpired() {
        let stored = UserDefaults.standard.integer(forKey: lifetimeKey)
        let days = stored == 0 ? 7 : stored
        let cutoff = Date.now.addingTimeInterval(-Double(days) * 86_400)
        for document in all() where document.changed < cutoff { delete(document) }
    }

    static func expires(_ document: SavedDocument, days: Int) -> Date {
        document.changed.addingTimeInterval(Double(days) * 86_400)
    }

    /// The saved document a take belongs to, if any.
    static func document(containing fileName: String) -> SavedDocument? {
        all().first { $0.audio.contains(fileName) }
    }

    // REM  TK.007, locked 2026 DEC 17: build 62 listed one 21:10 take twice in "Transcript 2026-12-16 12:00" with two
    // REM  identical paragraphs — Transcribe on an Earlier row appended the same take to its own document again. The
    // REM  enqueue fix stops new copies; this removes the ones already saved, once, when the app opens.
    /// Removes a take listed twice in one document, and the repeated paragraph that came with it.
    static func repairDuplicates() {
        for var document in all() {
            var seen = Set<String>()
            let audio = document.audio.filter { seen.insert($0).inserted }
            guard audio.count != document.audio.count else { continue }
            var kept = Set<String>()
            document.paragraphs = document.paragraphs.filter { kept.insert($0).inserted }
            document.audio = audio
            save(document)
        }
    }

    /// Mirrors a document's text and recordings into its own folder in the app's iCloud Drive folder — only when
    /// "Sync to iCloud Drive" is on.
    static func mirrorAllToICloud() {
        for document in all() { mirrorToICloud(document) }
    }

    /// Privacy (Michael, 2026-12-17 1:45 PM): nothing is written to iCloud Drive unless "Sync to iCloud Drive" is on.
    static let syncToICloudKey = "syncToICloudDrive"

    static func mirrorToICloud(_ document: SavedDocument) {
        guard UserDefaults.standard.bool(forKey: syncToICloudKey) else { return }
        let urls = document.audioURLs
        let name = document.name
        let text = document.text
        Task.detached(priority: .utility) {
            ICloudFolder.mirror(name: name, text: text, audio: urls)
        }
    }
}

// MARK: - TK.006: Transcription Keeper's own iCloud Drive folder

// REM  TK.006, locked 2026 DEC 17: "Add the exclusive iCloud Drive container folder (NSUbiquitousContainers + iCloud
// REM  Documents entitlement, matching your other NightGard apps) as the default save/export location." Exports used to
// REM  land loose in the iCloud Drive root. Now every saved document is kept, as it is built, in iCloud Drive ›
// REM  Transcription Keeper › <document name> — its text as a .txt and its recordings beside it — the way Image Producer
// REM  keeps its files in its own iCloud Drive folder. Share still offers every other destination.
enum ICloudFolder {
    nonisolated static let container = "iCloud.com.NightGard.Transcription-Keeper"

    /// iCloud Drive › Transcription Keeper. Nil when iCloud Drive is off or signed out. Call off the main thread.
    nonisolated static var documents: URL? {
        guard let root = FileManager.default.url(forUbiquityContainerIdentifier: container) else { return nil }
        let url = root.appendingPathComponent("Documents", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Writes the document's text and copies any recording not already there. Quiet when iCloud is unavailable:
    /// the local copy in the app is the record; this folder is where it can be found from Files and the Mac.
    nonisolated static func mirror(name: String, text: String, audio: [URL]) {
        guard let documents else { return }
        let folder = documents.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if !text.isEmpty {
            try? text.write(to: folder.appendingPathComponent(name + ".txt"), atomically: true, encoding: .utf8)
        }
        for url in audio where FileManager.default.fileExists(atPath: url.path) {
            let target = folder.appendingPathComponent(url.lastPathComponent)
            if !FileManager.default.fileExists(atPath: target.path) {
                try? FileManager.default.copyItem(at: url, to: target)
            }
        }
    }
}

// MARK: - One take, as the Recordings list shows it

// REM  TK.003 + TK.009, locked 2026 DEC 17: "Your words: 'The saved and earlier transcripts aren't intuitive. I only made
// REM  one recording'". Saved (documents) and Earlier (audio files) counted the same take twice. Now there is one list of
// REM  takes, each saying which document it is in and whether it was Transcribed or is Audio Only.
struct Take: Identifiable, Hashable {
    let url: URL
    /// When the take started — read from its file name, which is stamped at Record.
    let started: Date?
    /// When the file was finished.
    let finished: Date?
    let documentName: String?
    let transcript: String?
    var id: URL { url }
    var fileName: String { url.lastPathComponent }
    var isTranscribed: Bool { transcript != nil }

    /// "TranscriptionKeeper-2026-12-16T17:39:34Z.m4a" → that instant.
    static func startDate(of fileName: String) -> Date? {
        let stamp = fileName.replacingOccurrences(of: "TranscriptionKeeper-", with: "")
            .replacingOccurrences(of: ".m4a", with: "")
        return ISO8601DateFormatter().date(from: stamp)
    }

    /// What one take said inside its document. New documents keep it per take; for ones saved by earlier builds it is
    /// read by position when there is exactly one paragraph per take.
    static func transcript(of fileName: String, in document: SavedDocument) -> String? {
        if let text = document.takeText?[fileName] { return text }
        guard let index = document.audio.firstIndex(of: fileName) else { return nil }
        if document.audio.count == 1 { return document.paragraphs.isEmpty ? nil : document.text }
        return document.paragraphs.count == document.audio.count ? document.paragraphs[index] : nil
    }

    /// Every take on this iPhone, newest first: the ones kept with a document, then any still in the temporary
    /// folder that never joined one (a take that was never transcribed).
    static func all() -> [Take] {
        let fm = FileManager.default
        func finished(_ url: URL) -> Date? {
            (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
        }
        var takes: [Take] = []
        var known = Set<String>()
        for document in TranscriptStore.all() {
            for url in document.audioURLs where fm.fileExists(atPath: url.path) && known.insert(url.lastPathComponent).inserted {
                takes.append(Take(url: url, started: startDate(of: url.lastPathComponent), finished: finished(url),
                                  documentName: document.name, transcript: transcript(of: url.lastPathComponent, in: document)))
            }
        }
        let loose = [fm.temporaryDirectory, TranscriptStore.recordings].flatMap {
            (try? fm.contentsOfDirectory(at: $0, includingPropertiesForKeys: [.creationDateKey])) ?? []
        }
        for url in loose where url.lastPathComponent.hasPrefix("TranscriptionKeeper-") && url.pathExtension == "m4a"
            && known.insert(url.lastPathComponent).inserted {
            takes.append(Take(url: url, started: startDate(of: url.lastPathComponent), finished: finished(url),
                              documentName: nil, transcript: nil))
        }
        return takes.sorted { ($0.started ?? $0.finished ?? .distantPast) > ($1.started ?? $1.finished ?? .distantPast) }
    }

    /// Removes the take's audio from this iPhone and from its document's list. Its words stay in the document.
    static func delete(_ take: Take) {
        try? FileManager.default.removeItem(at: take.url)
        if var document = TranscriptStore.document(containing: take.fileName) {
            document.audio.removeAll { $0 == take.fileName }
            document.takeText?[take.fileName] = nil
            document.changed = .now
            TranscriptStore.save(document)
        }
    }
}
