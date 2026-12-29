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

    func testStopPreservesDraftOnce() {
        var timeline = CaptionTimeline()
        _ = timeline.ingest([.init(text: "closing", start: 2, end: 3)], final: false)
        XCTAssertEqual(timeline.flush(confirmed: false), [.init(text: "closing", offset: 2, confirmed: false)])
        XCTAssertTrue(timeline.flush(confirmed: false).isEmpty)
    }
}
