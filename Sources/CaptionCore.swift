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
    private let wordMatchesURL: URL
    private var wordMatches: [String: String]?

    init(directory: URL) throws {
        wordMatchesURL = directory.deletingLastPathComponent().appendingPathComponent("word-matches.json")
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
        return try translateUnlocked(text)
    }

    func translateWord(_ word: String) throws -> WordDefinition? {
        lock.lock()
        defer { lock.unlock() }
        if wordMatches == nil {
            let data = try Data(contentsOf: wordMatchesURL, options: .mappedIfSafe)
            wordMatches = try JSONDecoder().decode([String: String].self, from: data)
        }
        guard let english = wordMatches?[FrenchWords.key(word)], !english.isEmpty else { return nil }
        return WordDefinition(word: word, definition: english)
    }

    private func translateUnlocked(_ text: String) throws -> String {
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
    var contrast: CGFloat? = nil
}

enum ResourceMode: Int, CaseIterable, Sendable {
    case efficient, balanced, performance

    var title: String {
        switch self {
        case .efficient: return "Efficient"
        case .balanced: return "Balanced"
        case .performance: return "Performance"
        }
    }

    var captureFrameRate: Int32 {
        switch self {
        case .efficient: return 2
        case .balanced: return 4
        case .performance: return 8
        }
    }

    var maximumCaptureDimension: CGFloat {
        switch self {
        case .efficient: return 1600
        case .balanced: return 2560
        case .performance: return 3840
        }
    }

    var animationFrameRate: Double {
        switch self {
        case .efficient: return 20
        case .balanced: return 30
        case .performance: return 60
        }
    }

    var workQoS: DispatchQoS { self == .efficient ? .utility : .userInitiated }
}

enum AudioSilenceDelay: Int, CaseIterable, Sendable {
    case minimum = 60
    case short = 120
    case relaxed = 250

    var title: String { "\(rawValue) ms" }
    var duration: TimeInterval { Double(rawValue) / 1_000 }
}

struct CaptureOptions: Equatable, Sendable {
    var captionsOnly = false
    var resourceMode: ResourceMode = .balanced
    var audioSilenceDelay: AudioSilenceDelay = .minimum
}

enum TextReader {
    private static let recognitionLanguages: [String] = {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        let supported = (try? request.supportedRecognitionLanguages()) ?? ["fr-FR", "en-US"]
        // Prefer Canadian French when Vision provides it; otherwise use its French recognizer.
        return ["fr-CA", "fr-FR", "en-US"].filter { supported.contains($0) }
    }()

    static func recognize(_ image: CGImage, options: CaptureOptions = CaptureOptions()) throws -> String {
        let request = makeRequest(options: options)
        try VNImageRequestHandler(cgImage: image).perform([request])
        return text(from: request, options: options, aspectRatio: CGFloat(image.width) / CGFloat(image.height),
                    contrast: { CaptionContrast.measure(image, bounds: $0) })
    }

    static func recognize(_ buffer: CVPixelBuffer, options: CaptureOptions = CaptureOptions()) throws -> String {
        let request = makeRequest(options: options)
        try VNImageRequestHandler(cvPixelBuffer: buffer).perform([request])
        return text(from: request, options: options,
                    aspectRatio: CGFloat(CVPixelBufferGetWidth(buffer)) / CGFloat(CVPixelBufferGetHeight(buffer)),
                    contrast: { CaptionContrast.measure(buffer, bounds: $0) })
    }

    private static func makeRequest(options: CaptureOptions) -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.preferBackgroundProcessing = options.resourceMode == .efficient
        request.recognitionLanguages = recognitionLanguages
        request.automaticallyDetectsLanguage = true
        request.usesLanguageCorrection = true
        request.minimumTextHeight = 0.009
        return request
    }

    private static func text(from request: VNRecognizeTextRequest, options: CaptureOptions, aspectRatio: CGFloat,
                             contrast: ([CGRect]) -> [CGFloat?]) -> String {
        var lines = (request.results ?? []).compactMap { observation -> OCRLine? in
            guard let result = observation.topCandidates(1).first,
                  result.confidence >= (options.captionsOnly ? 0.5 : 0.3) else { return nil }
            return OCRLine(text: result.string, bounds: observation.boundingBox)
        }
        if options.captionsOnly {
            let values = contrast(lines.map(\.bounds))
            for index in lines.indices { lines[index].contrast = values[index] }
        }
        return assemble(options.captionsOnly ? CaptionBlockFilter.select(from: lines, aspectRatio: aspectRatio) : lines)
    }

    static func rows(from lines: [OCRLine]) -> [[OCRLine]] {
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
        return rows
    }

    static func assemble(_ lines: [OCRLine]) -> String {
        let text = rows(from: lines).map { row in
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
