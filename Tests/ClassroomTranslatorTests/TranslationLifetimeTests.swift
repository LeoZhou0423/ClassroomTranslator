import XCTest
@testable import ClassroomTranslator

final class TranslationLifetimeTests: XCTestCase {
    @MainActor
    func testTimeoutAndLateSystemResponseDoNotBlockNextRequest() async throws {
        let manager = TranslationManager()
        var late: CheckedContinuation<String, Never>?
        do {
            _ = try await manager.boundedRequest(timeout: 80_000_000) {
                await withCheckedContinuation { late = $0 }
            }
            XCTFail("Expected timeout")
        } catch RecordingStartupStep.StartupError.timedOut {}
        let next = try await manager.boundedRequest { "new" }
        late?.resume(returning: "stale")
        XCTAssertEqual(next, "new")
    }

    @MainActor
    func testSessionDetachCancelsSystemRequestImmediately() async throws {
        let manager = TranslationManager()
        var late: CheckedContinuation<String, Never>?
        let pending = Task { @MainActor in
            try await manager.boundedRequest {
                await withCheckedContinuation { late = $0 }
            }
        }
        for _ in 0..<100 where late == nil { try await Task.sleep(for: .milliseconds(5)) }
        let response = try XCTUnwrap(late)
        manager.detachSession()
        defer { response.resume(returning: "late") }
        do {
            _ = try await pending.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
    }

    @MainActor
    func testUnavailableSessionNeverInventsTranslation() async {
        let manager = TranslationManager()
        manager.configureLanguagePair(source: "en-GB", target: "zh-Hans")
        let missing = await manager.translate("hello")
        XCTAssertEqual(missing, "")
        XCTAssertFalse(manager.lastErrorMessage.isEmpty)
        manager.configureLanguagePair(source: "en-GB", target: "en-US")
        let same = await manager.translate("hello")
        XCTAssertEqual(same, "hello")
        XCTAssertTrue(manager.lastErrorMessage.isEmpty)
    }
}
