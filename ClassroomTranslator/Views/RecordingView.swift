import SwiftUI
import Speech
import AVFoundation

@MainActor
struct RecordingView: View {
    @Environment(HistoryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let course: Course?
    var existing: TranscriptRecord? = nil
    var immediate = false
    @State private var session = RecordingSession()
    @State private var mic = MicrophoneCheck()
    @State private var choice = "auto"
    @State private var initialized = false
    @State private var settings = false
    @State private var history = false
    @State private var following = true
    @State private var unseen = 0
    @State private var frozen = false
    @State private var frozenRows: [TranscriptSegment] = []
    @AppStorage("translationTarget") private var target = "zh-Hans"
    @AppStorage("recognitionLanguage") private var defaultLocale = "auto"
    @AppStorage("localOnly") private var localOnly = true
    @AppStorage("archive") private var archive = false
    @AppStorage("autoScroll") private var autoScroll = true
    @AppStorage("fontSize") private var fontSize = 16.0
    @AppStorage("readingMode") private var readingMode = "bilingual"
    private var locale: String { SpeechManager.resolved(choice, preferred: course?.preferredLocale) }
    private var phase: RecordingSessionState.Phase { session.state.phase }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: finish) { Image(systemName: "chevron.left") }.help("结束并返回")
                Text(course?.name ?? "快速录音").font(.headline).lineLimit(1)
                Spacer()
                Picker("识别", selection: $choice) {
                    Text("自动 · 英语").tag("auto")
                    ForEach(availableLanguages, id: \.self) { code in
                        Text(Locale.current.localizedString(forIdentifier: code) ?? code).tag(code)
                    }
                }.frame(maxWidth: 210).disabled(session.startedOnce || phase == .starting || session.closing || existing != nil)
                Button { history = true } label: { Image(systemName: "clock") }.help("历史记录")
                Button { settings = true } label: { Image(systemName: "gear") }.help("设置")
            }.padding()
            Divider()
            HStack {
                Text((phase == .recording || phase == .starting ? session.deviceOnly : localOnly) ? "仅设备端识别" : "允许 Apple 联网识别")
                if phase == .recording { Text(session.savingAudio ? "保存音频" : "仅保存文字") }
                Text(session.startedOnce ? session.locale : locale)
                Text("→ \(session.record?.targetLocale ?? target)")
                Spacer()
                if !session.pending.isEmpty { Text("待译 \(session.pending.count) 句") }
                if session.record != nil, let date = store.lastSaved {
                    Text("保存于 \(date.formatted(date: .omitted, time: .standard))")
                }
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal).padding(.vertical, 6)
            if #unavailable(macOS 15) { Text("本系统仅支持转写。系统翻译需要 macOS 15 或更高版本。") }
            if phase == .idle {
                VStack(spacing: 10) {
                    Text(AVCaptureDevice.default(for: .audio)?.localizedName ?? "未检测到麦克风")
                    Text(SFSpeechRecognizer(locale: Locale(identifier: locale))?.supportsOnDeviceRecognition == true
                         ? "支持设备端识别" : "当前语言的设备端识别不可用")
                    HStack {
                        Button(mic.active ? "停止试音" : "试音 3 秒") {
                            if mic.active { mic.stop() } else { mic.start() }
                        }.disabled(store.activeID != nil)
                        ProgressView(value: Double(min(1, mic.peak * 4))).frame(width: 100)
                        Text(mic.status)
                    }
                    Toggle("保存本机音频以供回听", isOn: $archive)
                    Text("请先获得录音许可。").font(.caption)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                feed
            }
            if !session.message.isEmpty { Text(session.message).font(.callout).textSelection(.enabled) }
            if !session.audioError.isEmpty { Text(session.audioError).foregroundStyle(.orange) }
            if !session.translation.lastErrorMessage.isEmpty { Text(session.translation.lastErrorMessage).font(.caption) }
            if let issue = store.issue {
                HStack {
                    Text(issue).foregroundStyle(.red)
                    Button("重试保存") { store.save(refresh: true) }
                    if let record = session.record { Button("导出") { ExportManager.exportSingle(record: record) } }
                }
            }
            Divider()
            controls
        }
        #if os(iOS)
        .overlay { if session.visible { PadFloatingCaptions(session: session) } }
        .interactiveDismissDisabled(session.record != nil)
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
            if let reason = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
               reason == AVAudioSession.InterruptionType.began.rawValue {
                mic.stop()
                Task { await session.pause(interruption: "录音被系统中断，请确认后继续。") }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { note in
            if let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
               reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                mic.stop()
                Task { await session.pause(interruption: "音频设备已断开，请检查后继续。") }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            mic.stop()
            let background = UIApplication.shared.beginBackgroundTask(withName: "Finish classroom audio")
            Task { @MainActor in
                await session.pause(interruption: "应用进入后台，录音已暂停。")
                if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
            }
        }
        #else
        .frame(minWidth: 640, minHeight: 400)
        #endif
        .navigationBarBackButtonHidden(true)
        .modifier(TranslationSessionCompat(manager: session.translation,
                                           sourceLanguage: session.record == nil ? locale : session.locale,
                                           targetLanguage: session.record == nil ? target : session.target))
        .onAppear {
            guard !initialized else { return }
            initialized = true
            choice = existing?.sourceLocale ?? course?.accentCode ?? defaultLocale
            following = autoScroll
            if immediate { start() }
        }
        .onChange(of: autoScroll) { _, enabled in following = enabled && !frozen }
        .onDisappear {
            mic.stop()
            let active = session
            Task { await active.closeWindow() }
        }
        .sheet(isPresented: $settings, onDismiss: { session.refreshOverlay() }) {
            SettingsView(translationManager: session.translation)
        }
        .sheet(isPresented: $history) { HistoryView() }
    }

    private static let supported = Set(SFSpeechRecognizer.supportedLocales().map { $0.identifier.replacingOccurrences(of: "_", with: "-") })

    private var availableLanguages: [String] {
        var codes = Self.supported
        if choice != "auto" { codes.insert(choice) }
        return codes.sorted()
    }

    private var feed: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(frozen ? frozenRows : session.rows) { row in
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 5) {
                                if readingMode != "translated" || row.translated.isEmpty { Text(row.original).font(.system(size: fontSize)) }
                                if !row.translated.isEmpty && readingMode != "original" {
                                    Text(row.translated).font(.system(size: fontSize + 1)).foregroundStyle(Color.accentColor)
                                } else if row.translated.isEmpty && !session.pending.contains(row.id) {
                                    if #available(macOS 15, *) {
                                        Button(row.isFinal ? "未翻译 · 重试" : "未定稿 · 确认并翻译") { session.retry(row) }.font(.caption).disabled(frozen)
                                    } else if !row.isFinal {
                                        Text("未定稿 · 可在课后核对").font(.caption)
                                    }
                                }
                            }.textSelection(.enabled)
                            Spacer()
                            Button { session.star(row.id) } label: {
                                Image(systemName: row.starred == true ? "star.fill" : "star")
                            }.buttonStyle(.plain).help("标记重点").disabled(frozen)
                        }.id(row.id)
                    }
                    if !frozen { Text(session.draft).foregroundStyle(.secondary) }
                    Color.clear.frame(height: 1).id("tail")
                }.padding()
            }
            #if os(iOS)
            .onScrollPhaseChange { _, phase in
                if phase == .interacting || phase == .tracking { following = false }
            }
            #else
            .background(ScrollIntent { following = false })
            #endif
            .onChange(of: session.rows.count) { old, count in
                if following && !frozen { proxy.scrollTo("tail", anchor: .bottom) }
                else { unseen += max(0, count - old) }
            }
            .onChange(of: session.draft) { _, _ in
                if following && !frozen { proxy.scrollTo("tail", anchor: .bottom) }
            }
            .overlay(alignment: .bottomTrailing) {
                if !following || frozen {
                    Button("回到实时 · 新增 \(unseen) 句") {
                        frozen = false
                        frozenRows = []
                        following = true
                        unseen = 0
                        Task { @MainActor in await Task.yield(); proxy.scrollTo("tail", anchor: .bottom) }
                    }.buttonStyle(.borderedProminent).padding()
                }
            }
        }
    }

    private var controls: some View {
        HStack {
            Button { session.toggleOverlay() } label: { Image(systemName: "rectangle.on.rectangle") }.help("悬浮字幕")
            Picker("显示", selection: $readingMode) {
                Text("双语").tag("bilingual")
                Text("译文优先").tag("translated")
                Text("原文").tag("original")
            }.labelsHidden().frame(width: 110)
            Button {
                frozen.toggle()
                frozenRows = frozen ? session.rows : []
                following = false
            } label: { Image(systemName: frozen ? "lock.fill" : "lock.open") }.help("冻结阅读位置")
            Button { if let row = session.rows.last { session.star(row.id) } } label: {
                Image(systemName: "star")
            }.keyboardShortcut("m", modifiers: [.command, .shift]).help("标记最新一句")
            Spacer()
            if phase == .recording {
                ProgressView(value: Double(min(1, session.level * 4))).frame(width: 45)
            }
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(Duration.seconds(session.elapsed).formatted(.time(pattern: .hourMinuteSecond))).monospacedDigit()
            }
            if phase == .starting {
                ProgressView().controlSize(.small)
                Button("取消") { finish() }
            } else {
                if phase == .recording {
                    Button("暂停") { Task { await session.pause() } }
                } else {
                    Button(phase == .idle ? "开始录音" : "继续录音") { start() }.buttonStyle(.borderedProminent).disabled(mic.active)
                }
                if session.record != nil { Button("结束", role: .destructive, action: finish) }
            }
        }.padding(12).disabled(session.closing)
    }

    private func start() {
        if mic.active {
            mic.stop()
            return
        }
        session.start(store: store, course: course, existing: existing, choice: choice,
                      target: existing?.targetLocale ?? target, archive: archive, localOnly: localOnly)
    }

    private func finish() {
        Task { if await session.finish() { dismiss() } }
    }
}

#if os(macOS)
private struct ScrollIntent: NSViewRepresentable {
    let moved: () -> Void
    final class MonitorView: NSView {
        var monitor: Any?
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .leftMouseDragged]) { [weak view] event in
            if let view, view.window === event.window, view.bounds.contains(view.convert(event.locationInWindow, from: nil)) {
                moved()
            }
            return event
        }
        return view
    }
    func updateNSView(_ nsView: MonitorView, context: Context) {}
}
#endif
