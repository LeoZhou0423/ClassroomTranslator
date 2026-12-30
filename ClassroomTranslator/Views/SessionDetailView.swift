import SwiftUI
import AVFoundation
import Speech

@MainActor
struct SessionDetailView: View {
    @Environment(HistoryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let record: TranscriptRecord
    var initialSearch = ""
    @State private var search = ""
    @State private var tab = "all"
    @State private var rows: [TranscriptSegment] = []
    @State private var player: AVAudioPlayer?
    @State private var rate: Float = 1
    @State private var message = ""
    @State private var removeAudio = false
    @State private var translation = TranslationManager()
    @State private var translating = false
    @State private var chapters: [StudyGuide.Chapter] = []
    @State private var playingID: UUID?
    @State private var followAudio = true
    @State private var playbackTask: Task<Void, Never>?
    @State private var selectedID: UUID?
    @State private var note = ""
    @State private var editing = false
    @State private var clips: [URL] = []
    @State private var task: SFSpeechRecognitionTask?
    @State private var revised = ""
    @State private var reviewing = false
    @State private var reviewTimeout: Task<Void, Never>?
    @State private var editTranslation = ""
    @State private var retryTask: Task<Void, Never>?
    @State private var audioRequest = UUID()

    private var canEdit: Bool { !record.damaged && store.activeID != record.id }
    private var filtered: [TranscriptSegment] {
        rows.filter { ($0.starred == true || tab != "stars") && $0.matches(search) }
    }
    private var terms: [String] { StudyGuide.glossary(record.course?.glossary) }

    private func buildOutline() {
        let captions = rows, vocabulary = terms
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                StudyGuide.chapters(captions, glossary: vocabulary)
            }.value
            if tab == "outline" { chapters = result }
        }
    }

    var body: some View {
        VStack {
            HStack {
                Text(record.title).font(.headline).lineLimit(1)
                Spacer()
                Button("导出") { ExportManager.exportSingle(record: record) }.disabled(record.damaged)
                Button("完成") { dismiss() }
            }
            if record.damaged {
                Text("旧记录无法解码，已保留原始数据。").foregroundStyle(.red)
                Button("另存原始数据") {
                    #if os(iOS)
                    ExportManager.share(record.segmentsData, name: "transcript.json")
                    #else
                    let panel = NSSavePanel()
                    panel.nameFieldStringValue = "transcript.json"
                    if panel.runModal() == .OK, let url = panel.url {
                        do { try record.segmentsData.write(to: url, options: .atomic) }
                        catch { message = error.localizedDescription }
                    }
                    #endif
                }
            } else {
                tools
                if !clips.isEmpty { playback }
                if reviewing {
                    HStack {
                        ProgressView().controlSize(.small)
                        Button("取消重新识别") { cancelReview() }
                    }
                }
                if let issue = store.issue { Text(issue).foregroundStyle(.red) }
                content
            }
            if !message.isEmpty { Text(message).foregroundStyle(.secondary).textSelection(.enabled) }
        }
        .padding()
        .toolbar {
            if canEdit && store.activeID == nil {
                NavigationLink("继续录音") { RecordingView(course: record.course, existing: record) }
            }
        }
        .onAppear {
            rows = record.segments
            search = rows.contains(where: { $0.matches(initialSearch) }) ? initialSearch : ""
            clips = AudioArchive.clips(record.id)
        }
        .onChange(of: tab) { _, value in
            if value == "outline" { buildOutline() }
        }
        .onDisappear {
            playbackTask?.cancel()
            player?.stop()
            cancelReview()
            translating = false
            playingID = nil
            player = nil
            retryTask?.cancel()
        }
        .modifier(TranslationSessionCompat(manager: translation, sourceLanguage: record.sourceLocale, targetLanguage: record.targetLocale))
        .confirmationDialog("永久删除此课堂的本机音频？文字将保留。", isPresented: $removeAudio, titleVisibility: .visible) {
            Button("删除音频", role: .destructive) {
                do {
                    guard canEdit else { return }
                    cancelReview()
                    playbackTask?.cancel()
                    player?.stop()
                    player = nil
                    playingID = nil
                    try AudioArchive.remove(record.id)
                    record.audioEnabled = false
                    clips = []
                    store.save()
                } catch { message = error.localizedDescription }
            }
        }
        .sheet(isPresented: $editing) {
            VStack(alignment: .leading) {
                Text("核对原文及译文").font(.headline)
                TextEditor(text: $revised).frame(height: 90)
                Text("修改原文后请同步核对译文，留空可重新翻译。").font(.caption)
                TextEditor(text: $editTranslation).frame(height: 80)
                TextField("笔记", text: $note)
                HStack {
                    Button("取消") { editing = false }
                    Spacer()
                    Button("保存") {
                        guard let id = selectedID else { return }
                        mutate(id) { entry in
                            entry.original = revised
                            entry.translated = editTranslation
                            entry.isFinal = true
                            entry.note = note
                        }
                        editing = false
                    }.disabled(revised.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }.padding().frame(maxWidth: 470)
        }
    }

    private var tools: some View {
        VStack {
            HStack {
                Picker("查看", selection: $tab) {
                    Text("全文").tag("all")
                    Text("重点").tag("stars")
                    Text("课堂提纲").tag("outline")
                    Text("术语").tag("terms")
                }.pickerStyle(.segmented).labelsHidden()
                if #available(macOS 15, *) {
                    Button(translating ? "停止补译" : "补译缺失句") { retry() }.disabled(!canEdit)
                }
            }
            HStack {
                TextField("查找原文、译文和笔记", text: $search).textFieldStyle(.roundedBorder)
                if canEdit {
                    Menu(record.course?.name ?? "归档到课程") {
                        ForEach(store.courses) { course in
                            Button(course.name) { record.course = course; store.save() }
                        }
                    }.frame(maxWidth: 170)
                }
            }
        }
    }

    private var playback: some View {
        HStack {
            Menu("回听录音") {
                ForEach(clips.indices, id: \.self) { i in
                    Button("第 \(i + 1) 段") { play(clips[i], from: 0) }
                }
            }
            Toggle("跟随", isOn: $followAudio)
            Button("−5 秒") { if let player { player.currentTime = max(0, player.currentTime - 5) } }
            Button("播放 / 暂停") {
                if let player {
                    if player.isPlaying {
                        player.pause()
                        playbackTask?.cancel()
                    } else if player.play(), let url = player.url {
                        follow(player, url: url)
                    } else { message = "无法继续播放。" }
                }
                else if let first = clips.first { play(first, from: 0) }
            }
            Button("+5 秒") { if let player { player.currentTime = min(player.duration, player.currentTime + 5) } }
            Picker("倍速", selection: $rate) {
                ForEach([Float(0.75), 1, 1.25, 1.5, 2], id: \.self) { speed in
                    Text("\(speed.formatted())×").tag(speed)
                }
            }.frame(width: 110).onChange(of: rate) { _, value in player?.rate = value }
            Spacer()
            Button("删除音频", role: .destructive) { removeAudio = true }.disabled(!canEdit)
        }
    }

    private var content: some View {
        ScrollViewReader { proxy in
            List {
                if tab == "outline" {
                    Text("本机提纲 · 按课堂顺序提取重复概念、术语和重点原句。点选可核对上下文。").font(.caption)
                    if chapters.isEmpty { Text("暂无可提取的定稿") }
                    ForEach(chapters) { chapter in
                        Button {
                            let id = chapter.id
                            search = ""
                            tab = "all"
                            Task { @MainActor in await Task.yield(); proxy.scrollTo(id, anchor: .center) }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("第 \(chapter.index) 节  \(chapter.keyword) · \(chapter.source.timestamp.formatted(date: .omitted, time: .shortened))").font(.headline)
                                Text(chapter.source.original)
                                if !chapter.source.translated.isEmpty { Text(chapter.source.translated).foregroundStyle(Color.accentColor) }
                                if let note = chapter.source.note, !note.isEmpty { Text(note).italic() }
                            }
                        }.buttonStyle(.plain)
                    }
                } else if tab == "terms" {
                    if terms.isEmpty { Text("在课程页添加术语后，可在这里查找例句。") }
                    ForEach(Array(Set(terms)).sorted(), id: \.self) { term in
                        Button("\(term) · \(rows.filter { $0.matches(term) }.count) 句") { search = term; tab = "all" }
                    }
                } else {
                    ForEach(filtered) { row in rowView(row).id(row.id) }
                }
            }
            .onChange(of: playingID) { _, id in
                if let id, followAudio, tab == "all", search.isEmpty { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    private func rowView(_ row: TranscriptSegment) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(row.timestamp.formatted(date: .omitted, time: .standard)).font(.caption)
                if !row.isFinal { Text("待核对").foregroundStyle(.orange) }
                Spacer()
                if let clip = row.clip, clips.contains(AudioArchive.url(record.id, clip)) {
                    Button("回听") { play(AudioArchive.url(record.id, clip), from: max(0, (row.offset ?? 0) - 1)) }
                    Button("重新识别") { recognize(row, clip: clip) }.disabled(!canEdit || reviewing)
                }
                Button("编辑") { openEditor(row) }.disabled(!canEdit)
                Button { mutate(row.id) { $0.starred.toggle() } } label: {
                    Image(systemName: row.starred == true ? "star.fill" : "star")
                }.disabled(!canEdit)
            }.buttonStyle(.borderless)
            Text(row.original).textSelection(.enabled)
            Text(row.translated.isEmpty ? "未翻译" : row.translated).foregroundStyle(Color.accentColor).textSelection(.enabled)
            if let note = row.note, !note.isEmpty { Text(note).font(.callout).textSelection(.enabled) }
        }.padding(.vertical, 6)
            .listRowBackground(playingID == row.id ? Color.accentColor.opacity(0.15) : Color.clear)
    }

    private func mutate(_ id: UUID, change: (CaptionEntry) -> Void) {
        guard canEdit, let index = rows.firstIndex(where: { $0.id == id }) else { return }
        do {
            try record.migrateLegacy()
            guard let entry = record.entries.first(where: { $0.id == id }) else { return }
            change(entry)
            rows[index] = entry.value
            store.save()
        } catch { message = error.localizedDescription }
    }

    private func openEditor(_ row: TranscriptSegment) {
        selectedID = row.id
        revised = row.original
        editTranslation = row.translated
        note = row.note ?? ""
        editing = true
    }

    private func retry() {
        if translating { retryTask?.cancel(); return }
        translating = true
        retryTask = Task { @MainActor in
            defer { translating = false }
            for row in rows where row.translated.isEmpty && row.isFinal {
                guard !Task.isCancelled else { break }
                let text = await translation.translate(row.original)
                guard !Task.isCancelled else { break }
                if text.isEmpty { message = translation.lastErrorMessage; break }
                mutate(row.id) { if $0.original == row.original && $0.translated.isEmpty { $0.translated = text } }
            }
        }
    }

    private func play(_ url: URL, from offset: TimeInterval) {
        do {
            player?.stop()
            let audio = try AVAudioPlayer(contentsOf: url)
            audio.enableRate = true
            audio.rate = rate
            audio.currentTime = offset
            player = audio
            guard audio.play() else {
                message = "无法播放该音频。"
                return
            }
            follow(audio, url: url)
        } catch { message = error.localizedDescription }
    }

    private func follow(_ audio: AVAudioPlayer, url: URL) {
        playbackTask?.cancel()
        guard let clip = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { return }
        playbackTask = Task { @MainActor in
            while !Task.isCancelled && audio.isPlaying {
                let id = StudyGuide.activeRow(in: rows, clip: clip, at: audio.currentTime)
                if id != playingID { playingID = id }
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            }
            if !Task.isCancelled { playingID = nil }
        }
    }

    private func cancelReview() {
        audioRequest = UUID()
        reviewTimeout?.cancel()
        reviewTimeout = nil
        task?.cancel()
        task = nil
        reviewing = false
    }

    private func recognize(_ row: TranscriptSegment, clip: UUID) {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            message = "请在系统设置中允许语音识别。"
            return
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: record.sourceLocale ?? "en-GB")),
              recognizer.supportsOnDeviceRecognition else { message = "此语言的本机识别不可用。"; return }
        do {
            let file = try AVAudioFile(forReading: AudioArchive.url(record.id, clip))
            let sr = file.processingFormat.sampleRate
            let start = row.offset ?? 0
            let next = rows.first { $0.clip == clip && ($0.offset ?? 0) > start }?.offset ?? start + 25
            guard start.isFinite, start >= 0, start * sr < Double(file.length), next > start else {
                message = "此句没有可用的音频片段。"
                return
            }
            file.framePosition = AVAudioFramePosition(start * sr)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(min(30, next - start) * sr)) else { return }
            try file.read(into: buffer)
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = false
            let id = UUID()
            audioRequest = id
            reviewing = true
            message = ""
            reviewTimeout = Task { @MainActor in
                do { try await Task.sleep(for: .seconds(45)) } catch { return }
                guard audioRequest == id else { return }
                cancelReview()
                message = "重新识别超时，请重试。"
            }
            task = recognizer.recognitionTask(with: request) { result, error in
                Task { @MainActor in
                    guard audioRequest == id else { return }
                    if let result, result.isFinal {
                        cancelReview()
                        guard canEdit, !editing, let latest = rows.first(where: { $0.id == row.id }),
                              latest.original == row.original else {
                            message = "这条字幕正在编辑或已更改，请重新选择。"
                            return
                        }
                        openEditor(latest)
                        revised = result.bestTranscription.formattedString
                        editTranslation = ""
                    } else if let error { cancelReview(); message = error.localizedDescription }
                }
            }
            request.append(buffer)
            request.endAudio()
        } catch { message = error.localizedDescription }
    }
}
