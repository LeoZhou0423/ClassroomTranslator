import AVFoundation
import Foundation

enum AudioArchive {
    static func folder(_ record: UUID) -> URL {
        URL.applicationSupportDirectory.appending(path: "LingoClass/Audio/\(record.uuidString)", directoryHint: .isDirectory)
    }

    static func url(_ record: UUID, _ clip: UUID) -> URL {
        folder(record).appendingPathComponent(clip.uuidString + ".caf")
    }

    static func clips(_ record: UUID) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder(record), includingPropertiesForKeys: [.creationDateKey])) ?? []
        return files.filter { $0.pathExtension == "caf" }.sorted {
            ((try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast)
                < ((try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast)
        }
    }

    static func expired(created: Date, now: Date, days: Int) -> Bool {
        [7, 30, 90].contains(days) && now.timeIntervalSince(created) >= Double(days) * 86400
    }

    static func cleanExpired(_ ids: [UUID], days: Int, now: Date = Date()) throws {
        guard [7, 30, 90].contains(days) else { return }
        for id in ids {
            for url in clips(id) {
                guard UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil else { continue }
                let values = try url.resourceValues(forKeys: [.creationDateKey, .isRegularFileKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true,
                      let created = values.creationDate, expired(created: created, now: now, days: days) else { continue }
                try FileManager.default.removeItem(at: url)
            }
        }
    }

    static func remove(_ record: UUID) throws {
        let directory = folder(record)
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }
}

/// Keep disk I/O and accent conversion off the real-time audio thread.
/// Each start/resume has its own file and local time origin.
final class CaptureSink: @unchecked Sendable {
    private let serial = DispatchQueue(label: "LingoClass.capture")
    private let capacity = DispatchSemaphore(value: 120)
    private let destination: URL?
    private var file: AVAudioFile?
    private var stopped = false
    private var failed = false
    private var lastMeter = 0.0
    private var recognition: ((AVAudioPCMBuffer) -> Void)?
    private var waiting: [AVAudioPCMBuffer] = []
    private var seconds = 0.0
    private var buffering = false

    /// Switch recipients on the same serial queue as the copied PCM. The
    /// archive remains open while Apple finalizes the previous request.
    func switchRecipient(_ next: ((AVAudioPCMBuffer) -> Void)?) async -> Double {
        await withCheckedContinuation { continuation in
            serial.async {
                self.recognition = next
                self.buffering = next == nil
                if let next {
                    for block in self.waiting { next(block) }
                    self.waiting.removeAll(keepingCapacity: true)
                }
                continuation.resume(returning: self.seconds)
            }
        }
    }
    private let tee: AccentAudioTee?
    private let update: @Sendable (Float, String?) -> Void

    init(destination: URL?, tee: AccentAudioTee?, update: @escaping @Sendable (Float, String?) -> Void) {
        self.destination = destination
        self.tee = tee
        self.update = update
    }

    func receive(_ input: AVAudioPCMBuffer) {
        guard capacity.wait(timeout: .now()) == .success else {
            update(0, "音频写入积压，部分声音未保存。")
            return
        }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: input.format, frameCapacity: input.frameLength) else {
            capacity.signal()
            update(0, "音频缓冲区分配失败。")
            return
        }
        buffer.frameLength = input.frameLength
        let source = UnsafeMutableAudioBufferListPointer(input.mutableAudioBufferList)
        let target = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        for i in source.indices {
            if let a = source[i].mData, let b = target[i].mData {
                memcpy(b, a, min(Int(source[i].mDataByteSize), Int(target[i].mDataByteSize)))
            }
        }
        serial.async {
            defer { self.capacity.signal() }
            guard !self.stopped else { return }
            self.seconds += Double(buffer.frameLength) / buffer.format.sampleRate
            if let deliver = self.recognition { deliver(buffer) }
            else if self.buffering {
                if self.waiting.count < 480 { self.waiting.append(buffer) }
                else { self.update(0, "识别器切换积压，部分音频未能转写。") }
            }
            self.tee?.append(buffer)
            let now = ProcessInfo.processInfo.systemUptime
            if now - self.lastMeter > 0.12, let samples = buffer.floatChannelData?[0] {
                self.lastMeter = now
                let peak = UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength)).reduce(Float.zero) { max($0, abs($1)) }
                self.update(peak, nil)
            }
            guard let url = self.destination, !self.failed else { return }
            do {
                if self.file == nil {
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    self.file = try AVAudioFile(forWriting: url, settings: buffer.format.settings)
                }
                try self.file?.write(from: buffer)
            } catch {
                self.failed = true
                self.update(0, "音频保存失败，文字转写继续。\(error.localizedDescription)")
            }
        }
    }

    func close() async {
        await withCheckedContinuation { continuation in
            serial.async {
                self.stopped = true
                self.recognition = nil
                self.waiting.removeAll()
                self.file = nil
                continuation.resume()
            }
        }
    }
}
