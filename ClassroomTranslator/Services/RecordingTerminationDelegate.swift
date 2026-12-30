import AppKit

/// The WindowGroup disappearance callback alone cannot delay Command-Q.
@MainActor
final class RecordingTerminationDelegate: NSObject, NSApplicationDelegate {
    static weak var current: RecordingSession?
    private var waiting = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !waiting else { return .terminateLater }
        guard let session = Self.current, session.record != nil else { return .terminateNow }
        waiting = true
        Task { @MainActor in
            let saved = await session.prepareForQuit()
            if !saved {
                let alert = NSAlert()
                alert.messageText = "课堂未能保存，已取消退出"
                alert.informativeText = "请重试保存或导出课堂，再退出应用。"
                alert.runModal()
            }
            waiting = false
            sender.reply(toApplicationShouldTerminate: saved)
        }
        return .terminateLater
    }
}
