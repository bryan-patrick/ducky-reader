import AppKit
import AVFoundation
import CoreMedia
import Speech

@MainActor
protocol AudioTranscriptionSession: AnyObject {
    func stop() async
}

protocol AudioSampleSink: AnyObject {
    func append(_ sample: CMSampleBuffer)
    func setSilenceDelay(_ delay: AudioSilenceDelay)
}

private struct AudioCaptionChunker {
    private static let maximumWordsPerChunk = 10

    private var rangeStart: CMTime?
    private var previousWords: [String] = []
    private var latestWords: [String] = []
    private var emittedWordCount = 0

    mutating func append(_ text: String, range: CMTimeRange, isFinal: Bool) -> [String] {
        var chunks: [String] = []
        if let rangeStart, CMTimeCompare(rangeStart, range.start) != 0 {
            chunks.append(contentsOf: finishPhrase())
        }
        if rangeStart == nil { rangeStart = range.start }

        let words = LocalTranslator.normalize(text).split(whereSeparator: \.isWhitespace).map(String.init)
        if !words.isEmpty { latestWords = words }
        if isFinal {
            chunks.append(contentsOf: finishPhrase())
            return chunks
        }
        guard !words.isEmpty else { return chunks }

        // Fast results revise a phrase, so only emit words repeated unchanged.
        let stableWordCount = commonPrefixCount(previousWords, words)
        while stableWordCount - emittedWordCount >= Self.maximumWordsPerChunk {
            let end = emittedWordCount + Self.maximumWordsPerChunk
            chunks.append(words[emittedWordCount..<end].joined(separator: " "))
            emittedWordCount = end
        }
        previousWords = words
        return chunks
    }

    mutating func finish() -> [String] {
        finishPhrase()
    }

    private mutating func finishPhrase() -> [String] {
        var chunks: [String] = []
        while emittedWordCount < latestWords.count {
            let end = min(emittedWordCount + Self.maximumWordsPerChunk, latestWords.count)
            chunks.append(latestWords[emittedWordCount..<end].joined(separator: " "))
            emittedWordCount = end
        }
        rangeStart = nil
        previousWords.removeAll(keepingCapacity: true)
        latestWords.removeAll(keepingCapacity: true)
        emittedWordCount = 0
        return chunks
    }

    private func commonPrefixCount(_ lhs: [String], _ rhs: [String]) -> Int {
        var count = 0
        while count < min(lhs.count, rhs.count), lhs[count] == rhs[count] {
            count += 1
        }
        return count
    }
}

// All recognition is on-device. Only Apple's missing language assets are downloaded.
@available(macOS 26.0, *)
@MainActor
final class AudioTranscription: AudioTranscriptionSession {
    private var analyzer: SpeechAnalyzer?
    private var finalizationTask: Task<Void, Never>?
    private var resultsTask: Task<Void, Never>?
    private var installation: AssetInstallationRequest?
    private var downloadObservation: NSKeyValueObservation?
    private var feeder: SpeechAudioFeeder?
    private var stopped = false

    func prepare(silenceDelay: AudioSilenceDelay,
                 onText: @escaping (String) -> Void,
                 onStatus: @escaping (String) -> Void,
                 confirmDownload: @escaping (String) -> Bool,
                 onError: @escaping (Error) -> Void) async throws -> SpeechAudioFeeder {
        guard SpeechTranscriber.isAvailable else {
            throw DuckyError("On-device speech recognition isn't available on this Mac.")
        }
        let locales = await SpeechTranscriber.supportedLocales
        try checkActive()
        let canadian = locales.first { $0.identifier.replacingOccurrences(of: "_", with: "-") == "fr-CA" }
        let fallback = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "fr-FR"))
        guard let locale = canadian ?? fallback else {
            throw DuckyError("Apple's on-device French speech model isn't available on this Mac.")
        }
        let language = Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                           reportingOptions: [.fastResults], attributeOptions: [])
        let status = await AssetInventory.status(forModules: [transcriber])
        try checkActive()
        guard status != .unsupported else {
            throw DuckyError("Apple's on-device \(language) speech model isn't supported on this Mac.")
        }
        if status != .installed {
            guard confirmDownload(language) else { throw CancellationError() }
            try checkActive()
            onStatus("Downloading \(language) speech model…")
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                try checkActive()
                installation = request
                downloadObservation = request.progress.observe(\.fractionCompleted, options: [.initial, .new]) { _, change in
                    let percent = Int((change.newValue ?? 0) * 100)
                    Task { @MainActor [weak self] in
                        guard let self, !self.stopped, self.installation != nil else { return }
                        onStatus("Downloading \(language) speech model… \(percent)%")
                    }
                }
                try await request.downloadAndInstall()
                downloadObservation = nil
                installation = nil
            }
            try checkActive()
            guard await AssetInventory.status(forModules: [transcriber]) == .installed else {
                throw DuckyError("The French speech model wasn't installed. Start audio again to retry the download.")
            }
        }
        try checkActive()
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw DuckyError("The French speech model has no compatible audio format.")
        }
        try checkActive()
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        self.analyzer = analyzer
        let (input, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingOldest(128))
        let feeder = SpeechAudioFeeder(
            format: format,
            continuation: continuation,
            silenceDelay: silenceDelay,
            onSilence: { [weak self] time in
                Task { @MainActor [weak self] in
                    self?.requestFinalization(through: time, onError: onError)
                }
            },
            onError: onError
        )
        self.feeder = feeder
        resultsTask = Task { [weak self] in
            var chunker = AudioCaptionChunker()
            do {
                for try await result in transcriber.results {
                    guard let self, !self.stopped, !Task.isCancelled else { return }
                    let text = LocalTranslator.normalize(String(result.text.characters))
                    for chunk in chunker.append(text, range: result.range, isFinal: result.isFinal) {
                        onText(chunk)
                    }
                }
                for chunk in chunker.finish() { onText(chunk) }
            } catch {
                guard let self, !self.stopped, !Task.isCancelled else { return }
                onError(error)
            }
        }
        onStatus("Preparing \(language) speech recognition…")
        try await analyzer.prepareToAnalyze(in: format)
        try checkActive()
        try await analyzer.start(inputSequence: input)
        try checkActive()
        onStatus("Listening to Mac audio · \(language) → English")
        return feeder
    }

    private func checkActive() throws {
        if stopped { throw CancellationError() }
        try Task.checkCancellation()
    }

    private func requestFinalization(through time: CMTime, onError: @escaping (Error) -> Void) {
        let previous = finalizationTask
        finalizationTask = Task { @MainActor [weak self] in
            await previous?.value
            guard let self, !self.stopped, !Task.isCancelled, let analyzer = self.analyzer else { return }
            do {
                try await analyzer.finalize(through: time)
            } catch {
                guard !self.stopped else { return }
                onError(error)
            }
        }
    }

    func stop() async {
        stopped = true
        await finalizationTask?.value
        finalizationTask = nil
        downloadObservation = nil
        installation?.progress.cancel()
        installation = nil
        feeder?.finish()
        resultsTask?.cancel()
        resultsTask = nil
        await analyzer?.cancelAndFinishNow()
        analyzer = nil
        feeder = nil
    }
}

// Conversion runs only on ScreenCapture's serial audio queue. The continuation
// owns copied buffers, so ScreenCaptureKit may release its samples immediately.
@available(macOS 26.0, *)
final class SpeechAudioFeeder: AudioSampleSink, @unchecked Sendable {
    private let format: AVAudioFormat
    private let continuation: AsyncStream<AnalyzerInput>.Continuation
    private let onSilence: (CMTime) -> Void
    private let onError: (Error) -> Void
    private var converter: AVAudioConverter?
    private var failed = false
    private var silenceDelay: AudioSilenceDelay
    private var silenceDuration: TimeInterval = 0
    private var lastVoiceEnd: CMTime?
    private var inputTime = CMTime.zero

    init(format: AVAudioFormat, continuation: AsyncStream<AnalyzerInput>.Continuation,
         silenceDelay: AudioSilenceDelay, onSilence: @escaping (CMTime) -> Void,
         onError: @escaping (Error) -> Void) {
        self.format = format
        self.continuation = continuation
        self.silenceDelay = silenceDelay
        self.onSilence = onSilence
        self.onError = onError
    }

    func finish() { continuation.finish() }
    func setSilenceDelay(_ delay: AudioSilenceDelay) { silenceDelay = delay }

    func append(_ sample: CMSampleBuffer) {
        guard !failed, sample.isValid, CMSampleBufferDataIsReady(sample) else { return }
        do {
            guard let description = sample.formatDescription else {
                throw DuckyError("Couldn't read the captured audio format.")
            }
            let sourceFormat = AVAudioFormat(cmAudioFormatDescription: description)
            let frames = CMSampleBufferGetNumSamples(sample)
            guard frames > 0 else { return }
            guard let buffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: AVAudioFrameCount(frames)) else {
                throw DuckyError("Couldn't allocate an audio buffer.")
            }
            buffer.frameLength = AVAudioFrameCount(frames)
            guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(frames),
                                                              into: buffer.mutableAudioBufferList) == noErr else {
                throw DuckyError("Couldn't copy captured audio for speech recognition.")
            }
            let output: AVAudioPCMBuffer
            if sourceFormat == format {
                output = buffer
            } else {
                if converter?.inputFormat != sourceFormat { converter = AVAudioConverter(from: sourceFormat, to: format) }
                let capacity = AVAudioFrameCount(ceil(Double(frames) * format.sampleRate / sourceFormat.sampleRate)) + 256
                guard let converter, let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
                    throw DuckyError("Couldn't convert captured audio for speech recognition.")
                }
                var supplied = false
                var error: NSError?
                let status = converter.convert(to: converted, error: &error) { _, state in
                    if supplied { state.pointee = .noDataNow; return nil }
                    supplied = true
                    state.pointee = .haveData
                    return buffer
                }
                if status == .error { throw error ?? DuckyError("Audio conversion failed.") as NSError }
                output = converted
            }
            guard output.frameLength > 0 else { return }
            let sampleRate = CMTimeScale(format.sampleRate.rounded())
            guard sampleRate > 0 else { throw DuckyError("Speech recognition returned an invalid audio sample rate.") }
            let startTime = inputTime
            let duration = CMTime(value: Int64(output.frameLength), timescale: sampleRate)
            let endTime = CMTimeAdd(startTime, duration)
            let silenceEndpoints = detectSilenceEndpoints(
                in: output, startingAt: startTime, sampleRate: sampleRate
            )
            inputTime = endTime
            if case .dropped = continuation.yield(AnalyzerInput(buffer: output, bufferStartTime: startTime)) {
                throw DuckyError("Speech recognition fell behind the audio. Pause and resume audio translation to reconnect.")
            }
            for endpoint in silenceEndpoints { onSilence(endpoint) }
        } catch {
            failed = true
            continuation.finish()
            DispatchQueue.main.async { self.onError(error) }
        }
    }

    private func detectSilenceEndpoints(in buffer: AVAudioPCMBuffer, startingAt startTime: CMTime,
                                        sampleRate: CMTimeScale) -> [CMTime] {
        let frameCount = Int(buffer.frameLength)
        let windowSize = max(1, Int((format.sampleRate / 100).rounded()))
        var endpoints: [CMTime] = []
        var frame = 0
        while frame < frameCount {
            let end = min(frame + windowSize, frameCount)
            if isQuiet(buffer, frames: frame..<end) {
                silenceDuration += Double(end - frame) / format.sampleRate
                if silenceDuration >= silenceDelay.duration, let lastVoiceEnd {
                    endpoints.append(lastVoiceEnd)
                    self.lastVoiceEnd = nil
                }
            } else {
                silenceDuration = 0
                lastVoiceEnd = CMTimeAdd(
                    startTime,
                    CMTime(value: Int64(end), timescale: sampleRate)
                )
            }
            frame = end
        }
        return endpoints
    }

    private func isQuiet(_ buffer: AVAudioPCMBuffer, frames: Range<Int>) -> Bool {
        let frameCount = frames.count
        let channelCount = Int(buffer.format.channelCount)
        guard frameCount > 0, channelCount > 0 else { return false }
        var energy = 0.0
        let sampleCount = frameCount * channelCount
        switch buffer.format.commonFormat {
        case .pcmFormatFloat32:
            guard let channels = buffer.floatChannelData else { return false }
            for channel in 0..<channelCount {
                for frame in frames {
                    let sample = Double(channels[channel][frame])
                    energy += sample * sample
                }
            }
        case .pcmFormatInt16:
            guard let channels = buffer.int16ChannelData else { return false }
            for channel in 0..<channelCount {
                for frame in frames {
                    let sample = Double(channels[channel][frame]) / Double(Int16.max)
                    energy += sample * sample
                }
            }
        case .pcmFormatInt32:
            guard let channels = buffer.int32ChannelData else { return false }
            for channel in 0..<channelCount {
                for frame in frames {
                    let sample = Double(channels[channel][frame]) / Double(Int32.max)
                    energy += sample * sample
                }
            }
        default:
            return false
        }
        return sqrt(energy / Double(sampleCount)) < 0.008
    }
}
