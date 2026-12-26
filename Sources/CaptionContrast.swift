import CoreGraphics
import CoreVideo
import Foundation

enum CaptionContrast {
    static func measure(_ buffer: CVPixelBuffer, bounds: [CGRect]) -> [CGFloat?] {
        guard !bounds.isEmpty else { return [] }
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else {
            return Array(repeating: nil, count: bounds.count)
        }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let address = CVPixelBufferGetBaseAddress(buffer) else {
            return Array(repeating: nil, count: bounds.count)
        }
        let pixels = address.assumingMemoryBound(to: UInt8.self)
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        return bounds.map { box in
            sample(box, width: width, height: height) { x, y in
                let offset = y * stride + x * 4
                return (Int(pixels[offset + 2]) * 77 + Int(pixels[offset + 1]) * 150
                        + Int(pixels[offset]) * 29) / 256
            }
        }
    }

    static func measure(_ image: CGImage, bounds: [CGRect]) -> [CGFloat?] {
        guard !bounds.isEmpty else { return [] }
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height)
        return pixels.withUnsafeMutableBytes { bytes in
            guard let address = bytes.baseAddress,
                  let context = CGContext(data: address, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
                return Array(repeating: nil, count: bounds.count)
            }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            let gray = address.assumingMemoryBound(to: UInt8.self)
            return bounds.map { box in
                sample(box, width: width, height: height) { x, y in Int(gray[y * width + x]) }
            }
        }
    }

    private static func sample(_ box: CGRect, width: Int, height: Int,
                               brightness: (Int, Int) -> Int) -> CGFloat? {
        // Vision uses a bottom-left origin; pixel buffers use top-down rows.
        let pixels = CGRect(x: box.minX * CGFloat(width), y: (1 - box.maxY) * CGFloat(height),
                            width: box.width * CGFloat(width), height: box.height * CGFloat(height))
        let padding = max(1, pixels.height * 0.15)
        let area = pixels.insetBy(dx: -padding, dy: -padding)
            .intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !area.isNull, !area.isEmpty else { return nil }
        let minX = max(0, Int(floor(area.minX))), maxX = min(width, Int(ceil(area.maxX)))
        let minY = max(0, Int(floor(area.minY))), maxY = min(height, Int(ceil(area.maxY)))
        let stepX = max(1, (maxX - minX) / 128)
        let stepY = max(1, (maxY - minY) / 24)
        var histogram = [Int](repeating: 0, count: 256)
        var count = 0
        for y in stride(from: minY, to: maxY, by: stepY) {
            for x in stride(from: minX, to: maxX, by: stepX) {
                histogram[brightness(x, y)] += 1
                count += 1
            }
        }
        guard count >= 8 else { return nil }
        // Use the 5th–95th percentile brightness range. Both dark-on-light and
        // light-on-dark text, including outlines and backing boxes, qualify.
        let lowTarget = max(1, count / 20)
        let highTarget = count - lowTarget
        var cumulative = 0
        var low: Int?
        for level in histogram.indices {
            cumulative += histogram[level]
            if low == nil && cumulative >= lowTarget { low = level }
            if cumulative >= highTarget { return CGFloat(level - (low ?? level)) / 255 }
        }
        return nil
    }
}
