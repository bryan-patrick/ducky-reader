import AppKit
import ScreenCaptureKit
import CoreMedia
import CryptoKit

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

final class ScreenCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    @MainActor private var stream: SCStream?
    private let queue = DispatchQueue(label: "reader.screen-ocr", qos: .userInitiated)
    private let onText: (String) -> Void
    private let onError: (Error) -> Void
    // Accessed only on queue. The controller's timer settles unchanged text;
    // identical screen pixels don't need another OCR pass.
    private var lastSampleTime: TimeInterval = 0
    private var lastFingerprint: SHA256.Digest?

    init(onText: @escaping (String) -> Void, onError: @escaping (Error) -> Void) {
        self.onText = onText
        self.onError = onError
    }

    @MainActor func start(_ region: ScreenRegion) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == region.displayID }) else {
            throw DuckyError("That display is no longer connected. Select another area.")
        }
        let ownApps = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = region.sourceRect
        let scale = min(region.screen.backingScaleFactor, 2560 / max(region.rect.width, region.rect.height))
        configuration.width = max(2, Int(region.rect.width * scale))
        configuration.height = max(2, Int(region.rect.height * scale))
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 4)
        configuration.queueDepth = 3
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.showsCursor = false
        configuration.capturesAudio = false
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        self.stream = stream
        try await stream.startCapture()
    }

    @MainActor func stop() async {
        guard let stream else { return }
        self.stream = nil
        try? await stream.stopCapture()
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { self.onError(error) }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let buffer = sampleBuffer.imageBuffer,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let status = attachments.first?[.status] as? Int,
              status == SCFrameStatus.complete.rawValue else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastSampleTime >= 0.20 else { return }
        lastSampleTime = now
        if let fingerprint = fingerprint(buffer) {
            guard fingerprint != lastFingerprint else { return }
            lastFingerprint = fingerprint
        }
        do {
            let text = try TextReader.recognize(buffer)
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
