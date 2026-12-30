import SwiftUI
import AVFoundation

@MainActor @Observable
final class RecordingSession {
    let speech: any SpeechCapture
    private let startupTimeout: UInt64

    init(speech: (any SpeechCapture)? = nil, startupTimeout: UInt64 = 25_000_000_000) {
        self.speech = speech ?? SpeechManager()
        self.startupTimeout = startupTimeout
    }
    let translation = TranslationManager()
    private(set) var state = RecordingSessionState()
    private(set) var record: TranscriptRecord?
    private(set) var rows: [TranscriptSegment] = []
    private(set) var pending: Set<UUID> = []
    private(set) var draft = ""
    private(set) var level: Float = 0
    private(set) var closing = false
    private(set) var message = ""
    private(set) var audioError = ""
    private(set) var deviceOnly = true
    private(set) var savingAudio = false
    private(set) var locale = "en-GB"
    private(set) var target = "zh-Hans"
    private var generation = 0
    private var clip = UUID()
    private(set) var startedOnce = false
    private var initialMetadata: (unfinished: Bool, source: String?, target: String?, audio: Bool)?
    private var initialCount = 0
    private var baseline: TimeInterval = 0
    private var step: RecordingStartupStep?
    private var queue: LiveTranslationCoordinator?
    private var store: HistoryStore?
    private var clock: Task<Void, Never>?
    private var positions: [UUID: Int] = [:]
    #if os(macOS)
    var overlay: SubtitleWindowController?
    #endif
    var visible = false
    var elapsed: TimeInterval { baseline + state.elapsed() }

    func start(store: HistoryStore, course: Course?, existing: TranscriptRecord?, choice: String,
               target: String, archive: Bool, localOnly: Bool) {
        guard !closing, [.idle, .paused, .interrupted].contains(state.phase) else { return }
        self.store = store
        if record == nil {
            initialMetadata = existing.map { ($0.unfinished, $0.sourceLocale, $0.targetLocale, $0.audioEnabled) }
            guard let session = store.begin(course: course, continuing: existing) else { return }
            record = session
            #if os(macOS)
            RecordingTerminationDelegate.current = self
            #endif
            rows = session.segments
            initialCount = rows.count
            for (i, row) in rows.enumerated() { positions[row.id] = i }
            baseline = session.duration
            self.target = target
            session.targetLocale = target
            queue = LiveTranslationCoordinator(translator: { [weak self] text in
                guard let self else { return "" }
                return await self.translation.translate(text)
            })
        }
        guard let record else { return }
        locale = SpeechManager.resolved(choice, preferred: course?.preferredLocale)
        record.sourceLocale = locale
        record.audioEnabled = record.audioEnabled || archive
        deviceOnly = localOnly
        savingAudio = archive
        generation += 1
        let current = generation
        clip = UUID()
        let destination = archive ? AudioArchive.url(record.id, clip) : nil
        let terms = StudyGuide.glossary(course?.glossary)
        state.beginStarting()
        message = "正在检查麦克风与识别权限…"
        speech.lines = { [weak self] updates, partial in
            guard let self, self.generation == current else { return }
            self.draft = partial
            for line in updates { self.append(line) }
            self.refreshOverlay()
        }
        speech.meter = { [weak self] level, warning in
            guard let self, self.generation == current else { return }
            self.level = level
            if let warning { self.audioError = warning }
        }
        speech.detected = { [weak self, weak course] code in
            guard let self, self.generation == current else { return }
            course?.preferredLocale = code
            store.checkpoint()
            self.message = "检测到 \(code)，将在语音停顿时调整"
        }
        speech.interrupted = { [weak self] reason in
            guard let self, self.generation == current, !self.closing else { return }
            Task { @MainActor in
                guard self.generation == current else { return }
                await self.pause(interruption: reason)
            }
        }
        let startup = RecordingStartupStep(timeoutNanoseconds: startupTimeout)
        step = startup
        Task { @MainActor in
            guard generation == current, state.phase == .starting else { return }
            let error = await startup.run(onTimeout: { self.speech.abort() }) {
                guard self.generation == current, !Task.isCancelled else { throw CancellationError() }
                try await self.speech.start(locale: self.locale, automatic: choice == "auto",
                                            localOnly: localOnly, destination: destination, terms: terms)
            }
            guard generation == current, !closing else { return }
            step = nil
            if let error {
                if !(error is RecordingStartupStep.StartupError) { speech.abort() }
                generation += 1
                message = error.localizedDescription
                state.failStart(resumable: true)
                return
            }
            startedOnce = true
            state.start()
            message = ""
            clock = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    guard let self, self.generation == current, self.state.phase == .recording else { return }
                    record.duration = self.elapsed
                    store.checkpoint()
                }
            }
        }
    }

    func pause(interruption: String? = nil) async {
        guard !closing, let record, state.phase == .recording || state.phase == .starting else { return }
        closing = true
        await drain(interruption: interruption)
        record.duration = elapsed
        store?.save()
        message = interruption ?? "已暂停"
        closing = false
    }

    private func drain(interruption: String?) async {
        clock?.cancel()
        if state.phase == .starting {
            generation += 1
            step?.cancel()
            step = nil
            speech.abort()
        } else if state.phase == .recording {
            state.pause()
            await speech.stop()
            generation += 1
        }
        if interruption != nil { state.interrupt() } else { state.pause() }
        level = 0
    }

    func closeWindow() async {
        hideOverlay()
        while closing {
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
        }
        if record != nil { _ = await finish(interrupted: true) }
    }

    func prepareForQuit() async -> Bool {
        while closing {
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return false }
        }
        if record == nil { return store?.save() ?? true }
        return await finish(interrupted: true, releasingOnFailure: false)
    }

    func finish(interrupted: Bool = false, releasingOnFailure: Bool = true) async -> Bool {
        guard !closing else { return false }
        guard let record, let store else { return true }
        closing = true
        defer { closing = false }
        message = "正在保存最后的字幕…"
        await drain(interruption: nil)
        if !startedOnce && rows.count == initialCount {
            if let prior = initialMetadata {
                record.sourceLocale = prior.source
                record.targetLocale = prior.target
                record.audioEnabled = prior.audio || !AudioArchive.clips(record.id).isEmpty
                guard store.finish(record, elapsed: baseline, interrupted: prior.unfinished, releasingOnFailure: releasingOnFailure && interrupted) else { return false }
            } else if !FileManager.default.fileExists(atPath: AudioArchive.folder(record.id).path) {
                guard store.discardEmptyStart(record) else {
                    self.record = nil
                    state.reset()
                    message = "清理空课堂失败，请重试保存。"
                    return false
                }
            } else {
                guard store.finish(record, elapsed: baseline, interrupted: true, releasingOnFailure: releasingOnFailure && interrupted) else { return false }
            }
            queue?.cancelAll()
            pending.removeAll()
            hideOverlay()
            visible = false
            self.record = nil
            state.end()
            return true
        }
        record.duration = elapsed
        store.save()
        if !interrupted {
            for _ in 0..<40 where !pending.isEmpty {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { break }
            }
        }
        queue?.cancelAll()
        pending.removeAll()
        generation += 1
        guard store.finish(record, elapsed: elapsed, interrupted: interrupted, releasingOnFailure: releasingOnFailure && interrupted) else {
            message = "保存失败，请先导出或重试结束。"
            return false
        }
        state.end()
        hideOverlay()
        visible = false
        self.record = nil
        return true
    }

    private func append(_ line: CaptionTimeline.Line) {
        guard let record else { return }
        var segment = TranscriptSegment(original: line.text, isFinal: line.confirmed)
        segment.offset = line.offset
        segment.clip = clip
        positions[segment.id] = rows.count
        rows.append(segment)
        store?.append(segment, to: record)
        if line.confirmed { retry(segment) }
    }

    func retry(_ row: TranscriptSegment) {
        guard let record, !pending.contains(row.id), let i = positions[row.id] else { return }
        guard #available(macOS 15, *) else { message = "macOS 14 仅支持转写。系统翻译需要 macOS 15 或更高版本。"; return }
        rows[i].isFinal = true
        store?.update(rows[i], in: record)
        pending.insert(row.id)
        queue?.submit(.init(kind: .final, text: row.original, cue: "", revision: 1,
                             generation: generation, segmentID: row.id) { [weak self, weak record] response in
            guard let self, let record, self.record?.id == record.id,
                  let index = self.positions[row.id], self.rows[index].original == row.original else { return }
            self.pending.remove(row.id)
            self.rows[index].translated = response.translatedText
            self.store?.update(self.rows[index], in: record)
            self.refreshOverlay()
        })
    }

    func star(_ id: UUID) {
        guard let i = positions[id], let record else { return }
        rows[i].starred = rows[i].starred != true
        store?.update(rows[i], in: record)
    }

    private func hideOverlay() {
        #if os(macOS)
        overlay?.hideWindow()
        #endif
        visible = false
    }

    func refreshOverlay() {
        #if os(macOS)
        guard visible else { return }
        overlay?.render(rows: rows, preview: draft)
        #endif
    }

    func toggleOverlay() {
        #if os(iOS)
        visible.toggle()
        #else
        if overlay == nil { overlay = SubtitleWindowController() }
        visible = overlay?.window?.isVisible != true
        if visible { refreshOverlay(); overlay?.showWindow() }
        else { overlay?.hideWindow() }
        #endif
    }
}
