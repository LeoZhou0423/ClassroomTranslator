import AVFoundation
import Speech
import SwiftUI

@MainActor
final class SpeechManager {
    static let allEnglishLocales = Array(Set(AccentClassifier.accentToLocale.values))
    static func safeAutomaticEnglishLocale() -> String { AccentClassifier.defaultLocale }
    static func resolved(_ code: String, preferred: String?) -> String {
        code == "auto" ? (preferred ?? safeAutomaticEnglishLocale()) : code
    }
    private let driver = AudioEngineDriver()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var sink: CaptureSink?
    private var observer: NSObjectProtocol?
    private var debounce: Task<Void, Never>?
    private var timeline = CaptionTimeline()
    private var token = UUID()
    private var draining = false
    private var finished = false
    var lines: ([CaptionTimeline.Line], String) -> Void = { _, _ in }
    var interrupted: (String) -> Void = { _ in }
    var meter: (Float, String?) -> Void = { _, _ in }
    var detected: (String) -> Void = { _ in }

    func start(locale: String, automatic: Bool, localOnly: Bool, destination: URL?, terms: [String]) async throws {
        let id = UUID()
        token = id
        draining = false
        finished = false
        timeline = CaptionTimeline()
        let permission = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        try Task.checkCancellation()
        guard token == id else { throw CancellationError() }
        guard permission == .authorized else { throw CaptureError("请在系统设置中允许语音识别。") }
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw CaptureError("请在系统设置中允许麦克风访问。") }
        try Task.checkCancellation()
        guard token == id else { throw CancellationError() }
        guard AVCaptureDevice.default(for: .audio) != nil else { throw CaptureError("没有可用的麦克风。") }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)), recognizer.isAvailable else {
            throw CaptureError("当前识别语言不可用，请更换语言或检查系统设置。")
        }
        if localOnly && !recognizer.supportsOnDeviceRecognition { throw CaptureError("当前语言不支持设备端识别，请更换语言或调整离线设置。") }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.requiresOnDeviceRecognition = localOnly
        req.shouldReportPartialResults = true
        req.addsPunctuation = true
        req.contextualStrings = Array(terms.prefix(100))
        req.taskHint = .dictation
        request = req
        let tee = automatic ? AccentAudioTee(targetSeconds: 3) : nil
        tee?.onReady = { [weak self] samples, rate in
            Task.detached(priority: .utility) { [weak self] in
                guard let model = AccentClassifier(bundle: .lingoResources),
                      let result = model.classify(monoSamples: samples, sampleRate: rate),
                      result.confidence >= AccentClassifier.confidenceThreshold else { return }
                await self?.acceptAccent(result.localeIdentifier, token: id)
            }
        }
        let writer = CaptureSink(destination: destination, tee: tee) { [weak self] level, warning in
            Task { @MainActor in
                guard let self, self.token == id else { return }
                self.meter(level, warning)
            }
        }
        sink = writer
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            let words = result?.bestTranscription.segments.map {
                CaptionTimeline.Word(text: $0.substring, start: $0.timestamp, end: $0.timestamp + $0.duration)
            } ?? []
            let final = result?.isFinal == true
            let message = error?.localizedDescription
            Task { @MainActor in
                guard let self, self.token == id, !self.finished else { return }
                if !words.isEmpty || final {
                    let updates = self.timeline.ingest(words, final: final)
                    self.lines(updates, self.timeline.draft?.text ?? "")
                    self.debounce?.cancel()
                    if !final && self.timeline.draft != nil {
                        self.debounce = Task { @MainActor [weak self] in
                            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
                            guard let self, self.token == id, !self.draining else { return }
                            self.lines(self.timeline.flush(confirmed: true), "")
                        }
                    }
                }
                if final || message != nil {
                    self.finished = true
                    if !self.draining { self.interrupted(message ?? "识别会话已结束，请继续录音。") }
                }
            }
        }
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: driver.engine, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.token == id, !self.draining else { return }
                self.interrupted("音频设备发生变化，请检查麦克风后继续。")
            }
        }
        try await driver.start { buffer in
            req.append(buffer)
            writer.receive(buffer)
        }
        try Task.checkCancellation()
        guard token == id else { throw CancellationError() }
    }

    private func acceptAccent(_ locale: String, token: UUID) {
        if self.token == token && !draining { detected(locale) }
    }

    func abort() {
        token = UUID()
        driver.stop()
        task?.cancel()
        if let sink { Task { await sink.close() } }
        clean()
    }

    func stop() async {
        draining = true
        debounce?.cancel()
        driver.stop()
        await driver.drained()
        request?.endAudio()
        await sink?.close()
        for _ in 0..<30 where !finished && task != nil {
            do { try await Task.sleep(for: .milliseconds(50)) } catch { break }
        }
        token = UUID()
        lines(timeline.flush(confirmed: false), "")
        task?.cancel()
        clean()
    }

    private func clean() {
        debounce?.cancel()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        task = nil
        request = nil
        sink = nil
    }
}

struct CaptureError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
