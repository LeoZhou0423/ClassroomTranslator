import UIKit

@MainActor
enum ExportManager {
    static func exportSingle(record: TranscriptRecord) { exportBatch(records: [record]) }
    static func exportBatch(records: [TranscriptRecord]) {
        let content = records.sorted { $0.date < $1.date }.map {
            "\($0.title)\n\($0.date.formatted()) · \(Int($0.duration)) 秒\n\n\($0.bilingualTranscript)"
        }.joined(separator: "\n\n─────────────────\n\n")
        share(Data(content.utf8), name: "LingoClass-\(Int(Date().timeIntervalSince1970)).txt")
    }

    static func share(_ data: Data, name: String) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
              var host = scene.keyWindow?.rootViewController else { return }
        while let next = host.presentedViewController { host = next }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent(name)
            try data.write(to: url, options: .atomic)
            let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            sheet.popoverPresentationController?.sourceView = host.view
            sheet.popoverPresentationController?.sourceRect = CGRect(x: host.view.bounds.midX, y: host.view.bounds.midY, width: 1, height: 1)
            sheet.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: directory) }
            host.present(sheet, animated: true)
        } catch {
            let alert = UIAlertController(title: "导出失败", message: error.localizedDescription, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "好", style: .default))
            host.present(alert, animated: true)
        }
    }
}
