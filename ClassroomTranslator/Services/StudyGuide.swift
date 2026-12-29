import Foundation
import NaturalLanguage

/// Local extractive outline. Every selection keeps the source identity, so
/// readers can inspect the exact wording without a separate cloud request.
enum StudyGuide {
    struct Chapter: Identifiable {
        let index: Int
        let keyword: String
        let source: TranscriptSegment
        var id: UUID { source.id }
    }

    static func glossary(_ raw: String?) -> [String] {
        var seen = Set<String>()
        return (raw ?? "").components(separatedBy: CharacterSet(charactersIn: ",，\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    static func chapters(_ rows: [TranscriptSegment], glossary: [String]) -> [Chapter] {
        let confirmed = rows.filter { $0.isFinal && !$0.original.isEmpty }
        guard !confirmed.isEmpty else { return [] }
        let tokenizer = NLTokenizer(unit: .word)
        let ignored = Set(["the", "and", "that", "this", "with", "for", "what", "you", "was", "are", "have", "from", "will", "just", "about", "really", "your", "all", "our", "here", "there", "then", "they", "but", "can", "when", "how", "going", "into", "would", "like", "就是", "我们", "这个", "然后", "一个"])
        let width = max(4, (confirmed.count + 9) / 10)
        var result: [Chapter] = []
        for start in stride(from: 0, to: confirmed.count, by: width) {
            let section = confirmed[start..<min(start + width, confirmed.count)]
            var frequency: [String: Int] = [:]
            var words: [UUID: Set<String>] = [:]
            for row in section {
                let text = row.original.lowercased()
                tokenizer.string = text
                var unique = Set<String>()
                tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
                    let token = String(text[range])
                    if token.count >= 2 && !ignored.contains(token) { unique.insert(token) }
                    return true
                }
                for word in unique { frequency[word, default: 0] += 1 }
                words[row.id] = unique
            }
            var best = section[section.startIndex]
            var bestScore = -Double.infinity
            var label = ""
            for row in section {
                let tokens = words[row.id] ?? []
                let courseTerm = glossary.first { row.original.localizedCaseInsensitiveContains($0) }
                let recurring = tokens.filter { frequency[$0, default: 0] > 1 }.sorted {
                    let a = frequency[$0, default: 0], b = frequency[$1, default: 0]
                    return a == b ? $0 < $1 : a > b
                }
                var score = Double(recurring.prefix(5).reduce(0) { $0 + frequency[$1, default: 0] }) / Double(section.count)
                if row.starred == true { score += 8 }
                if row.note?.isEmpty == false { score += 5 }
                if courseTerm != nil { score += 3 }
                if row.original.count < 12 { score -= 1 }
                if score > bestScore {
                    best = row
                    bestScore = score
                    label = courseTerm ?? recurring.first ?? ""
                }
            }
            result.append(.init(index: result.count + 1, keyword: label, source: best))
        }
        return result
    }

    static func activeRow(in rows: [TranscriptSegment], clip: UUID, at seconds: Double) -> UUID? {
        rows.last { $0.clip == clip && ($0.offset ?? .infinity) <= seconds }?.id
    }
}
