import Foundation

struct LyricLine: Codable, Equatable {
    let time: Double   // segundos
    let text: String
}

enum LRC {
    private static let tag = try! NSRegularExpression(
        pattern: #"\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]"#)

    /// Convierte "[01:02.50] texto" en líneas ordenadas por tiempo.
    static func parse(_ source: String) -> [LyricLine] {
        var result: [LyricLine] = []
        for raw in source.components(separatedBy: .newlines) {
            let ns = raw as NSString
            let matches = tag.matches(in: raw, range: NSRange(location: 0, length: ns.length))
            guard let last = matches.last else { continue }
            let text = ns.substring(from: last.range.location + last.range.length)
                .trimmingCharacters(in: .whitespaces)
            for match in matches {
                let minutes = Double(ns.substring(with: match.range(at: 1))) ?? 0
                let seconds = Double(ns.substring(with: match.range(at: 2))) ?? 0
                var fraction = 0.0
                if match.range(at: 3).location != NSNotFound {
                    fraction = Double("0." + ns.substring(with: match.range(at: 3))) ?? 0
                }
                result.append(LyricLine(time: minutes * 60 + seconds + fraction, text: text))
            }
        }
        return result.sorted { $0.time < $1.time }
    }

    /// Índice de la línea que suena en `position`, o nil antes de la primera.
    static func index(in lines: [LyricLine], at position: Double) -> Int? {
        var low = 0
        var high = lines.count
        while low < high {
            let mid = (low + high) / 2
            if lines[mid].time <= position { low = mid + 1 } else { high = mid }
        }
        return low == 0 ? nil : low - 1
    }
}
