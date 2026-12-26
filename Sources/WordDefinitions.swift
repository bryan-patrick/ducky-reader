import Foundation

struct WordDefinition: Equatable {
    let word: String
    let definition: String
    var chunkID = 0
    var key: String { FrenchWords.key(word) }
    var line: String { "\(word) — \(definition)" }
}

enum FrenchWords {
    private static let pattern = try! NSRegularExpression(pattern: "[\\p{L}\\p{M}]+(?:['’\\-][\\p{L}\\p{M}]+)*")
    static func key(_ word: String) -> String {
        word.precomposedStringWithCanonicalMapping.lowercased().replacingOccurrences(of: "’", with: "'")
    }
    static func tokens(in text: String) -> [String] {
        let range = NSRange(text.startIndex..., in: text)
        return pattern.matches(in: text, range: range).compactMap { match in
            guard let range = Range(match.range, in: text) else { return nil }
            return String(text[range])
        }
    }
    static func extract(_ text: String) -> [String] {
        var seen = Set<String>()
        return tokens(in: text).filter { seen.insert(key($0)).inserted }
    }
}

final class WorkCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}
