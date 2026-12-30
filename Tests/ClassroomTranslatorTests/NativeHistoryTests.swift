import XCTest
@testable import ClassroomTranslator

final class NativeHistoryTests: XCTestCase {
    @MainActor
    func testOneHundredIndependentSessionsAndLateCompletions() async throws {
        let store = HistoryStore(memoryOnly: true)
        let course = Course(name: "Physics")
        XCTAssertTrue(store.addCourse(course))
        var previous: TranscriptRecord?
        for i in 1...100 {
            let session = try XCTUnwrap(store.begin(course: course))
            if let previous {
                store.append(.init(original: "late"), to: previous)
                XCTAssertEqual(previous.segments.count, 2)
            }
            let first = TranscriptSegment(original: "again")
            let last = TranscriptSegment(original: "again", isFinal: false)
            store.append(first, to: session)
            store.append(first, to: session)
            store.append(last, to: session)
            var translated = first
            translated.translated = "再说一次"
            store.update(translated, in: session)
            XCTAssertTrue(store.finish(session, elapsed: TimeInterval(i)))
            XCTAssertEqual(session.segments.map(\.id), [first.id, last.id])
            XCTAssertEqual(session.segments.first?.translated, "再说一次")
            XCTAssertEqual(session.segments.last?.isFinal, false)
            previous = session
        }
        XCTAssertEqual(store.recordsForCourse(course).count, 100)
        XCTAssertNil(store.issue)
    }

    @MainActor
    func testContinueInterruptedAndTrashRestore() async throws {
        let store = HistoryStore(memoryOnly: true)
        let course = Course(name: "Test")
        XCTAssertTrue(store.addCourse(course))
        let session = try XCTUnwrap(store.begin(course: course))
        XCTAssertNil(store.begin(course: course))
        store.append(.init(original: "first"), to: session)
        XCTAssertTrue(store.finish(session, elapsed: 10, interrupted: true))
        XCTAssertTrue(session.unfinished)
        let continued = try XCTUnwrap(store.begin(course: course, continuing: session))
        XCTAssertEqual(continued.id, session.id)
        store.append(.init(original: "later", translated: "物理学"), to: session)
        XCTAssertTrue(store.finish(continued, elapsed: 16))
        XCTAssertTrue(continued.matches("物理"))
        store.deleteCourse(course)
        XCTAssertTrue(store.records.isEmpty)
        store.restore(course)
        XCTAssertEqual(store.records.count, 1)
        store.deleteCourse(course, keepRecords: true)
        XCTAssertNil(session.course)
        XCTAssertEqual(store.records.count, 1)
    }

    @MainActor
    func testLegacyJSONAndCorruptRecordProtection() async throws {
        let session = TranscriptRecord()
        let old = TranscriptSegment(original: "older")
        session.segmentsData = try JSONEncoder().encode([old])
        try session.migrateLegacy()
        XCTAssertEqual(session.segments.first?.id, old.id)
        let broken = TranscriptRecord()
        broken.segmentsData = Data([0xFF])
        XCTAssertThrowsError(try broken.migrateLegacy())
        XCTAssertEqual(broken.segmentsData, Data([0xFF]))
        XCTAssertTrue(broken.damaged)
    }

    @MainActor
    func testSearchByCourseNoteTranslationAndLegacyText() async throws {
        var row = TranscriptSegment(original: "Signal", translated: "信号")
        row.note = "Exam topic"
        let record = TranscriptRecord(title: "Week 4", segments: [row])
        let course = Course(name: "Physics", accentCode: "auto")
        record.course = course
        for query in ["phys", "exam", "信号", "signal", "Week 4"] {
            XCTAssertTrue(record.matches(query))
        }
        XCTAssertFalse(record.matches("absent"))
        let legacy = TranscriptRecord()
        legacy.segmentsData = try JSONEncoder().encode([row])
        XCTAssertTrue(legacy.matches("exam"))
    }

    func testTwoHoursOfOrderedSpeechWithRepeatedWords() {
        var timeline = CaptionTimeline()
        var offsets: [Double] = []
        for second in stride(from: 0, to: 7200, by: 2) {
            let time = Double(second)
            let words = [CaptionTimeline.Word(text: "again", start: time, end: time + 1)]
            offsets += timeline.ingest(words, final: true).map(\.offset)
            XCTAssertTrue(timeline.ingest(words, final: true).isEmpty)
        }
        XCTAssertEqual(offsets.count, 3600)
        XCTAssertEqual(offsets.last, 7198)
    }
}
