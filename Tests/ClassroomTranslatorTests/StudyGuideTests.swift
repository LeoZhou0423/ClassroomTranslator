import XCTest
@testable import ClassroomTranslator

final class StudyGuideTests: XCTestCase {
    func testChaptersKeepOriginalLinksAndIgnoreDrafts() {
        let draft = TranscriptSegment(original: "private", isFinal: false)
        var important = TranscriptSegment(original: "The electron has negative charge.")
        important.starred = true
        let ordinary = TranscriptSegment(original: "We will discuss more examples.")
        let chapters = StudyGuide.chapters([draft, ordinary, important], glossary: ["electron"])
        XCTAssertEqual(chapters.map(\.id), [important.id])
        XCTAssertEqual(chapters.first?.keyword, "electron")
        XCTAssertEqual(StudyGuide.glossary("  Atom，atom, \nCharge  "), ["Atom","Charge"])
    }

    func testPlaybackResetsAtPauseBoundary() {
        var a = TranscriptSegment(original: "A")
        var b = TranscriptSegment(original: "B")
        let clip = UUID()
        a.clip = clip
        a.offset = 0.5
        b.clip = UUID()
        b.offset = 0.1
        XCTAssertNil(StudyGuide.activeRow(in: [a,b], clip: clip, at: 0.2))
        XCTAssertEqual(StudyGuide.activeRow(in: [a,b], clip: clip, at: 3), a.id)
    }
}
