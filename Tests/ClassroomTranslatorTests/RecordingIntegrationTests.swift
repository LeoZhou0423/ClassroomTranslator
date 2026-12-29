import XCTest
@testable import ClassroomTranslator

@MainActor
private final class SimulatedSpeech: SpeechCapture {
    var lines: ([CaptionTimeline.Line], String) -> Void = { _, _ in }
    var interrupted: (String) -> Void = { _ in }
    var meter: (Float, String?) -> Void = { _, _ in }
    var detected: (String) -> Void = { _ in }
    var starts: [String] = []
    var aborts = 0
    var delay: UInt64 = 0
    var stops = 0
    func start(locale: String, automatic: Bool, localOnly: Bool, destination: URL?, terms: [String]) async throws {
        starts.append(locale)
        if delay > 0 { try await Task.sleep(nanoseconds: delay) }
    }
    func abort() { aborts += 1 }
    func stop() async {
        stops += 1
        lines([.init(text: "last \(stops)", offset: 1, confirmed: false)], "")
    }
}

final class RecordingIntegrationTests: XCTestCase {
    @MainActor
    private func waitFor(_ predicate: () -> Bool) async {
        for _ in 0..<150 {
            if predicate() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out waiting for the recording state")
    }

    @MainActor
    func testPauseResumeDelayedCallbackAndFinalFlush() async throws {
        let speech = SimulatedSpeech()
        let store = HistoryStore(memoryOnly: true)
        let session = RecordingSession(speech: speech)
        let course = Course(name: "A", accentCode: "auto")
        course.preferredLocale = "en-AU"
        store.addCourse(course)
        session.start(store: store, course: course, existing: nil, choice: "auto",
                      target: "zh-Hans", archive: false, localOnly: true)
        await waitFor { session.state.phase == .recording }
        let old = speech.lines
        let record = try XCTUnwrap(session.record)
        await session.pause()
        XCTAssertEqual(record.segments.map(\.original), ["last 1"])
        session.start(store: store, course: course, existing: nil, choice: "en-GB",
                      target: "zh-Hans", archive: false, localOnly: true)
        await waitFor { session.state.phase == .recording }
        old([.init(text: "late", offset: 1, confirmed: false)], "")
        let saved = await session.finish()
        XCTAssertTrue(saved)
        XCTAssertNil(store.activeID)
        XCTAssertEqual(record.segments.map(\.original), ["last 1", "last 2"])
        XCTAssertEqual(speech.starts, ["en-AU", "en-GB"])
        XCTAssertEqual(store.records.count, 1)
    }

    @MainActor
    func testTimeoutCanBeRetriedAndInterruptionIsRecoverable() async {
        let speech = SimulatedSpeech()
        let store = HistoryStore(memoryOnly: true)
        let session = RecordingSession(speech: speech, startupTimeout: 80_000_000)
        speech.delay = 5_000_000_000
        session.start(store: store, course: nil, existing: nil, choice: "en-GB",
                      target: "zh-Hans", archive: false, localOnly: true)
        await waitFor { session.state.phase == .paused }
        XCTAssertGreaterThan(speech.aborts, 0)
        speech.delay = 0
        session.start(store: store, course: nil, existing: nil, choice: "en-GB",
                      target: "zh-Hans", archive: false, localOnly: true)
        await waitFor { session.state.phase == .recording }
        speech.interrupted("microphone disconnected")
        await waitFor { session.state.phase == .interrupted }
        await session.closeWindow()
        XCTAssertNil(store.activeID)
        XCTAssertTrue(store.records.first?.unfinished == true)
        XCTAssertEqual(store.records.first?.segments.map(\.original), ["last 1"])
    }
}
