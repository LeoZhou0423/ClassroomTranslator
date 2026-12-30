import Foundation
import SwiftData
import SwiftUI

@MainActor @Observable
final class HistoryStore {
    private(set) var allCourses: [Course] = []
    private(set) var allRecords: [TranscriptRecord] = []
    var courses: [Course] { allCourses.filter { $0.trashedAt == nil } }
    var records: [TranscriptRecord] { allRecords.filter { $0.trashedAt == nil } }
    var issue: String?
    var lastSaved: Date?
    private(set) var activeID: UUID?
    private var container: ModelContainer?
    private var context: ModelContext? { container?.mainContext }
    @ObservationIgnored private var index: [UUID: CaptionEntry] = [:]
    @ObservationIgnored private var flush: Task<Void, Never>?

    init(memoryOnly: Bool = false, databaseURL: URL? = nil) {
        do {
            let configuration = databaseURL.map { ModelConfiguration(url: $0) }
                ?? ModelConfiguration(isStoredInMemoryOnly: memoryOnly)
            container = try ModelContainer(for: Course.self, TranscriptRecord.self, CaptionEntry.self,
                configurations: configuration)
            context?.autosaveEnabled = false
            try reload()
            let days = UserDefaults.standard.integer(forKey: "audioRetention")
            if !memoryOnly && databaseURL == nil && days > 0 {
                let ids = allRecords.filter { !$0.unfinished && $0.trashedAt == nil && $0.audioEnabled }.map(\.id)
                do { try AudioArchive.cleanExpired(ids, days: days) }
                catch { issue = "清理已到期音频失败。\(error.localizedDescription)" }
            }
        } catch { issue = "无法打开课堂库，原数据已保留。\(error.localizedDescription)" }
    }

    private func reload() throws {
        guard let context else { throw CocoaError(.fileReadUnknown) }
        allCourses = try context.fetch(FetchDescriptor<Course>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))
        allRecords = try context.fetch(FetchDescriptor<TranscriptRecord>(sortBy: [SortDescriptor(\.date, order: .reverse)]))
    }

    func recordsForCourse(_ course: Course) -> [TranscriptRecord] {
        records.filter { $0.course?.id == course.id }
    }

    @discardableResult
    func save(refresh: Bool = false) -> Bool {
        flush?.cancel()
        flush = nil
        do {
            guard let context else { throw CocoaError(.fileWriteUnknown) }
            try context.save()
            if refresh { try reload() }
            lastSaved = Date()
            issue = nil
            return true
        } catch {
            issue = "尚未保存，请重试或先导出。\(error.localizedDescription)"
            return false
        }
    }

    func checkpoint() {
        guard flush == nil else { return }
        flush = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            self?.save()
        }
    }

    @discardableResult
    func addCourse(_ course: Course) -> Bool {
        context?.insert(course)
        return save(refresh: true)
    }

    func deleteCourse(_ course: Course, keepRecords: Bool = false) {
        guard !course.records.contains(where: { $0.id == activeID }) else {
            issue = "请先结束本课程的录音。"
            return
        }
        let date = Date()
        course.trashedAt = date
        for row in Array(course.records) {
            if keepRecords { row.course = nil }
            else if row.trashedAt == nil { row.trashedAt = date }
        }
        save()
    }

    func restore(_ course: Course) {
        for row in course.records where row.trashedAt == course.trashedAt { row.trashedAt = nil }
        course.trashedAt = nil
        save()
    }

    func deleteRecord(_ record: TranscriptRecord) {
        guard record.id != activeID else { issue = "请先结束录音。"; return }
        record.trashedAt = Date()
        save()
    }

    func restore(_ record: TranscriptRecord) {
        if record.course?.trashedAt != nil { record.course = nil }
        record.trashedAt = nil
        save()
    }

    func purge(_ record: TranscriptRecord) {
        guard record.trashedAt != nil, record.id != activeID else { return }
        do {
            try AudioArchive.remove(record.id)
            context?.delete(record)
            save(refresh: true)
        } catch { issue = error.localizedDescription }
    }

    func begin(course: Course?, continuing existing: TranscriptRecord? = nil) -> TranscriptRecord? {
        guard activeID == nil else { issue = "另一个窗口正在录音。"; return nil }
        let record = existing ?? TranscriptRecord(title: (course?.name ?? "快速录音") + " · " + Date().formatted())
        guard record.trashedAt == nil, course?.trashedAt == nil else { return nil }
        do { try record.migrateLegacy() }
        catch { issue = "记录损坏，已保留原始数据，无法继续追加。"; return nil }
        if existing == nil {
            record.course = course
            context?.insert(record)
        }
        index.removeAll(keepingCapacity: true)
        for row in record.entries { index[row.id] = row }
        record.unfinished = true
        guard save(refresh: true) else {
            index.removeAll()
            return nil
        }
        activeID = record.id
        return record
    }

    func discardEmptyStart(_ record: TranscriptRecord) -> Bool {
        guard activeID == record.id, index.isEmpty, record.entries.isEmpty,
              record.segmentsData.isEmpty, record.duration == 0,
              !FileManager.default.fileExists(atPath: AudioArchive.folder(record.id).path),
              let context else { return false }
        context.delete(record)
        activeID = nil
        return save(refresh: true)
    }

    func append(_ segment: TranscriptSegment, to record: TranscriptRecord) {
        guard activeID == record.id, index[segment.id] == nil else { return }
        let row = CaptionEntry(segment, position: index.count)
        row.record = record
        context?.insert(row)
        index[row.id] = row
        checkpoint()
    }

    func update(_ segment: TranscriptSegment, in record: TranscriptRecord) {
        guard record.id == activeID, let row = index[segment.id], row.original == segment.original else { return }
        row.translated = segment.translated
        row.starred = segment.starred ?? false
        row.isFinal = segment.isFinal
        checkpoint()
    }

    @discardableResult
    func finish(_ record: TranscriptRecord, elapsed: TimeInterval, interrupted: Bool = false, releasingOnFailure: Bool = true) -> Bool {
        guard activeID == record.id else { return false }
        record.duration = elapsed
        record.unfinished = interrupted
        guard save() else {
            record.unfinished = true
            // On view destruction no controller remains to release the lease.
            if interrupted && releasingOnFailure { activeID = nil; index.removeAll() }
            return false
        }
        activeID = nil
        index.removeAll()
        return true
    }
}
