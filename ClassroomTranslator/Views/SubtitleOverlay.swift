import SwiftUI
import AppKit

@MainActor
final class SubtitleWindowController: NSWindowController {
    private let textView = NSTextView()
    private let blur = NSVisualEffectView()

    convenience init() {
        let window = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 200),
            styleMask: [.nonactivatingPanel, .titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )

        window.level = .floating
        window.isOpaque = false
        window.backgroundColor = NSColor.black.withAlphaComponent(0.7)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isRestorable = true
        window.identifier = NSUserInterfaceItemIdentifier("SubtitleOverlay")
        window.setFrameAutosaveName("SubtitleOverlayFrame")

        self.init(window: window)

        // 纯 AppKit 字幕视图：ScrollView + TextView，零 SwiftUI 参与
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.autoresizingMask = [.width, .height]

        textView.isEditable = false
        textView.isSelectable = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 0, height: 8)
        textView.textContainer?.widthTracksTextView = true

        scrollView.documentView = textView
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        let container = NSView(frame: window.contentView?.bounds ?? .zero)
        blur.frame = container.bounds
        blur.autoresizingMask = [.width, .height]
        scrollView.frame = container.bounds
        container.addSubview(blur)
        container.addSubview(scrollView)
        window.contentView = container

        window.center()
    }

    func render(rows: [TranscriptSegment], preview: String) {
        let settings = UserDefaults.standard
        let size = settings.double(forKey: "fontSize").clamped(to: 12...36, default: 16)
        let opacity = settings.double(forKey: "overlayOpacity").clamped(to: 0.3...1, default: 0.85)
        window?.backgroundColor = NSColor.black.withAlphaComponent(opacity)
        blur.isHidden = !settings.bool(forKey: "overlayBlur")
        blur.alphaValue = opacity
        window?.ignoresMouseEvents = settings.bool(forKey: "clickThrough")
        window?.isMovable = !settings.bool(forKey: "overlayLocked")
        let mode = settings.string(forKey: "overlayMode") ?? "bilingual"
        let output = NSMutableAttributedString(string: "")
        for row in rows.suffix(mode == "reading" ? 30 : 2) {
            if mode != "compact" || row.translated.isEmpty {
                output.append(NSAttributedString(string: row.original + "\n",
                    attributes: subtitleAttrs(fontSize: size, color: .white)))
            }
            if !row.translated.isEmpty {
                output.append(NSAttributedString(string: row.translated + "\n",
                    attributes: subtitleAttrs(fontSize: size + 2, color: .white)))
            }
        }
        output.append(NSAttributedString(string: preview, attributes: subtitleAttrs(fontSize: size, color: .systemYellow)))
        let follow = mode != "reading" || textView.visibleRect.maxY >= textView.bounds.maxY - 30
        textView.textStorage?.setAttributedString(output)
        if follow { scrollToBottom() }
    }

    func showWindow() {
        window?.orderFront(nil)
    }

    func hideWindow() {
        window?.orderOut(nil)
    }

    private func scrollToBottom() {
        DispatchQueue.main.async { [textView] in
            textView.scrollToEndOfDocument(nil)
        }
    }

    private func subtitleAttrs(fontSize: Double, color: NSColor) -> [NSAttributedString.Key: Any] {
        [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: color,
        ]
    }
}

private extension Double {
    func clamped(to range: ClosedRange<Double>, default defaultVal: Double) -> Double {
        guard self >= range.lowerBound && self <= range.upperBound else { return defaultVal }
        return self
    }
}
