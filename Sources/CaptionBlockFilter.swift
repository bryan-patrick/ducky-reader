import Foundation

enum CaptionBlockFilter {
    static func select(from observations: [OCRLine], aspectRatio: CGFloat) -> [OCRLine] {
        let aspect = max(0.1, aspectRatio)
        // Join nearby fragments on the same baseline, keeping distant HUD labels
        // separate even when they happen to sit at the same height as a subtitle.
        var lines: [OCRLine] = []
        for row in TextReader.rows(from: observations.filter { !$0.bounds.isEmpty }) {
            let ordered = row.sorted { $0.bounds.minX < $1.bounds.minX }
            guard var current = ordered.first else { continue }
            for next in ordered.dropFirst() {
                let gap = next.bounds.minX - current.bounds.maxX
                let height = min(current.bounds.height, next.bounds.height)
                if gap <= height * 2 / aspect {
                    var contrast = current.contrast ?? next.contrast
                    if let left = current.contrast, let right = next.contrast {
                        contrast = (left * current.bounds.width + right * next.bounds.width)
                            / (current.bounds.width + next.bounds.width)
                    }
                    current = OCRLine(text: current.text + " " + next.text,
                                      bounds: current.bounds.union(next.bounds), contrast: contrast)
                } else {
                    lines.append(current)
                    current = next
                }
            }
            lines.append(current)
        }

        // Caption rows usually share a font size and either a left edge or a
        // center. Do not cap grouping here: paragraphs must remain large blocks
        // so they can be rejected, rather than sliced into false subtitles.
        var blocks: [[OCRLine]] = []
        for line in lines.sorted(by: { $0.bounds.midY > $1.bounds.midY }) {
            let matches = blocks.indices.filter { index in
                guard let previous = blocks[index].last else { return false }
                let height = min(previous.bounds.height, line.bounds.height)
                let ratio = line.bounds.height / previous.bounds.height
                let gap = previous.bounds.minY - line.bounds.maxY
                let aligned = abs(previous.bounds.midX - line.bounds.midX) <= max(0.035, height * 2 / aspect)
                    || abs(previous.bounds.minX - line.bounds.minX) <= height * 1.5 / aspect
                return (0.65...1.55).contains(ratio) && gap >= -height * 0.25
                    && gap <= height * 1.4 && aligned
            }
            if let index = matches.min(by: {
                blocks[$0].last!.bounds.minY - line.bounds.maxY < blocks[$1].last!.bounds.minY - line.bounds.maxY
            }) {
                blocks[index].append(line)
            } else { blocks.append([line]) }
        }

        var best: [OCRLine] = []
        var bestScore: CGFloat = -.infinity
        for block in blocks {
            guard let first = block.first, block.count <= 3 else { continue }
            let bounds = block.dropFirst().reduce(first.bounds) { $0.union($1.bounds) }
            let text = block.map(\.text).joined(separator: " ")
            let wordCounts = block.map { $0.text.split(whereSeparator: \.isWhitespace).count }
            let words = wordCounts.reduce(0, +)
            let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
            let height = block.map(\.bounds.height).reduce(0, +) / CGFloat(block.count)
            let smallestHeight = block.map(\.bounds.height).min() ?? height
            let largestHeight = block.map(\.bounds.height).max() ?? height
            // Only accept compact, consistently sized lines near the center
            // horizontally. Captions may appear at either vertical edge.
            // Scores alone otherwise promote
            // a menu, heading, or HUD label when no subtitles are present.
            guard letters >= 2, text.count <= 300, height >= 0.009,
                  bounds.width >= 0.06, abs(bounds.midX - 0.5) <= 0.22,
                  largestHeight <= smallestHeight * 1.35,
                  bounds.width * aspect >= bounds.height * (block.count > 1 ? 1.5 : 1.2) else { continue }
            // Short lists of menu labels should not qualify as caption rows.
            if block.count > 1 {
                guard words >= block.count * 2,
                      wordCounts.filter({ $0 >= 2 }).count >= block.count - 1 else { continue }
            }
            let briefReply = block.count == 1 && words < 3
                && abs(bounds.midX - 0.5) <= 0.12
            guard block.count > 1 || words >= 3 || briefReply else { continue }
            let centered = 1 - abs(bounds.midX - 0.5) * 2
            let size = min(1, height / 0.02)
            let placement = 1 + abs(bounds.midY - 0.5) * 2
            let contrasts = block.compactMap(\.contrast)
            let contrast = contrasts.isEmpty ? 0 : contrasts.reduce(0, +) / CGFloat(contrasts.count)
            let score = centered * 2 + placement + size * 1.5 + contrast * 1.2
                + min(1, CGFloat(words) / 5) * 0.8 + CGFloat(min(2, block.count - 1)) * 0.4
                + (briefReply ? 0.25 : 0)
            // Returning nothing is preferable to falling back to unrelated
            // text merely because it is the best candidate in this frame.
            guard score >= 4.8 else { continue }
            if score > bestScore { best = block; bestScore = score }
        }
        return best
    }
}
