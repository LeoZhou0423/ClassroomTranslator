import Foundation
import SwiftData

@Model
final class TranscriptRecord {
    var id: UUID
    var date: Date
    var title: String
    var segmentsData: Data
    var duration: TimeInterval
    var course: Course?

    // Older installations keep the original bytes until an explicit migration succeeds.
    var trashedAt: Date?
    var unfinished: Bool = false
    var sourceLocale: String?
    var targetLocale: String?
    var audioEnabled: Bool = false
    @Relationship(deleteRule: .cascade, inverse: \CaptionEntry.record)
    var entries: [CaptionEntry] = []

    var damaged: Bool {
        !segmentsData.isEmpty && (try? JSONDecoder().decode([TranscriptSegment].self, from: segmentsData)) == nil
    }
    var segments: [TranscriptSegment] {
        if !entries.isEmpty { return entries.sorted { $0.position < $1.position }.map(\.value) }
        return (try? JSONDecoder().decode([TranscriptSegment].self, from: segmentsData)) ?? []
    }
    func migrateLegacy() throws {
        guard entries.isEmpty, !segmentsData.isEmpty else { return }
        let old = try JSONDecoder().decode([TranscriptSegment].self, from: segmentsData)
        entries = old.enumerated().map { CaptionEntry($0.element, position: $0.offset) }
        segmentsData = Data()
    }

    init(date: Date = Date(), title: String = "", segments: [TranscriptSegment] = [], duration: TimeInterval = 0) {
        self.id = UUID()
        self.date = date
        self.title = title
        self.segmentsData = Data()
        self.entries = segments.enumerated().map { CaptionEntry($0.element, position: $0.offset) }
        self.duration = duration
    }

    var fullTranscript: String {
        segments.map { $0.original }.joined(separator: " ")
    }

    var fullTranslation: String {
        segments.map { $0.translated }.joined(separator: " ")
    }

    var bilingualTranscript: String {
        segments.map { segment in
            (segment.starred == true ? "★ " : "") + (segment.isFinal ? "" : "[待核对] ") + segment.original + "\n" + (segment.translated.isEmpty ? "[未翻译]" : segment.translated) + (segment.note.map { "\n" + $0 } ?? "")
        }.joined(separator: "\n\n")
    }
}

struct TranscriptSegment: Codable, Identifiable, Sendable {
    let id: UUID
    let original: String
    var translated: String
    let timestamp: Date
    var isFinal: Bool
    var offset: Double?
    var clip: UUID?
    var starred: Bool?
    var note: String?

    init(id: UUID = UUID(), original: String, translated: String = "", timestamp: Date = Date(), isFinal: Bool = true) {
        self.id = id
        self.original = original
        self.translated = translated
        self.timestamp = timestamp
        self.isFinal = isFinal
    }
}


@Model
final class CaptionEntry {
    var id: UUID
    var position: Int
    var original: String
    var translated: String
    var timestamp: Date
    var isFinal: Bool
    var offset: Double?
    var clip: UUID?
    var starred: Bool
    var note: String?
    var record: TranscriptRecord?

    init(_ segment: TranscriptSegment, position: Int) {
        id = segment.id
        self.position = position
        original = segment.original
        translated = segment.translated
        timestamp = segment.timestamp
        isFinal = segment.isFinal
        offset = segment.offset
        clip = segment.clip
        starred = segment.starred ?? false
        note = segment.note
    }

    var value: TranscriptSegment {
        var segment = TranscriptSegment(id: id, original: original, translated: translated, timestamp: timestamp, isFinal: isFinal)
        segment.offset = offset
        segment.clip = clip
        segment.starred = starred
        segment.note = note
        return segment
    }
}
