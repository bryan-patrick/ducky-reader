import AppKit
import NaturalLanguage
import Vision

struct DuckyError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

final class LocalTranslator: @unchecked Sendable {
    private let handle: UnsafeMutableRawPointer
    private let lock = NSLock()

    init(directory: URL) throws {
        var error: UnsafeMutablePointer<CChar>?
        guard let handle = ducky_engine_create(directory.path, &error) else {
            defer { ducky_string_free(error) }
            throw DuckyError(error.map { String(cString: $0) } ?? "Unable to open the bundled translation model.")
        }
        self.handle = handle
    }

    deinit { ducky_engine_destroy(handle) }

    // The lock protects the shared native model and tokenizers across callers.
    func translate(_ text: String) throws -> String {
        lock.lock()
        defer { lock.unlock() }
        var error: UnsafeMutablePointer<CChar>?
        guard let output = ducky_engine_translate(handle, Self.normalize(text), &error) else {
            defer { ducky_string_free(error) }
            throw DuckyError(error.map { String(cString: $0) } ?? "Translation failed.")
        }
        defer { ducky_string_free(output) }
        return String(cString: output)
    }

    static func normalize(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "‘", with: "'")
            .replacingOccurrences(of: "“", with: "\"")
            .replacingOccurrences(of: "”", with: "\"")
            .replacingOccurrences(of: "…", with: "...")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct OCRLine {
    let text: String
    let bounds: CGRect
}

enum TextReader {
    static func recognize(_ image: CGImage) throws -> String {
        let request = makeRequest()
        try VNImageRequestHandler(cgImage: image).perform([request])
        return text(from: request)
    }

    static func recognize(_ buffer: CVPixelBuffer) throws -> String {
        let request = makeRequest()
        try VNImageRequestHandler(cvPixelBuffer: buffer).perform([request])
        return text(from: request)
    }

    private static func makeRequest() -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["fr-FR", "en-US"]
        request.automaticallyDetectsLanguage = true
        request.usesLanguageCorrection = true
        request.minimumTextHeight = 0.009
        return request
    }

    private static func text(from request: VNRecognizeTextRequest) -> String {
        let lines = (request.results ?? []).compactMap { observation -> OCRLine? in
            guard let result = observation.topCandidates(1).first, result.confidence >= 0.3 else { return nil }
            return OCRLine(text: result.string, bounds: observation.boundingBox)
        }
        return assemble(lines)
    }

    static func assemble(_ lines: [OCRLine]) -> String {
        // Group into rows before sorting left to right. Pairwise y-tolerance
        // comparators are not transitive and can scramble text on a busy screen.
        let sorted = lines.sorted { $0.bounds.midY > $1.bounds.midY }
        var rows: [[OCRLine]] = []
        for line in sorted {
            if let last = rows.last, let anchor = last.first,
               abs(anchor.bounds.midY - line.bounds.midY) < min(anchor.bounds.height, line.bounds.height) * 0.5 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        let text = rows.map { row in
            row.sorted { $0.bounds.minX < $1.bounds.minX }.map(\.text).joined(separator: " ")
        }.joined(separator: " ")
        let normalized = LocalTranslator.normalize(text)
        guard !normalized.isEmpty else { return "" }
        // A user-selected region is assumed French unless a longer passage is
        // confidently English. Short French words are too ambiguous to reject.
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(normalized)
        if normalized.split(separator: " ").count >= 4,
           recognizer.languageHypotheses(withMaximum: 2)[.english, default: 0] > 0.92 {
            return ""
        }
        return String(normalized.prefix(1800))
    }
}

struct CaptionTracker {
    enum Action: Equatable { case none, clear, translate(String) }
    private(set) var candidate = ""
    private(set) var revision = 0
    private var candidateSince: TimeInterval = 0
    private var emitted: String?

    mutating func observe(_ text: String, now: TimeInterval) -> Action {
        if text != candidate {
            candidate = text
            candidateSince = now
            emitted = nil
            revision += 1
            return .none
        }
        guard emitted != text else { return .none }
        let delay = text.isEmpty ? 0.8 : 0.15
        guard now - candidateSince >= delay else { return .none }
        emitted = text
        return text.isEmpty ? .clear : .translate(text)
    }

    mutating func reset() {
        self = CaptionTracker(revision: revision + 1)
    }
}
