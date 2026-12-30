import Foundation

/// Speech returns cumulative snapshots. A boundary is identified by audio time,
/// never by comparing the last words of two independent utterances.
struct CaptionTimeline {
    struct Word: Equatable {
        let text: String
        let start: Double
        let end: Double
    }
    struct Line: Equatable {
        let text: String
        let offset: Double
        let confirmed: Bool
    }
    private(set) var frontier = -1.0
    private(set) var draft: Line?
    private var latest: [Word] = []
    // Partial results may have no word timing until the recognizer finalizes.
    // Keep the committed ordinal within this recognition window as a fallback.
    private var committedCount = 0
    private var untimedPrefix = false

    mutating func ingest(_ words: [Word], final: Bool) -> [Line] {
        let usable = words.filter { !$0.text.isEmpty && $0.start.isFinite && $0.end.isFinite }
        if usable.isEmpty { return final ? flush(confirmed: true) : [] }
        if untimedPrefix || usable.allSatisfy({ $0.start == $0.end }) {
            latest = Array(usable.dropFirst(committedCount))
        } else {
            latest = usable.filter { $0.end > frontier + 0.001 }
        }
        var lines: [Line] = []
        var start = 0
        for index in latest.indices {
            let word = latest[index]
            let gap = index + 1 < latest.count && latest[index + 1].start - word.end >= 0.8
            let punctuation = word.text.last.map { ".!?。！？".contains($0) } ?? false
            if (index + 1 < latest.count && (gap || punctuation || index - start >= 35))
                || (final && index == latest.count - 1) {
                lines.append(line(Array(latest[start...index]), confirmed: true))
                committedCount += index - start + 1
                untimedPrefix = word.start == word.end
                frontier = word.end
                start = index + 1
            }
        }
        latest = Array(latest.dropFirst(start))
        draft = latest.isEmpty ? nil : line(latest, confirmed: false)
        return lines
    }

    mutating func flush(confirmed: Bool) -> [Line] {
        guard let last = latest.last else { return [] }
        let result = line(latest, confirmed: confirmed)
        committedCount += latest.count
        untimedPrefix = last.start == last.end
        frontier = last.end
        latest = []
        draft = nil
        return [result]
    }

    private func line(_ words: [Word], confirmed: Bool) -> Line {
        var text = ""
        for word in words {
            if !text.isEmpty, let first = word.text.first, !",.!?;:，。！？".contains(first),
               first.isASCII || text.last?.isASCII == true { text += " " }
            text += word.text
        }
        return Line(text: text, offset: words[0].start, confirmed: confirmed)
    }
}
