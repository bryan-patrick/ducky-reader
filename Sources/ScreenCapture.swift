import AppKit
import ScreenCaptureKit
import CoreMedia
import CryptoKit

enum CaptureSource: Int {
    case screen, audio
}

struct ScreenRegion {
    let screen: NSScreen
    let rect: CGRect // Global AppKit coordinates, points, bottom-left origin.
    var displayID: CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
    var sourceRect: CGRect {
        CGRect(x: rect.minX - screen.frame.minX, y: screen.frame.maxY - rect.maxY,
               width: rect.width, height: rect.height)
    }
}

// Lifecycle state is main-actor isolated; sample buffers and the feeder use queue.
final class ScreenCapture: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    @MainActor private var stream: SCStream?
    @MainActor private var transcription: (any AudioTranscriptionSession)?
    @MainActor private var stopped = false
    private let queue: DispatchQueue
    private let onText: (String) -> Void
    private let onError: (Error) -> Void
    private let options: CaptureOptions
    private let source: CaptureSource
    private let onStatus: (String) -> Void
    private let confirmDownload: (String) -> Bool
    private var audioFeeder: (any AudioSampleSink)? // Accessed only on queue.
    // Accessed only on queue. The controller's timer settles unchanged text;
    // identical screen pixels don't need another OCR pass.
    private var lastSampleTime: TimeInterval = 0
    private var lastFingerprint: SHA256.Digest?

    init(options: CaptureOptions = CaptureOptions(), source: CaptureSource = .screen,
         onStatus: @escaping (String) -> Void = { _ in },
         confirmDownload: @escaping (String) -> Bool = { _ in false },
         onText: @escaping (String) -> Void, onError: @escaping (Error) -> Void) {
        self.options = options
        self.source = source
        self.onStatus = onStatus
        self.confirmDownload = confirmDownload
        self.queue = DispatchQueue(label: "reader.screen-ocr", qos: options.resourceMode.workQoS)
        self.onText = onText
        self.onError = onError
    }

    @MainActor func start(_ region: ScreenRegion?) async throws {
        if source == .audio {
            guard #available(macOS 26.0, *) else {
                throw DuckyError("Audio translation requires macOS 26 or later. Screen text translation still works on this Mac.")
            }
            let transcription = AudioTranscription()
            self.transcription = transcription
            let feeder = try await transcription.prepare(silenceDelay: options.audioSilenceDelay,
                                                         onText: onText, onStatus: onStatus,
                                                         confirmDownload: confirmDownload, onError: onError)
            guard !stopped else { await transcription.stop(); throw CancellationError() }
            queue.async { self.audioFeeder = feeder }
        }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard !stopped else { throw CancellationError() }
        let display = region.flatMap { region in content.displays.first { $0.displayID == region.displayID } }
            ?? (source == .audio ? content.displays.first : nil)
        guard let display else {
            throw DuckyError("That display is no longer connected. Select another area.")
        }
        let ownApps = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
        let configuration = SCStreamConfiguration()
        if source == .screen, let region {
            configuration.sourceRect = region.sourceRect
            let maximumDimension = options.resourceMode.maximumCaptureDimension
            let scale = min(region.screen.backingScaleFactor, maximumDimension / max(region.rect.width, region.rect.height))
            configuration.width = max(2, Int(region.rect.width * scale))
            configuration.height = max(2, Int(region.rect.height * scale))
            configuration.minimumFrameInterval = CMTime(value: 1, timescale: options.resourceMode.captureFrameRate)
        } else {
            configuration.width = 2
            configuration.height = 2
            configuration.minimumFrameInterval = CMTime(seconds: 1, preferredTimescale: 600)
        }
        configuration.queueDepth = 3
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.showsCursor = false
        configuration.capturesAudio = source == .audio
        configuration.excludesCurrentProcessAudio = true
        configuration.sampleRate = 16000
        configuration.channelCount = 1
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: source == .audio ? .audio : .screen, sampleHandlerQueue: queue)
        self.stream = stream
        try await stream.startCapture()
        if stopped { try? await stream.stopCapture() }
    }

    @MainActor func stop() async {
        stopped = true
        let stream = self.stream
        self.stream = nil
        queue.async { self.audioFeeder = nil }
        let transcription = self.transcription
        self.transcription = nil
        await transcription?.stop()
        try? await stream?.stopCapture()
    }

    func setAudioSilenceDelay(_ delay: AudioSilenceDelay) {
        queue.async { self.audioFeeder?.setSilenceDelay(delay) }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { self.onError(error) }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .audio {
            audioFeeder?.append(sampleBuffer)
            return
        }
        guard type == .screen, sampleBuffer.isValid,
              let buffer = sampleBuffer.imageBuffer,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let status = attachments.first?[.status] as? Int,
              status == SCFrameStatus.complete.rawValue else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastSampleTime >= 0.9 / Double(options.resourceMode.captureFrameRate) else { return }
        lastSampleTime = now
        if let fingerprint = fingerprint(buffer) {
            guard fingerprint != lastFingerprint else { return }
            lastFingerprint = fingerprint
        }
        do {
            let text = try TextReader.recognize(buffer, options: options)
            DispatchQueue.main.async { self.onText(text) }
        } catch {
            DispatchQueue.main.async { self.onError(error) }
        }
    }

    private func fingerprint(_ buffer: CVPixelBuffer) -> SHA256.Digest? {
        guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let address = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let count = CVPixelBufferGetBytesPerRow(buffer) * CVPixelBufferGetHeight(buffer)
        return SHA256.hash(data: Data(bytesNoCopy: address, count: count, deallocator: .none))
    }
}
