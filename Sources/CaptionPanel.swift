import AppKit

final class CaptionTextView: NSTextView {
    var stringValue: String {
        get { string }
        set { string = newValue; scrollRangeToVisible(NSRange(location: 0, length: 0)) }
    }
}

final class CaptionPanel: NSPanel {
    let caption = CaptionTextView(frame: .zero)
    let status = NSTextField(labelWithString: "French → English · entirely offline")
    let selectButton = NSButton(title: "Select area", target: nil, action: nil)
    let pauseButton = NSButton(title: "Pause", target: nil, action: nil)
    let smallerButton = NSButton(title: "A−", target: nil, action: nil)
    let largerButton = NSButton(title: "A+", target: nil, action: nil)
    let permissionButton = NSButton(title: "Open Screen Recording Settings", target: nil, action: nil)
    private let sizeLabel = NSTextField(labelWithString: "28")
    private(set) var captionSize: CGFloat = 28

    override var canBecomeKey: Bool { true }

    init() {
        super.init(contentRect: CGRect(x: 0, y: 0, width: 740, height: 205),
                   styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        title = "Ducky Reader"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isOpaque = false
        backgroundColor = NSColor(calibratedWhite: 0.065, alpha: 0.94)
        hasShadow = true
        isFloatingPanel = true
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        minSize = NSSize(width: 480, height: 165)
        isReleasedWhenClosed = false
        setFrameAutosaveName("DuckyCaptionPanel")
        if UserDefaults.standard.string(forKey: "NSWindow Frame DuckyCaptionPanel") == nil,
           let screen = NSScreen.main {
            setFrameOrigin(CGPoint(x: screen.visibleFrame.midX - frame.width / 2,
                                   y: screen.visibleFrame.minY + 65))
        }

        let root = NSView()
        contentView = root
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let controls = NSStackView(views: [selectButton, pauseButton, spacer, smallerButton, sizeLabel, largerButton])
        controls.orientation = .horizontal
        controls.spacing = 8
        for button in [selectButton, pauseButton, smallerButton, largerButton, permissionButton] {
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.font = .systemFont(ofSize: 12, weight: .medium)
            button.contentTintColor = NSColor(calibratedWhite: 0.92, alpha: 1)
        }
        selectButton.toolTip = "Select a screen area (⌘⇧R)"
        pauseButton.toolTip = "Pause or resume captions (⌘P)"
        smallerButton.toolTip = "Smaller captions (⌘−)"
        largerButton.toolTip = "Larger captions (⌘+)"
        sizeLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        sizeLabel.textColor = .secondaryLabelColor
        caption.textColor = .white
        caption.stringValue = "Select an area containing French text."
        caption.isEditable = false
        caption.isSelectable = true
        caption.isRichText = false
        caption.drawsBackground = false
        caption.textContainerInset = .zero
        caption.textContainer?.lineFragmentPadding = 0
        caption.isVerticallyResizable = true
        caption.isHorizontallyResizable = false
        caption.autoresizingMask = [.width]
        caption.textContainer?.widthTracksTextView = true
        caption.textContainer?.containerSize = NSSize(width: 690, height: CGFloat.greatestFiniteMagnitude)
        caption.setAccessibilityLabel("English captions")
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = caption
        scroll.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        status.font = .systemFont(ofSize: 11)
        status.textColor = NSColor(calibratedWhite: 0.65, alpha: 1)
        status.lineBreakMode = .byTruncatingTail
        permissionButton.isHidden = true
        let stack = NSStackView(views: [controls, scroll, permissionButton, status])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 13
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 34),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -17),
            controls.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 40),
            status.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        let stored = UserDefaults.standard.double(forKey: "captionFontSize")
        setFontSize(stored > 0 ? stored : 28)
        appearance = NSAppearance(named: .darkAqua)
    }

    func setFontSize(_ value: CGFloat) {
        captionSize = min(72, max(14, value))
        caption.font = .systemFont(ofSize: captionSize, weight: .medium)
        sizeLabel.stringValue = "\(Int(captionSize))"
        UserDefaults.standard.set(Double(captionSize), forKey: "captionFontSize")
    }
}
