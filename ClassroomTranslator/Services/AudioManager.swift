import Foundation
import AVFoundation
import SwiftUI

/// A short opt-in level check. It does not create a speech request or a file.
@MainActor @Observable
final class MicrophoneCheck {
    private let driver = AudioEngineDriver()
    private var run: Task<Void, Never>?
    private var token = UUID()
    private(set) var active = false
    private(set) var peak: Float = 0
    private(set) var status = ""

    func start() {
        guard !active else { return }
        let id = UUID()
        token = id
        peak = 0
        active = true
        status = "请对着麦克风说话"
        run = Task { @MainActor in
            guard await AVCaptureDevice.requestAccess(for: .audio) else {
                if token == id { status = "请在系统设置中允许麦克风访问。"; stop() }
                return
            }
            guard token == id, !Task.isCancelled else { return }
            do {
                try await driver.start { [weak self] buffer in
                    guard let samples = buffer.floatChannelData?[0] else { return }
                    let amplitude = UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength))
                        .reduce(Float.zero) { max($0, abs($1)) }
                    Task { @MainActor in
                        guard let self, self.token == id else { return }
                        self.peak = max(self.peak, amplitude)
                    }
                }
                try await Task.sleep(for: .seconds(3))
                guard token == id else { return }
                status = peak < 0.003 ? "输入很弱，请检查麦克风。" : "检测到声音"
            } catch {
                guard token == id else { return }
                status = error.localizedDescription
            }
            stop()
        }
    }

    func stop() {
        token = UUID()
        run?.cancel()
        run = nil
        active = false
        driver.stop()
    }
}
