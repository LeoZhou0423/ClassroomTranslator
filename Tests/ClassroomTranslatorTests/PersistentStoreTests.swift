import XCTest
import SwiftData
import AVFoundation
@testable import ClassroomTranslator

// Mirrors the persisted entities in c515302. Separate model containers and a
// real SQLite file exercise lightweight migration and a second cold launch.
private enum OriginalSchema {
    @Model final class Course {
        var id: UUID
        var name: String
        var accentCode: String
        var createdAt: Date
        @Relationship(deleteRule: .cascade, inverse: \TranscriptRecord.course)
        var records: [TranscriptRecord]
        init() {
            id = UUID()
            name = "Lecture"
            accentCode = "en-US"
            createdAt = Date()
            records = []
        }
    }
    @Model final class TranscriptRecord {
        var id: UUID
        var date: Date
        var title: String
        var segmentsData: Data
        var duration: TimeInterval
        var course: Course?
        init(data: Data) {
            id = UUID()
            date = Date()
            title = "Class 1"
            segmentsData = data
            duration = 14
        }
    }
}

final class PersistentStoreTests: XCTestCase {
    @MainActor
    func testOldDatabaseUpgradeCheckpointAndRecovery() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("test.store")
        let old = TranscriptSegment(original: "A legacy caption", translated: "旧记录")
        try autoreleasepool {
            let container = try ModelContainer(for: OriginalSchema.Course.self, OriginalSchema.TranscriptRecord.self,
                                               configurations: ModelConfiguration(url: url))
            let context = container.mainContext
            let course = OriginalSchema.Course()
            context.insert(course)
            let session = OriginalSchema.TranscriptRecord(data: try JSONEncoder().encode([old]))
            session.course = course
            context.insert(session)
            try context.save()
        }
        try autoreleasepool {
            let store = HistoryStore(databaseURL: url)
            XCTAssertNil(store.issue)
            let record = try XCTUnwrap(store.records.first)
            XCTAssertEqual(record.course?.name, "Lecture")
            XCTAssertEqual(record.segments.first?.translated, "旧记录")
            XCTAssertEqual(record.duration, 14)
            let active = try XCTUnwrap(store.begin(course: record.course, continuing: record))
            store.append(TranscriptSegment(original: "Second", isFinal: false), to: active)
            active.duration = 24
            XCTAssertTrue(store.save())
            // Deliberately omit finish() to simulate restarting after a checkpoint.
        }
        try autoreleasepool {
            let store = HistoryStore(databaseURL: url)
            let record = try XCTUnwrap(store.records.first)
            XCTAssertTrue(record.unfinished)
            XCTAssertEqual(record.duration, 24)
            XCTAssertEqual(record.segments.first?.id, old.id)
            XCTAssertEqual(record.segments.last?.isFinal, false)
            let active = try XCTUnwrap(store.begin(course: record.course, continuing: record))
            XCTAssertTrue(store.finish(active, elapsed: 25))
        }
        let reopened = HistoryStore(databaseURL: url)
        XCTAssertEqual(reopened.records.count, 1)
        XCTAssertEqual(reopened.records.first?.unfinished, false)
        XCTAssertEqual(reopened.records.first?.segments.count, 2)
    }

    func testCaptureCopiesBeforeBufferReuseAndFlushesOnStop() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
        let input = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024))
        input.frameLength = 1024
        let sink = CaptureSink(destination: url, tee: nil) { _, error in XCTAssertNil(error) }
        for i in 1...20 {
            let channel = try XCTUnwrap(input.floatChannelData?[0])
            channel.update(repeating: Float(i) / 100, count: 1024)
            sink.receive(input)
        }
        await sink.close()
        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(file.length, 20480)
        try file.read(into: input)
        XCTAssertEqual(input.floatChannelData![0][0], 0.01, accuracy: 0.0001)
        file.framePosition = 19 * 1024
        try file.read(into: input)
        XCTAssertEqual(input.floatChannelData![0][0], 0.2, accuracy: 0.0001)
    }

    func testCaptureHandoffQueuesAudioInOrderAndUsesSampleTime() async throws {
        let sink = CaptureSink(destination: nil, tee: nil) { _, error in XCTAssertNil(error) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
        let input = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600))
        input.frameLength = 1600
        var delivered: [Int] = []
        let consumer: (AVAudioPCMBuffer) -> Void = { block in
            delivered.append(Int(block.floatChannelData![0][0]))
        }
        _ = await sink.switchRecipient(consumer)
        for i in 0..<8 {
            if i == 2 {
                let cut = await sink.switchRecipient(nil)
                XCTAssertEqual(cut, 0.2, accuracy: 0.0001)
            }
            if i == 6 { _ = await sink.switchRecipient(consumer) }
            input.floatChannelData![0].update(repeating: Float(i), count: 1600)
            sink.receive(input)
        }
        await sink.close()
        XCTAssertEqual(delivered, Array(0..<8))
    }

    func testTwoHoursOfPCMThroughCaptureHandoffsAndArchive() async throws {
        // Accelerated, deterministic 16 kHz mono input. Each 100 ms block
        // carries its ordinal, so lost, repeated or reordered blocks fail.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
        let input = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600))
        input.frameLength = 1600
        let samples = try XCTUnwrap(input.floatChannelData?[0])
        let sink = CaptureSink(destination: url, tee: nil) { _, error in XCTAssertNil(error) }
        var received = 0
        let consumer: (AVAudioPCMBuffer) -> Void = { block in
            if block.floatChannelData![0][0] != Float(received) / 131072 {
                XCTFail("Unexpected block at \(received)")
            }
            received += 1
        }
        _ = await sink.switchRecipient(consumer)
        for window in 0..<150 {
            if window != 0 {
                let cut = await sink.switchRecipient(nil)
                XCTAssertEqual(cut, Double(window * 48), accuracy: 0.0001)
            }
            for block in 0..<480 {
                let ordinal = window * 480 + block
                samples.update(repeating: Float(ordinal) / 131072, count: 1600)
                sink.receive(input)
                // Deliver the first 1.5 seconds from the handoff buffer.
                // Bound producer speed so the test exercises normal capture.
                if block == 14 || block % 80 == 79 {
                    _ = await sink.switchRecipient(consumer)
                }
            }
        }
        await sink.close()
        XCTAssertEqual(received, 72000)
        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(file.length, 115200000)
        for block in 0..<72000 {
            try file.read(into: input, frameCount: 1600)
            guard input.frameLength == 1600,
                  samples[0] == Float(block) / 131072,
                  samples[1599] == Float(block) / 131072 else {
                return XCTFail("Archive discontinuity in block \(block)")
            }
        }
    }

    func testAudioRetentionRequiresExplicitSupportedDuration() {
        let now = Date()
        let old = now.addingTimeInterval(-90 * 86400)
        XCTAssertFalse(AudioArchive.expired(created: old, now: now, days: 0))
        XCTAssertFalse(AudioArchive.expired(created: old, now: now, days: -1))
        XCTAssertFalse(AudioArchive.expired(created: now, now: now, days: 7))
        XCTAssertTrue(AudioArchive.expired(created: old, now: now, days: 90))
    }
}
