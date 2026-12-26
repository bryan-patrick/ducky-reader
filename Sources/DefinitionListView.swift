import AppKit
import CoreText

// Text is drawn by the list itself. Individual words have no NSView frame,
// backing bitmap, or clipping rectangle to get out of sync during scrolling.
private final class DefinitionRow {
    let entry: WordDefinition
    private var text = NSAttributedString(string: "")
    private var ellipsis = NSAttributedString(string: "…")

    init(_ entry: WordDefinition, size: CGFloat) {
        self.entry = entry
        style(size: size)
    }

    private func singleLine(_ value: String) -> String {
        value.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func attributes(font: NSFont, color: NSColor) -> [NSAttributedString.Key: Any] {
        [NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName(font.fontName as CFString, font.pointSize, nil),
         NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor]
    }

    func style(size: CGFloat) {
        let wordStyle = attributes(font: .systemFont(ofSize: size, weight: .semibold),
                                   color: NSColor(calibratedRed: 0.59, green: 0.83, blue: 1, alpha: 1))
        let meaningStyle = attributes(font: .systemFont(ofSize: size, weight: .regular),
                                      color: NSColor(calibratedWhite: 0.93, alpha: 1))
        let value = NSMutableAttributedString(string: singleLine(entry.word), attributes: wordStyle)
        value.append(NSAttributedString(string: "  —  " + singleLine(entry.definition), attributes: meaningStyle))
        text = value
        ellipsis = NSAttributedString(string: "…", attributes: meaningStyle)
    }

    func draw(in rect: CGRect, context: CGContext) {
        guard rect.width > 0 else { return }
        let line = CTLineCreateWithAttributedString(text)
        let token = CTLineCreateWithAttributedString(ellipsis)
        let fitted = CTLineCreateTruncatedLine(line, Double(rect.width), .end, token) ?? line
        var ascent: CGFloat = 0, descent: CGFloat = 0
        CTLineGetTypographicBounds(fitted, &ascent, &descent, nil)
        context.saveGState()
        // The list uses top-left coordinates; Core Text uses an upward baseline.
        context.translateBy(x: rect.minX, y: rect.minY + floor((rect.height - ascent - descent) / 2 + ascent))
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        context.textPosition = .zero
        CTLineDraw(fitted, context)
        context.restoreGState()
    }
}

final class DefinitionListView: NSView {
    private struct PlacedRow {
        let row: DefinitionRow
        var slot: CGFloat
        let active: Bool
    }
    private var entries: [WordDefinition] = []
    private var rows: [PlacedRow] = []
    private let message = NSTextField(labelWithString: "Watching for French words…")
    private var animationTimer: Timer?
    private var animationStart: TimeInterval?
    private var animationDuration: TimeInterval = 0
    private var animationDistance: CGFloat = 0
    private var tips: [NSView.ToolTipTag: String] = [:]
    var fontSize: CGFloat = 28 { didSet { updateRowHeight() } }
    var animationFrameRate = 30.0
    var subtitleStyle = false { didSet { needsDisplay = true } }
    var lineCount = 5
    private(set) var rowHeight: CGFloat = 50
    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        message.textColor = .secondaryLabelColor
        message.maximumNumberOfLines = 1
        message.lineBreakMode = .byTruncatingTail
        addSubview(message)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel("French word pairs grouped by captured phrase")
        updateRowHeight()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    deinit { animationTimer?.invalidate() }

    private func updateRowHeight() {
        let layout = NSLayoutManager()
        let regular = NSFont.systemFont(ofSize: fontSize, weight: .regular)
        let semibold = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        rowHeight = ceil(max(layout.defaultLineHeight(for: regular), layout.defaultLineHeight(for: semibold))) + 16
    }

    func showMessage(_ text: String) {
        stopAnimation()
        entries.removeAll()
        rows.removeAll()
        message.stringValue = text
        message.isHidden = false
        reflow()
    }

    func show(_ values: [WordDefinition], animated: Bool, duration: TimeInterval) {
        let next = Array(values.suffix(lineCount))
        let now = ProcessInfo.processInfo.systemUptime
        let carry = scrollOffset(now: now)
        let added: Int
        if let last = entries.last, let index = next.lastIndex(of: last) {
            added = next.count - index - 1
        } else { added = next.count }
        let distance = CGFloat(min(lineCount, added))
        let oldRows = rows
        var placed: [PlacedRow] = []
        if animated {
            for old in oldRows where !next.contains(old.row.entry) && old.slot + carry > -1 {
                placed.append(PlacedRow(row: old.row, slot: old.slot - distance, active: false))
            }
        }
        for (index, entry) in next.enumerated() {
            let row = oldRows.first(where: { $0.row.entry == entry })?.row ?? DefinitionRow(entry, size: fontSize)
            placed.append(PlacedRow(row: row, slot: CGFloat(lineCount - next.count + index), active: true))
        }
        stopAnimation()
        entries = next
        rows = placed
        message.isHidden = !entries.isEmpty
        if entries.isEmpty { message.stringValue = "Watching for French words…" }
        let groupedText = entries.enumerated().map { index, entry in
            let startsChunk = index > 0 && entries[index - 1].chunkID != entry.chunkID
            return (startsChunk ? "\n" : "") + entry.line
        }.joined(separator: "\n")
        setAccessibilityValue(groupedText)
        if animated && duration > 0 && distance + carry > 0 {
            animationStart = now
            animationDuration = duration
            animationDistance = distance + carry
            let timer = Timer(timeInterval: 1.0 / animationFrameRate, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.animationTick() }
            }
            animationTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        } else { rows.removeAll { !$0.active } }
        updateToolTips()
        needsDisplay = true
    }

    private func scrollOffset(now: TimeInterval) -> CGFloat {
        guard let start = animationStart, animationDuration > 0 else { return 0 }
        let progress = min(1, max(0, (now - start) / animationDuration))
        let eased = progress * progress * (3 - 2 * progress)
        return animationDistance * CGFloat(1 - eased)
    }

    private func animationTick() {
        if let start = animationStart,
           ProcessInfo.processInfo.systemUptime - start >= animationDuration {
            stopAnimation()
            rows.removeAll { !$0.active }
        }
        needsDisplay = true
    }

    private func stopAnimation() {
        animationTimer?.invalidate()
        animationTimer = nil
        animationStart = nil
        animationDistance = 0
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let offset = scrollOffset(now: ProcessInfo.processInfo.systemUptime)
        context.saveGState()
        // One outer clip for the entire list; never a separate clip per word.
        context.clip(to: bounds)
        if subtitleStyle {
            context.setShadow(offset: CGSize(width: 0, height: -1), blur: 3, color: NSColor.black.cgColor)
        }
        for (index, placed) in rows.enumerated() {
            let rect = rowFrame(at: placed.slot + offset)
            if index > 0 && rows[index - 1].row.entry.chunkID != placed.row.entry.chunkID {
                let separator = CGRect(x: rect.minX, y: rect.minY - 4, width: rect.width, height: 1)
                if separator.intersects(dirtyRect) {
                    context.setFillColor(NSColor(calibratedWhite: 1, alpha: 0.3).cgColor)
                    context.fill(separator)
                }
            }
            if rect.intersects(dirtyRect) { placed.row.draw(in: rect, context: context) }
        }
        context.restoreGState()
    }

    func reflow() {
        stopAnimation()
        rows = rows.filter(\.active)
        frame.size.height = rowHeight * CGFloat(lineCount)
        message.font = .systemFont(ofSize: min(fontSize, 24), weight: .medium)
        message.frame = CGRect(x: 0, y: 6, width: max(0, bounds.width - 8), height: rowHeight)
        for index in rows.indices {
            rows[index].row.style(size: fontSize)
            rows[index].slot = CGFloat(lineCount - rows.count + index)
        }
        updateToolTips()
        needsDisplay = true
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        if oldSize.width != bounds.width { reflow() }
    }

    private func rowFrame(at slot: CGFloat) -> CGRect {
        CGRect(x: 0, y: slot * rowHeight + 4, width: max(0, bounds.width - 4), height: rowHeight - 8)
    }

    private func updateToolTips() {
        removeAllToolTips()
        tips.removeAll()
        for placed in rows where placed.active {
            let tag = addToolTip(rowFrame(at: placed.slot), owner: self, userData: nil)
            tips[tag] = placed.row.entry.line
        }
    }

    @objc func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint,
                    userData: UnsafeMutableRawPointer?) -> String {
        tips[tag] ?? ""
    }
}
