import AppKit

private final class SelectionWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private final class SelectionView: NSView {
    var selected: ((CGRect) -> Void)?
    var cancelled: (() -> Void)?
    private var anchor: CGPoint?
    private var selection = CGRect.zero
    override var acceptsFirstResponder: Bool { true }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.30).setFill()
        bounds.fill()
        if !selection.isEmpty {
            NSColor.clear.setFill()
            selection.fill(using: .copy)
            NSColor.systemYellow.setStroke()
            let border = NSBezierPath(rect: selection.insetBy(dx: -1, dy: -1))
            border.lineWidth = 2
            border.stroke()
        }
        let instruction = "Drag over French text  ·  Esc to cancel"
        let style: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 17, weight: .medium), .foregroundColor: NSColor.white
        ]
        let size = instruction.size(withAttributes: style)
        let box = CGRect(x: (bounds.width - size.width) / 2 - 20, y: bounds.height - 100,
                         width: size.width + 40, height: size.height + 24)
        NSColor.black.withAlphaComponent(0.82).setFill()
        NSBezierPath(roundedRect: box, xRadius: 12, yRadius: 12).fill()
        instruction.draw(at: CGPoint(x: box.minX + 20, y: box.minY + 12), withAttributes: style)
    }

    override func mouseDown(with event: NSEvent) {
        anchor = convert(event.locationInWindow, from: nil)
        selection = .zero
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard let anchor else { return }
        let point = convert(event.locationInWindow, from: nil)
        selection = CGRect(x: min(anchor.x, point.x), y: min(anchor.y, point.y),
                           width: abs(anchor.x - point.x), height: abs(anchor.y - point.y)).intersection(bounds)
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        if selection.width >= 20 && selection.height >= 15 { selected?(selection) }
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { cancelled?() } else { super.keyDown(with: event) }
    }
}

final class RegionSelector {
    private var windows: [NSWindow] = []
    private var completion: ((ScreenRegion?) -> Void)?

    func select(completion: @escaping (ScreenRegion?) -> Void) {
        self.completion = completion
        NSApp.activate(ignoringOtherApps: true)
        for screen in NSScreen.screens {
            let window = SelectionWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.setFrame(screen.frame, display: false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.level = .screenSaver
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.isReleasedWhenClosed = false
            let view = SelectionView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.selected = { [weak self] rect in
                self?.finish(ScreenRegion(screen: screen, rect: rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)))
            }
            view.cancelled = { [weak self] in self?.finish(nil) }
            window.contentView = view
            window.makeFirstResponder(view)
            window.orderFrontRegardless()
            windows.append(window)
        }
        let mouse = NSEvent.mouseLocation
        (windows.first { $0.frame.contains(mouse) } ?? windows.first)?.makeKey()
    }

    private func finish(_ region: ScreenRegion?) {
        windows.forEach { $0.orderOut(nil); $0.close() }
        windows.removeAll()
        NSCursor.arrow.set()
        let callback = completion
        completion = nil
        callback?(region)
    }
}
