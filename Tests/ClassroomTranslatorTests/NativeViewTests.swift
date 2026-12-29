import SwiftUI
import XCTest
@testable import ClassroomTranslator

final class NativeViewTests: XCTestCase {
    @MainActor
    func testHomeAndHistoryCanLayoutWithRecoveredClassroom() async throws {
        _ = NSApplication.shared
        let store = HistoryStore(memoryOnly: true)
        let course = Course(name: "Physics")
        store.addCourse(course)
        let session = try XCTUnwrap(store.begin(course: course))
        store.append(TranscriptSegment(original: "A definition."), to: session)
        XCTAssertTrue(store.finish(session, elapsed: 5, interrupted: true))
        let home = NSHostingView(rootView: HomeView().environment(store))
        let history = NSHostingView(rootView: HistoryView().environment(store))
        for view in [home as NSView, history as NSView] {
            view.frame = NSRect(x: 0, y: 0, width: 720, height: 500)
            view.layoutSubtreeIfNeeded()
            XCTAssertTrue(view.fittingSize.width.isFinite)
            XCTAssertGreaterThan(view.fittingSize.height, 0)
        }
    }

    func testModelPresentInActions() throws {
        guard ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true" else {
            throw XCTSkip("Local checkouts can omit classifier weights")
        }
        let model = try XCTUnwrap(AccentClassifier(bundle: .lingoResources))
        let samples = (0..<model.numSamples).map { Float(sin(Double($0) * 0.1) * 0.08) }
        let result = try XCTUnwrap(model.classify(monoSamples: samples, sampleRate: model.sampleRate))
        XCTAssertTrue(result.confidence.isFinite)
        XCTAssertTrue(model.labels.contains(result.accent))
    }
}
