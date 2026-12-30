import AVFoundation
import Speech
import SwiftUI

@MainActor
protocol SpeechCapture: AnyObject {
    var lines: ([CaptionTimeline.Line], String) -> Void { get set }
    var interrupted: (String) -> Void { get set }
    var meter: (Float, String?) -> Void { get set }
    var detected: (String) -> Void { get set }
    func start(locale: String, automatic: Bool, localOnly: Bool, destination: URL?, terms: [String]) async throws
    func stop() async
    func abort()
}

@MainActor
final class SpeechManager: SpeechCapture {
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
    private var switching = false
    private var rotation: Task<Void, Never>?
    private var windowID = UUID()
    private var windowStarted = Date()
    private var quietSince: Date?
    private var activeRecognizer: SFSpeechRecognizer?
    private var nextRecognizer: SFSpeechRecognizer?
    private var offline = true
    private var vocabulary: [String] = []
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
        offline = localOnly
        vocabulary = Array(terms.prefix(100))
        activeRecognizer = recognizer
        nextRecognizer = nil
        switching = false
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
                self.checkBoundary(level: level, token: id)
            }
        }
        sink = writer
        await openWindow(recognizer, writer: writer, token: id, offset: 0)
        try Task.checkCancellation()
        guard token == id else { throw CancellationError() }
        #if !os(iOS)
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: driver.engine, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.token == id, !self.draining else { return }
                self.interrupted("音频设备发生变化，请检查麦克风后继续。")
            }
        }
        #endif
        try await driver.start { buffer in
            writer.receive(buffer)
        }
        try Task.checkCancellation()
        guard token == id else { throw CancellationError() }
    }

    private func openWindow(_ recognizer: SFSpeechRecognizer, writer: CaptureSink, token id: UUID, offset: Double) async {
        windowID = UUID()
        let window = windowID
        windowStarted = Date()
        quietSince = nil
        finished = false
        timeline = CaptionTimeline()
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.requiresOnDeviceRecognition = offline
        req.shouldReportPartialResults = true
        req.addsPunctuation = true
        req.contextualStrings = vocabulary
        req.taskHint = .dictation
        request = req
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            let words = result?.bestTranscription.segments.map {
                CaptionTimeline.Word(text: $0.substring, start: offset + $0.timestamp, end: offset + $0.timestamp + $0.duration)
            } ?? []
            let final = result?.isFinal == true
            let message = error?.localizedDescription
            Task { @MainActor in
                guard let self, self.token == id, self.windowID == window, !self.finished else { return }
                if !words.isEmpty || final {
                    let updates = self.timeline.ingest(words, final: final)
                    self.lines(updates, self.timeline.draft?.text ?? "")
                    self.debounce?.cancel()
                    if !final && self.timeline.draft != nil {
                        self.debounce = Task { @MainActor [weak self] in
                            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
                            guard let self, self.token == id, self.windowID == window, !self.draining else { return }
                            self.lines(self.timeline.flush(confirmed: true), "")
                        }
                    }
                }
                if final || message != nil {
                    self.finished = true
                    if !self.draining && !self.switching {
                        if let message { self.interrupted(message) }
                        else if Date().timeIntervalSince(self.windowStarted) > 2 { self.rotate(token: id) }
                        else { self.interrupted("系统提前结束了语音识别，请检查麦克风后继续。") }
                    }
                }
            }
        }
        _ = await writer.switchRecipient { buffer in req.append(buffer) }
    }

    private func acceptAccent(_ locale: String, token id: UUID) {
        guard token == id, !draining, let candidate = SFSpeechRecognizer(locale: Locale(identifier: locale)),
              candidate.isAvailable, !offline || candidate.supportsOnDeviceRecognition else { return }
        if candidate.locale != activeRecognizer?.locale { nextRecognizer = candidate }
        detected(locale)
    }

    private func checkBoundary(level: Float, token id: UUID) {
        guard !draining, !switching, !finished else { return }
        let now = Date()
        if level > 0.015 { quietSince = nil }
        else if quietSince == nil { quietSince = now }
        let quiet = quietSince.map { now.timeIntervalSince($0) } ?? 0
        let age = now.timeIntervalSince(windowStarted)
        if (quiet >= 0.7 && (age >= 42 || nextRecognizer != nil)) || age >= 52 {
            rotate(token: id)
        }
    }

    private func rotate(token id: UUID) {
        guard token == id, !switching, !draining, let writer = sink, let current = activeRecognizer else { return }
        switching = true
        rotation = Task { @MainActor in
            let offset = await writer.switchRecipient(nil)
            guard token == id else { return }
            request?.endAudio()
            for _ in 0..<30 where !finished {
                try? await Task.sleep(for: .milliseconds(50))
                guard token == id else { return }
            }
            debounce?.cancel()
            lines(timeline.flush(confirmed: false), "")
            task?.cancel()
            let recognizer = nextRecognizer ?? current
            activeRecognizer = recognizer
            nextRecognizer = nil
            await openWindow(recognizer, writer: writer, token: id, offset: offset)
            guard token == id else { return }
            switching = false
            if finished && !draining { interrupted("语音识别未能重新启动，请继续录音。") }
        }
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
        await rotation?.value
        await sink?.close()
        request?.endAudio()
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
        rotation?.cancel()
        rotation = nil
        switching = false
        activeRecognizer = nil
        nextRecognizer = nil
        task = nil
        request = nil
        sink = nil
    }
}

struct CaptureError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
