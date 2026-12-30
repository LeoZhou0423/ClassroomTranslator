import SwiftUI
import UIKit
import OSLog

@main
@MainActor
struct ClassroomTranslatorApp: App {
    @State private var store = HistoryStore()
    init() { Self.applyAppLanguage() }

    static func applyAppLanguage() {
        let defaults = UserDefaults.standard
        let language = defaults.string(forKey: "appLanguage") ?? "zh-Hans"
        if language == "system" { defaults.removeObject(forKey: "AppleLanguages") }
        else { defaults.set([language], forKey: "AppleLanguages") }
    }

    var body: some Scene {
        WindowGroup {
            HomeView().environment(store)
                .onChange(of: store.activeID) { _, id in
                    UIApplication.shared.isIdleTimerDisabled = id != nil
                }
        }
    }
}

enum StartupLog {
    static func mark(_ event: String) {
        Logger(subsystem: "com.lingoclass.nativepad", category: "startup").debug("\(event)")
    }
}

struct PadFloatingCaptions: View {
    let session: RecordingSession
    @AppStorage("overlayMode") private var mode = "bilingual"
    @AppStorage("overlayOpacity") private var opacity = 0.85
    @AppStorage("fontSize") private var size = 16.0
    @AppStorage("overlayBlur") private var blur = false
    @AppStorage("overlayLocked") private var locked = false
    @AppStorage("clickThrough") private var passThrough = false
    @State private var position = CGSize.zero
    @GestureState private var dragging = CGSize.zero

    var body: some View {
        GeometryReader { box in
            let width = max(1, min(box.size.width - 20, 560))
            let height = max(1, min(box.size.height - 120, mode == "reading" ? 320 : 190))
            let x = max(0, (box.size.width - width) / 2)
            let y = max(0, (box.size.height - height) / 2 - 60)
            VStack(spacing: 6) {
                Capsule().fill(.white.opacity(0.5)).frame(width: 48, height: 5)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(session.rows.suffix(mode == "reading" ? 30 : 2)) { row in
                                if mode != "compact" || row.translated.isEmpty { Text(row.original) }
                                if !row.translated.isEmpty { Text(row.translated).bold() }
                            }
                            Text(session.draft).foregroundStyle(.yellow)
                            Color.clear.frame(height: 1).id("end")
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .onAppear { proxy.scrollTo("end", anchor: .bottom) }
                    .onChange(of: session.draft) { _, _ in
                        if mode != "reading" { proxy.scrollTo("end", anchor: .bottom) }
                    }
                    .onChange(of: session.rows.count) { _, _ in
                        if mode != "reading" { proxy.scrollTo("end", anchor: .bottom) }
                    }
                }
            }
            .font(.system(size: size + 2)).foregroundStyle(.white).padding()
            .frame(width: width, height: height)
            .background { if blur { Rectangle().fill(.ultraThinMaterial) } }
            .background(.black.opacity(opacity)).clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(alignment: .top) {
                if !locked {
                    Color.clear.frame(height: 34).contentShape(Rectangle())
                        .gesture(DragGesture().updating($dragging) { drag, value, _ in value = drag.translation }
                            .onEnded { drag in
                                position.width = max(-x, min(x, position.width + drag.translation.width))
                                position.height = max(-y, min(y, position.height + drag.translation.height))
                            })
                }
            }
            .position(x: box.size.width / 2 + max(-x, min(x, position.width + dragging.width)),
                      y: box.size.height / 2 + max(-y, min(y, position.height + dragging.height)))
        }.allowsHitTesting(!passThrough)
    }
}
