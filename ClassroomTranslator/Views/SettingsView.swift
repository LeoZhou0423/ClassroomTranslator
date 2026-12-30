import SwiftUI
import Speech

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    /// 主窗口传入；App 级 Settings 场景下为 nil，此时隐藏模型状态行
    var translationManager: TranslationManager?
    /// 下载按钮的即时反馈文案，避免“点了没反应”
    @State private var modelStatusMessage = ""
    
    @AppStorage("fontSize") private var fontSize: Double = 16
    @AppStorage("overlayOpacity") private var overlayOpacity: Double = 0.85
    @AppStorage("recognitionLanguage") private var recognitionLanguage: String = "auto"
    @AppStorage("translationTarget") private var translationTarget: String = "zh-Hans"
    @AppStorage("autoScroll") private var autoScroll: Bool = true
    @AppStorage("appLanguage") private var appLanguage: String = "zh-Hans"
    
    @AppStorage("localOnly") private var localOnly = true
    @AppStorage("archive") private var archive = false
    @AppStorage("audioRetention") private var retention = 0
    @State private var proposedRetention = 0
    @State private var confirmRetention = false
    @AppStorage("overlayBlur") private var overlayBlur = false
    @AppStorage("clickThrough") private var clickThrough = false
    @AppStorage("overlayLocked") private var locked = false
    @AppStorage("overlayMode") private var overlayMode = "bilingual"
    
    /// English accent options
    private let englishAccents: [(name: String, code: String)] = [
        ("Auto (detect while recording)", "auto"),
        ("🇺🇸 English (US) - American", "en-US"),
        ("🇬🇧 English (UK) - British", "en-GB"),
        ("🇦🇺 English (AU) - Australian", "en-AU"),
        ("🇳🇿 English (NZ) - New Zealand", "en-NZ"),
        ("🇮🇪 English (IE) - Irish", "en-IE"),
        ("🇿🇦 English (ZA) - South African", "en-ZA"),
        ("🇨🇦 English (CA) - Canadian", "en-CA"),
        
        // 亚洲地区英语口音
        ("🇮🇳 English (IN) - Indian", "en-IN"),
        ("🇵🇭 English (PH) - Filipino", "en-PH"),
        ("🇸🇬 English (SG) - Singaporean", "en-SG"),
        ("🇲🇾 English (MY) - Malaysian", "en-MY"),
        
        // 日韩地区
        ("🇯🇵 English (JP) - Japanese", "en-JP"),
        ("🇰🇷 English (KR) - Korean", "en-KR"),
        
        // 中东地区
        ("🇦🇪 English (AE) - UAE", "en-AE"),
        ("🇸🇦 English (SA) - Saudi", "en-SA"),
        ("🇮🇱 English (IL) - Israeli", "en-IL"),
        ("🇹🇷 English (TR) - Turkish", "en-TR"),
        ("🇪🇬 English (EG) - Egyptian", "en-EG"),
        ("🇶🇦 English (QA) - Qatari", "en-QA"),
        ("🇰🇼 English (KW) - Kuwaiti", "en-KW"),
        ("🇧🇭 English (BH) - Bahraini", "en-BH"),
        ("🇴🇲 English (OM) - Omani", "en-OM"),
        ("🇯🇴 English (JO) - Jordanian", "en-JO"),
        ("🇱🇧 English (LB) - Lebanese", "en-LB"),
    ]
    
    /// Other languages
    private let otherLanguages: [(name: String, code: String)] = [
        ("中文 (Mandarin)", "zh-Hans"),
        ("日本語 (Japanese)", "ja-JP"),
        ("한국어 (Korean)", "ko-KR"),
        ("हिन्दी (Hindi)", "hi-IN"),
        ("العربية (Arabic)", "ar-SA"),
        ("Türkçe (Turkish)", "tr-TR"),
        ("Bahasa Indonesia", "id-ID"),
    ]
    
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Settings")
                    .font(.headline)
                
                Spacer()
                
                Button("Done") {
                    dismiss()
                }
                .buttonStyle(.bordered)
            }
            .padding()
            
            Divider()
            
            Form {
                Section("App Language") {
                    Picker("Language", selection: $appLanguage) {
                        Text("中文").tag("zh-Hans")
                        Text("English").tag("en")
                        Text("Follow System").tag("system")
                    }
                    .onChange(of: appLanguage) { _, _ in
                        Task { @MainActor in
                            ClassroomTranslatorApp.applyAppLanguage()
                        }
                    }
                    Text("Restart the app to apply the language change.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Section("Subtitle Display") {
                    HStack {
                        Text("Font Size")
                        Spacer()
                        Text("\(Int(fontSize))pt")
                            .foregroundColor(.secondary)
                    }
                    Slider(value: $fontSize, in: 12...36, step: 2)
                    
                    HStack {
                        Text("Overlay Opacity")
                        Spacer()
                        Text("\(Int(overlayOpacity * 100))%")
                            .foregroundColor(.secondary)
                    }
                    Slider(value: $overlayOpacity, in: 0.3...1.0, step: 0.05)
                    
                    Toggle("Auto Scroll", isOn: $autoScroll)
                }
                
                Section("Speech Recognition - Teacher's Accent") {
                    Picker("默认识别语言", selection: $recognitionLanguage) {
                        ForEach(englishAccents + otherLanguages, id: \.code) { accent in
                            Text(accent.name).tag(accent.code)
                        }
                    }
                    Text("自动模式使用单路识别，识别到的教师口音将在停顿时应用并保存到本课程。")
                    Toggle("仅使用设备端语音识别", isOn: $localOnly)
                    Text(localOnly ? "当前语言不支持本地识别时会停止启动。" : "系统可能将课堂音频发送至 Apple 进行识别。")
                    Toggle("保存本机回听音频", isOn: $archive)
                    Text("请先获得录音许可。音频存入本机应用支持目录，可在课堂详情删除。")
                    Picker("本机音频保留期限", selection: Binding(get: { retention }, set: { value in
                        if value == 0 { retention = 0 }
                        else { proposedRetention = value; confirmRetention = true }
                    })) {
                        Text("不自动删除").tag(0)
                        ForEach([7, 30, 90], id: \.self) { days in Text("\(days) 天").tag(days) }
                    }
                    .confirmationDialog("下次启动时永久清理超过 \(proposedRetention) 天的课堂音频？", isPresented: $confirmRetention, titleVisibility: .visible) {
                        Button("确认开启自动清理", role: .destructive) { retention = proposedRetention }
                        Button("取消", role: .cancel) {}
                    } message: {
                        Text("包含此前保存的音频。不会删除文字、未结束的课堂或回收站中的音频。")
                    }
                }
                Section("悬浮字幕") {
                    Picker("内容", selection: $overlayMode) {
                        Text("精简").tag("compact")
                        Text("双语").tag("bilingual")
                        Text("阅读").tag("reading")
                    }
                    Toggle("背景模糊", isOn: $overlayBlur)
                    Toggle("锁定位置", isOn: $locked)
                    #if os(iOS)
                    Toggle("触控穿透", isOn: $clickThrough)
                    Text("字幕可在应用内拖动。使用 iPad 多任务窗口可与课件并排显示。")
                    #else
                    Toggle("鼠标穿透", isOn: $clickThrough)
                    #endif
                }
                Section("Translation") {
                    if #unavailable(macOS 15) { Text("本系统仅支持原文转写。系统翻译需要 macOS 15 或更高版本。") }
                    Picker("Target Language", selection: $translationTarget) {
                        Text("中文 (Simplified)").tag("zh-Hans")
                        Text("中文 (Traditional)").tag("zh-Hant")
                        Text("日本語").tag("ja-JP")
                        Text("한국어").tag("ko-KR")
                        Text("English").tag("en-GB")
                        Text("العربية").tag("ar-SA")
                        Text("Türkçe").tag("tr-TR")
                    }
                    
                    if #available(macOS 15, *), let manager = translationManager {
                        HStack {
                            Text("Model Status")
                            Spacer()
                            Text(modelStatusText(manager.modelReady))
                                .foregroundColor(.secondary)
                        }
                        
                        Button("Download Language Models") {
                            startModelDownload(manager)
                        }
                        .buttonStyle(.bordered)
                        .disabled(manager.modelReady == true)
                        
                        #if os(iOS)
                        if !manager.hasSession { Text("请在系统翻译 App 中下载所需语言。") }
                        #else
                        if !manager.hasSession {
                            Button("Download Language Packs in System Settings…") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.localization") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .buttonStyle(.link)
                        }
                        
                        #endif
                        if !modelStatusMessage.isEmpty {
                            Text(modelStatusMessage)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        
                        Text("Models download in the background. You can also pre-download them in the Translate app.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                
                Section("About") {
                    HStack {
                        Text("Version")
                        Spacer()
                        Text("1.0.0")
                            .foregroundColor(.secondary)
                    }
                    
                    HStack {
                        Text("Speech Engine")
                        Spacer()
                        Text("Apple SFSpeechRecognizer")
                            .foregroundColor(.secondary)
                    }
                    
                    HStack {
                        Text("Supported Accents")
                        Spacer()
                        Text("\(SFSpeechRecognizer.supportedLocales().filter { $0.language.languageCode?.identifier == "en" }.count) accents")
                            .foregroundColor(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
        }
        #if os(macOS)
        .frame(minWidth: 450, minHeight: 550)
        #endif
        .task(id: translationManager?.hasSession) {
            await translationManager?.refreshModelStatus()
        }
    }
    
    private func modelStatusText(_ ready: Bool?) -> String {
        if ready == true { return String(localized: "Ready") }
        if ready == false { return "暂不可用，请检查语言包或重试" }
        return String(localized: "Checking…")
    }
    
    private func startModelDownload(_ manager: TranslationManager) {
        // 会话缺失时：先失效重来一份，等系统重新下发，再下载
        guard manager.hasSession else {
            modelStatusMessage = String(localized: "Getting the translation session…")
            manager.requestSessionRefresh()
            Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard manager.hasSession else {
                    modelStatusMessage = String(localized: "Still no translation session. Please download the language packs in System Settings or the Translate app.")
                    return
                }
                await doDownload(manager)
            }
            return
        }
        Task { await doDownload(manager) }
    }

    private func doDownload(_ manager: TranslationManager) async {
        modelStatusMessage = String(localized: "Requesting model download…")
        let ready = await manager.downloadModels()
        if ready {
            modelStatusMessage = String(localized: "Models are ready.")
        } else {
            modelStatusMessage = String(localized: "Model download is unavailable. Please download the translation languages in System Settings or the Translate app.")
        }
    }
}
