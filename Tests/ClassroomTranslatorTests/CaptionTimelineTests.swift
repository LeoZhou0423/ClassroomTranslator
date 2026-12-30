import XCTest
@testable import ClassroomTranslator

final class CaptionTimelineTests: XCTestCase {
    func testCumulativeSnapshotsAndActualRepetition() {
        var timeline = CaptionTimeline()
        let first = CaptionTimeline.Word(text: "Listen.", start: 0, end: 1)
        let next = CaptionTimeline.Word(text: "Listen.", start: 2, end: 3)
        XCTAssertEqual(timeline.ingest([first], final: false), [])
        XCTAssertEqual(timeline.ingest([first, next], final: false).map(\.offset), [0])
        XCTAssertEqual(timeline.ingest([first, next], final: true).map(\.offset), [2])
        XCTAssertTrue(timeline.flush(confirmed: false).isEmpty)
    }

    func testUntimedSnapshotsKeepRepeatedWordsAndTimedFinalOnlyAddsTail() {
        var timeline = CaptionTimeline()
        let word = CaptionTimeline.Word(text: "again", start: 52, end: 52)
        _ = timeline.ingest([word], final: false)
        XCTAssertEqual(timeline.flush(confirmed: true).map(\.text), ["again"])
        _ = timeline.ingest([word, word], final: false)
        XCTAssertEqual(timeline.draft?.text, "again")
        let final = [CaptionTimeline.Word(text: "again", start: 52, end: 52.3),
                     CaptionTimeline.Word(text: "again", start: 52.5, end: 53)]
        XCTAssertEqual(timeline.ingest(final, final: true).map(\.offset), [52.5])
        XCTAssertTrue(timeline.ingest(final, final: true).isEmpty)
    }

    func testStopPreservesDraftOnce() {
        var timeline = CaptionTimeline()
        _ = timeline.ingest([.init(text: "closing", start: 2, end: 3)], final: false)
        XCTAssertEqual(timeline.flush(confirmed: false), [.init(text: "closing", offset: 2, confirmed: false)])
        XCTAssertTrue(timeline.flush(confirmed: false).isEmpty)
    }
}
