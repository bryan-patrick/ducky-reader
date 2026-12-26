import AppKit

private final class CaptionContentView: NSView {
    var hoverChanged: ((Bool) -> Void)?
    private var hoverArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) { hoverChanged?(true) }
    override func mouseExited(with event: NSEvent) { hoverChanged?(false) }
}

final class CaptionTextView: NSTextView {
    var subtitleStyle = false { didSet { applySubtitleStyle() } }
    var stringValue: String {
        get { string }
        set {
            string = newValue
            applySubtitleStyle()
            scrollRangeToVisible(NSRange(location: 0, length: 0))
        }
    }

    func setAttributedValue(_ value: NSAttributedString) {
        textStorage?.setAttributedString(value)
        applySubtitleStyle()
        scrollRangeToVisible(NSRange(location: 0, length: 0))
    }

    private func applySubtitleStyle() {
        alignment = subtitleStyle ? .center : .left
        let range = NSRange(location: 0, length: (string as NSString).length)
        if subtitleStyle {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black
            shadow.shadowBlurRadius = 3
            shadow.shadowOffset = NSSize(width: 0, height: -1)
            textStorage?.addAttribute(.shadow, value: shadow, range: range)
        } else {
            textStorage?.removeAttribute(.shadow, range: range)
        }
    }
}

final class CaptionPanel: NSPanel {
    private struct CaptionItem: Equatable {
        let french: String
        let english: String
        let wordPairs: [WordDefinition]
    }

    private static let wordPairPalette = [
        NSColor(calibratedRed: 0.98, green: 0.67, blue: 0.72, alpha: 1),
        NSColor(calibratedRed: 1.00, green: 0.77, blue: 0.59, alpha: 1),
        NSColor(calibratedRed: 0.96, green: 0.85, blue: 0.55, alpha: 1),
        NSColor(calibratedRed: 0.68, green: 0.87, blue: 0.67, alpha: 1),
        NSColor(calibratedRed: 0.55, green: 0.85, blue: 0.82, alpha: 1),
        NSColor(calibratedRed: 0.59, green: 0.79, blue: 0.96, alpha: 1),
        NSColor(calibratedRed: 0.66, green: 0.70, blue: 0.97, alpha: 1),
        NSColor(calibratedRed: 0.78, green: 0.66, blue: 0.93, alpha: 1),
        NSColor(calibratedRed: 0.91, green: 0.66, blue: 0.87, alpha: 1),
        NSColor(calibratedRed: 0.91, green: 0.74, blue: 0.69, alpha: 1)
    ]

    let caption = CaptionTextView(frame: .zero)
    let status = NSTextField(labelWithString: "French → English")
    let sourceControl = NSSegmentedControl(labels: ["Screen", "Audio"], trackingMode: .selectOne, target: nil, action: nil)
    let modeControl = NSSegmentedControl(labels: ["Captions", "Words", "Combined"], trackingMode: .selectOne, target: nil, action: nil)
    let speedControl = NSSegmentedControl(labels: ["Slow", "Medium", "Fast"], trackingMode: .selectOne, target: nil, action: nil)
    let showFrenchButton = NSButton(checkboxWithTitle: "Show French", target: nil, action: nil)
    let colorWordPairsButton = NSButton(checkboxWithTitle: "Color word pairs", target: nil, action: nil)
    let audioSilenceDelayControl = NSSegmentedControl(
        labels: AudioSilenceDelay.allCases.map(\.title), trackingMode: .selectOne, target: nil, action: nil
    )
    let showUsageButton = NSButton(checkboxWithTitle: "Show CPU/GPU usage", target: nil, action: nil)
    private let opaqueBackgroundButton = NSButton(checkboxWithTitle: "Opaque background", target: nil, action: nil)
    let resourceUsage = NSTextField(labelWithString: "Ducky CPU —  ·  GPU —")
    let captionsOnlyButton = NSButton(checkboxWithTitle: "Read captions only", target: nil, action: nil)
    let resourceModeButtons: [NSButton] = ResourceMode.allCases.map { mode in
        let button = NSButton(radioButtonWithTitle: mode.title, target: nil, action: nil)
        button.tag = mode.rawValue
        return button
    }
    let selectButton = NSButton(title: "Select area", target: nil, action: nil)
    let pauseButton = NSButton(title: "Pause", target: nil, action: nil)
    private let simpleModeButton = NSButton(title: "Simple mode", target: nil, action: nil)
    private var simpleMode = false
    private var interfaceViews: [NSView] = []
    private var contentStack: NSStackView!
    private var contentInsets: [NSLayoutConstraint] = []
    let smallerButton = NSButton(title: "A−", target: nil, action: nil)
    let largerButton = NSButton(title: "A+", target: nil, action: nil)
    let fewerLinesButton = NSButton(title: "−", target: nil, action: nil)
    let moreLinesButton = NSButton(title: "+", target: nil, action: nil)
    let fewerCaptionHistoryButton = NSButton(title: "−", target: nil, action: nil)
    let moreCaptionHistoryButton = NSButton(title: "+", target: nil, action: nil)
    let clearWordsButton = NSButton(title: "Clear", target: nil, action: nil)
    let permissionButton = NSButton(title: "Open Screen Recording Settings", target: nil, action: nil)
    private let sizeLabel = NSTextField(labelWithString: "28")
    private let lineLabel = NSTextField(labelWithString: "5")
    private let captionHistoryLabel = NSTextField(labelWithString: "3")
    private let captionScroll = NSScrollView()
    private let definitionScroll = NSScrollView()
    private let captionDivider = NSBox()
    private let definitions = DefinitionListView(frame: .zero)
    private var lineControls: NSStackView!
    private var wordControls: NSStackView!
    private var headerControls: NSStackView!
    private var captionHistoryControls: NSStackView!
    private var audioSilenceControls: NSStackView!
    private var combinedCaptionHeight: NSLayoutConstraint!
    private var combinedWordMinimumHeight: NSLayoutConstraint!
    private var currentCaption: CaptionItem?
    private var captionHistory: [CaptionItem] = []
    private var currentEntries: [WordDefinition] = []
    private(set) var captionSize: CGFloat = 28
    private(set) var definitionLineCount = 5
    private(set) var captionHistoryCount = 3
    private(set) var mode: ReadingMode = .captions
    private(set) var resourceMode: ResourceMode = .balanced

    override var canBecomeKey: Bool { true }

    init(savesFrame: Bool = true) {
        super.init(contentRect: CGRect(x: 0, y: 0, width: 740, height: 275),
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
        minSize = NSSize(width: 530, height: 250)
        isReleasedWhenClosed = false
        if savesFrame { setFrameAutosaveName("DuckyCaptionPanel") }
        if UserDefaults.standard.string(forKey: "NSWindow Frame DuckyCaptionPanel") == nil,
           let screen = NSScreen.main {
            setFrameOrigin(CGPoint(x: screen.visibleFrame.midX - frame.width / 2,
                                   y: screen.visibleFrame.minY + 65))
        }
        let root = CaptionContentView()
        root.hoverChanged = { [weak self] hovering in
            guard let self, self.simpleMode else { return }
            self.simpleModeButton.alphaValue = hovering ? 1 : 0
        }
        contentView = root
        opaqueBackgroundButton.state = UserDefaults.standard.bool(forKey: "opaqueBackground") ? .on : .off
        opaqueBackgroundButton.target = self
        opaqueBackgroundButton.action = #selector(changeBackgroundOpacity)
        opaqueBackgroundButton.toolTip = "Use a completely solid black background, including in simple mode."
        applyBackgroundOpacity()
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let controls = NSStackView(views: [selectButton, pauseButton, showUsageButton, spacer, smallerButton, sizeLabel, largerButton])
        controls.orientation = .horizontal
        controls.spacing = 8
        let headerSpacer = NSView()
        headerSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let header = NSStackView(views: [controls, headerSpacer, simpleModeButton])
        headerControls = header
        header.spacing = 8
        simpleModeButton.target = self
        simpleModeButton.action = #selector(toggleSimpleMode)
        simpleModeButton.toolTip = "Hide the controls and keep the reading text visible."
        lineControls = NSStackView(views: [NSTextField(labelWithString: "Lines"), fewerLinesButton, lineLabel, moreLinesButton])
        lineControls.spacing = 6
        captionHistoryControls = NSStackView(views: [
            NSTextField(labelWithString: "History"),
            fewerCaptionHistoryButton,
            captionHistoryLabel,
            moreCaptionHistoryButton
        ])
        captionHistoryControls.spacing = 6
        captionHistoryControls.setAccessibilityLabel("Recent audio caption history")
        captionHistoryControls.toolTip = "Number of recent audio caption chunks to keep visible, including the latest."
        let modeSpacer = NSView()
        modeSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let modes = NSStackView(views: [
            modeControl, modeSpacer, captionHistoryControls, colorWordPairsButton,
            opaqueBackgroundButton, showFrenchButton
        ])
        modes.spacing = 10
        let wordSpacer = NSView()
        wordSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        wordControls = NSStackView(views: [speedControl, clearWordsButton, wordSpacer, lineControls])
        wordControls.spacing = 10
        modeControl.segmentStyle = .rounded
        modeControl.controlSize = .small
        modeControl.setAccessibilityLabel("Reading mode")
        speedControl.segmentStyle = .capsule
        speedControl.controlSize = .small
        speedControl.setAccessibilityLabel("Word speed")
        speedControl.setToolTip("Four seconds per word", forSegment: 0)
        speedControl.setToolTip("Steady reading pace", forSegment: 1)
        speedControl.setToolTip("Follow the smoothed incoming word rate", forSegment: 2)
        let storedSpeed = UserDefaults.standard.object(forKey: "wordSpeed") as? Int
        let speed = storedSpeed.flatMap(WordSpeed.init(rawValue:))
            ?? (UserDefaults.standard.bool(forKey: "slowDefinitions") ? .slow : .medium)
        speedControl.selectedSegment = speed.rawValue
        let resourceOptions = NSStackView(views: resourceModeButtons)
        resourceOptions.spacing = 12
        resourceOptions.setAccessibilityLabel("Resource mode")
        audioSilenceControls = NSStackView(views: [
            NSTextField(labelWithString: "Pause"),
            audioSilenceDelayControl
        ])
        audioSilenceControls.spacing = 6
        audioSilenceControls.setAccessibilityLabel("Audio silence before translation")
        audioSilenceControls.toolTip = "A 60 ms pause is fastest and may split words. Background music or noise can mask quiet gaps."
        audioSilenceControls.isHidden = true
        let resourceSpacer = NSView()
        resourceSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        sourceControl.selectedSegment = 0
        sourceControl.controlSize = .small
        sourceControl.setAccessibilityLabel("Translation source")
        sourceControl.setToolTip("Read French text in a selected screen area", forSegment: 0)
        sourceControl.setToolTip("Translate French audio playing on your Mac (macOS 26 or later)", forSegment: 1)
        audioSilenceDelayControl.segmentStyle = .rounded
        audioSilenceDelayControl.controlSize = .small
        audioSilenceDelayControl.setAccessibilityLabel("Audio silence delay")
        for (index, delay) in AudioSilenceDelay.allCases.enumerated() {
            audioSilenceDelayControl.setToolTip("\(delay.rawValue) ms pause", forSegment: index)
        }
        let captureOptions = NSStackView(views: [
            sourceControl, resourceOptions, resourceSpacer, captionsOnlyButton, audioSilenceControls
        ])
        captureOptions.spacing = 20
        for button in [showFrenchButton, colorWordPairsButton, showUsageButton,
                       captionsOnlyButton, opaqueBackgroundButton] + resourceModeButtons {
            button.controlSize = .small
            button.font = .systemFont(ofSize: 12)
        }
        for (mode, button) in zip(ResourceMode.allCases, resourceModeButtons) {
            let purpose: String
            switch mode {
            case .efficient: purpose = "Reduce CPU/GPU use with background text recognition."
            case .balanced: purpose = "Balance responsiveness and resource use."
            case .performance: purpose = "Prioritize responsiveness and image detail."
            }
            button.toolTip = "\(purpose) Capture up to \(mode.captureFrameRate) fps, capped at \(Int(mode.maximumCaptureDimension)) pixels on the longest side."
        }
        showFrenchButton.state = UserDefaults.standard.bool(forKey: "showFrenchCaptions") ? .on : .off
        showFrenchButton.toolTip = "Show the French phrase above its English translation."
        colorWordPairsButton.state = UserDefaults.standard.bool(forKey: "colorMatchedAudioWords") ? .on : .off
        colorWordPairsButton.toolTip = "Show each French word with its dictionary definition in a matching pastel color."
        showUsageButton.state = UserDefaults.standard.bool(forKey: "showResourceUsage") ? .on : .off
        showUsageButton.toolTip = "Show Ducky Reader's CPU usage and estimated GPU activity, updated once per second."
        captionsOnlyButton.state = UserDefaults.standard.bool(forKey: "readCaptionsOnly") ? .on : .off
        captionsOnlyButton.toolTip = "Prefer short, consistently sized, high-contrast subtitle-like lines near the top or bottom center of the selected area. Ignore frames without a strong match. Applies to Captions, Words, and Combined."
        for button in [selectButton, pauseButton, smallerButton, largerButton,
                       fewerLinesButton, moreLinesButton, fewerCaptionHistoryButton,
                       moreCaptionHistoryButton, clearWordsButton, permissionButton, simpleModeButton] {
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.font = .systemFont(ofSize: 12, weight: .medium)
            button.contentTintColor = NSColor(calibratedWhite: 0.92, alpha: 1)
        }
        selectButton.toolTip = "Select a screen area (⌘⇧R)"
        pauseButton.toolTip = "Pause or resume capture and reading (⌘P)"
        smallerButton.toolTip = "Smaller text (⌘−)"
        largerButton.toolTip = "Larger text (⌘+)"
        fewerLinesButton.toolTip = "Show fewer word-definition lines"
        moreLinesButton.toolTip = "Show more word-definition lines"
        fewerCaptionHistoryButton.toolTip = "Show fewer recent audio captions"
        moreCaptionHistoryButton.toolTip = "Show more recent audio captions"
        clearWordsButton.toolTip = "Clear displayed words and the waiting queue. New text will continue adding words."
        clearWordsButton.setAccessibilityLabel("Clear Words queue")
        fewerLinesButton.setAccessibilityLabel("Fewer definition lines")
        moreLinesButton.setAccessibilityLabel("More definition lines")
        fewerCaptionHistoryButton.setAccessibilityLabel("Fewer recent audio captions")
        moreCaptionHistoryButton.setAccessibilityLabel("More recent audio captions")
        for label in [sizeLabel, lineLabel, captionHistoryLabel] {
            label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            label.textColor = .secondaryLabelColor
        }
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
        refreshCaption()
        definitions.autoresizingMask = [.width]
        for scroll in [captionScroll, definitionScroll] {
            scroll.drawsBackground = false
            scroll.borderType = .noBorder
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            scroll.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        }
        captionScroll.documentView = caption
        definitionScroll.documentView = definitions
        captionDivider.boxType = .separator
        combinedCaptionHeight = captionScroll.heightAnchor.constraint(equalToConstant: captionAreaHeight)
        combinedCaptionHeight.priority = .defaultHigh
        combinedWordMinimumHeight = definitionScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 40)
        combinedWordMinimumHeight.priority = .defaultHigh
        status.font = .systemFont(ofSize: 11)
        status.textColor = NSColor(calibratedWhite: 0.65, alpha: 1)
        status.lineBreakMode = .byTruncatingTail
        resourceUsage.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        resourceUsage.textColor = .secondaryLabelColor
        resourceUsage.isHidden = !showsResourceUsage
        resourceUsage.setAccessibilityLabel("Ducky Reader resource usage")
        resourceUsage.toolTip = "CPU: 100% means one fully used core, so values can exceed 100%. GPU: estimated activity for Ducky's process; overlapping work can exceed 100%. macOS helper processes are excluded. Unavailable means the driver counters aren't exposed."
        permissionButton.isHidden = true
        let footer = NSStackView(views: [permissionButton, status, resourceUsage])
        footer.orientation = .vertical
        footer.alignment = .leading
        footer.spacing = 12
        interfaceViews = [controls, captureOptions, modes, footer]
        let stack = NSStackView(views: [header, captureOptions, modes, wordControls, definitionScroll, captionDivider, captionScroll, footer])
        contentStack = stack
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        contentInsets = [
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 34),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -17)
        ]
        NSLayoutConstraint.activate(contentInsets + [
            header.widthAnchor.constraint(equalTo: stack.widthAnchor),
            footer.widthAnchor.constraint(equalTo: stack.widthAnchor),
            captureOptions.widthAnchor.constraint(equalTo: stack.widthAnchor),
            modes.widthAnchor.constraint(equalTo: stack.widthAnchor),
            wordControls.widthAnchor.constraint(equalTo: stack.widthAnchor),
            captionDivider.widthAnchor.constraint(equalTo: stack.widthAnchor),
            captionDivider.heightAnchor.constraint(equalToConstant: 1),
            captionScroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            definitionScroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            status.widthAnchor.constraint(equalTo: stack.widthAnchor),
            resourceUsage.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        appearance = NSAppearance(named: .darkAqua)
        let storedSize = UserDefaults.standard.double(forKey: "captionFontSize")
        let storedLines = UserDefaults.standard.integer(forKey: "definitionLineCount")
        definitionLineCount = min(20, max(1, storedLines == 0 ? 5 : storedLines))
        let storedCaptionHistoryCount = UserDefaults.standard.integer(forKey: "audioCaptionHistoryCount")
        captionHistoryCount = min(20, max(1, storedCaptionHistoryCount == 0 ? 3 : storedCaptionHistoryCount))
        updateCaptionHistoryControls()
        let storedSilenceDelay = UserDefaults.standard.integer(forKey: "audioSilenceDelay")
        setAudioSilenceDelay(AudioSilenceDelay(rawValue: storedSilenceDelay) ?? .minimum)
        setFontSize(storedSize > 0 ? storedSize : 28)
        let storedResourceMode = UserDefaults.standard.object(forKey: "resourceMode") as? Int
        let resourceMode = storedResourceMode.flatMap(ResourceMode.init(rawValue:))
            ?? (UserDefaults.standard.bool(forKey: "performanceMode") ? .efficient : .balanced)
        setResourceMode(resourceMode)
        setMode(ReadingMode(rawValue: UserDefaults.standard.integer(forKey: "readingMode")) ?? .captions)
        setLineCount(definitionLineCount)
    }

    func setMode(_ mode: ReadingMode) {
        self.mode = mode
        modeControl.selectedSegment = mode.rawValue
        captionScroll.isHidden = !mode.includesCaptions
        showFrenchButton.isHidden = !mode.includesCaptions
        definitionScroll.isHidden = !mode.includesDefinitions
        wordControls.isHidden = simpleMode || !mode.includesDefinitions
        clearWordsButton.isHidden = !mode.includesDefinitions
        captionDivider.isHidden = simpleMode || mode != .combined
        updateCaptionHistoryVisibility()
        updateColorWordPairsVisibility()
        combinedCaptionHeight.isActive = mode == .combined
        combinedWordMinimumHeight.isActive = mode == .combined
        minSize = NSSize(width: 530, height: mode == .combined ? 380 : 250)
        UserDefaults.standard.set(mode.rawValue, forKey: "readingMode")
        if mode.includesDefinitions { fitDefinitionRows() }
    }

    @objc private func changeBackgroundOpacity() {
        UserDefaults.standard.set(opaqueBackgroundButton.state == .on, forKey: "opaqueBackground")
        applyBackgroundOpacity()
    }

    private func applyBackgroundOpacity() {
        let opaque = opaqueBackgroundButton.state == .on
        isOpaque = opaque
        backgroundColor = opaque ? .black : (simpleMode ? .clear : NSColor(calibratedWhite: 0.065, alpha: 0.94))
        contentView?.wantsLayer = true
        contentView?.layer?.backgroundColor = opaque ? NSColor.black.cgColor : nil
        contentView?.needsDisplay = true
    }

    @objc private func toggleSimpleMode() {
        simpleMode.toggle()
        if simpleMode {
            wordControls.removeArrangedSubview(clearWordsButton)
            clearWordsButton.removeFromSuperview()
            headerControls.insertArrangedSubview(clearWordsButton, at: headerControls.arrangedSubviews.count - 1)
        } else {
            headerControls.removeArrangedSubview(clearWordsButton)
            clearWordsButton.removeFromSuperview()
            wordControls.insertArrangedSubview(clearWordsButton, at: 1)
        }
        let previousFrame = frame
        styleMask = simpleMode
            ? [.borderless, .resizable, .nonactivatingPanel]
            : [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel]
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        setFrame(previousFrame, display: true)
        hasShadow = !simpleMode
        applyBackgroundOpacity()
        caption.subtitleStyle = simpleMode
        definitions.subtitleStyle = simpleMode
        captionScroll.hasVerticalScroller = !simpleMode
        definitionScroll.hasVerticalScroller = !simpleMode
        simpleModeButton.alphaValue = 1
        let insets: [CGFloat] = simpleMode ? [8, -8, 8, -8] : [22, -22, 34, -17]
        for (constraint, inset) in zip(contentInsets, insets) { constraint.constant = inset }
        contentStack.spacing = simpleMode ? 2 : 12
        simpleModeButton.title = simpleMode ? "Show controls" : "Simple mode"
        simpleModeButton.toolTip = simpleMode ? "Restore the full interface." : "Hide the controls and keep the reading text visible."
        for view in interfaceViews { view.isHidden = simpleMode }
        wordControls.isHidden = simpleMode || !mode.includesDefinitions
        captionDivider.isHidden = simpleMode || mode != .combined
        updateCaptionHistoryVisibility()
        updateColorWordPairsVisibility()
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            standardWindowButton(button)?.isHidden = simpleMode
        }
    }

    var wordSpeed: WordSpeed { WordSpeed(rawValue: speedControl.selectedSegment) ?? .medium }
    func saveWordSpeed() { UserDefaults.standard.set(wordSpeed.rawValue, forKey: "wordSpeed") }

    var showsResourceUsage: Bool { showUsageButton.state == .on }

    func saveUsageVisibility() {
        UserDefaults.standard.set(showsResourceUsage, forKey: "showResourceUsage")
        resourceUsage.isHidden = !showsResourceUsage
        if mode.includesDefinitions { fitDefinitionRows() }
    }

    var captureOptions: CaptureOptions {
        CaptureOptions(captionsOnly: captionsOnlyButton.state == .on, resourceMode: resourceMode,
                       audioSilenceDelay: audioSilenceDelay)
    }

    func saveCaptureOptions() {
        UserDefaults.standard.set(captureOptions.captionsOnly, forKey: "readCaptionsOnly")
    }

    func setResourceMode(_ mode: ResourceMode) {
        resourceMode = mode
        for button in resourceModeButtons { button.state = button.tag == mode.rawValue ? .on : .off }
        definitions.animationFrameRate = mode.animationFrameRate
        UserDefaults.standard.set(mode.rawValue, forKey: "resourceMode")
    }

    func saveCaptionOptions() {
        UserDefaults.standard.set(showFrenchButton.state == .on, forKey: "showFrenchCaptions")
        refreshCaption()
        if mode == .combined { fitDefinitionRows() }
    }

    func saveColorWordPairsOption() {
        UserDefaults.standard.set(colorWordPairsButton.state == .on, forKey: "colorMatchedAudioWords")
        refreshCaption()
    }

    func setSource(_ source: CaptureSource) {
        sourceControl.selectedSegment = source.rawValue
        updateCaptionHistoryVisibility()
        updateColorWordPairsVisibility()
        let isAudio = source == .audio
        captionsOnlyButton.isHidden = isAudio
        audioSilenceControls.isHidden = !isAudio
    }

    var audioSilenceDelay: AudioSilenceDelay {
        let delays = AudioSilenceDelay.allCases
        let index = min(max(audioSilenceDelayControl.selectedSegment, 0), delays.count - 1)
        return delays[index]
    }

    func setAudioSilenceDelay(_ delay: AudioSilenceDelay) {
        guard let index = AudioSilenceDelay.allCases.firstIndex(of: delay) else { return }
        audioSilenceDelayControl.selectedSegment = index
        UserDefaults.standard.set(delay.rawValue, forKey: "audioSilenceDelay")
    }

    func setCaptionHistoryCount(_ value: Int) {
        captionHistoryCount = min(20, max(1, value))
        UserDefaults.standard.set(captionHistoryCount, forKey: "audioCaptionHistoryCount")
        updateCaptionHistoryControls()
        if !captionHistory.isEmpty {
            captionHistory = Array(captionHistory.suffix(captionHistoryCount))
            refreshCaption()
            scrollCaptionToNewest()
        }
    }

    func showCaption(french: String, english: String, wordPairs: [WordDefinition] = [],
                     rollUp: Bool = false) {
        let item = CaptionItem(french: french, english: english, wordPairs: wordPairs)
        currentCaption = item
        if rollUp {
            if captionHistory.last != item { captionHistory.append(item) }
            captionHistory = Array(captionHistory.suffix(captionHistoryCount))
        } else {
            captionHistory.removeAll(keepingCapacity: true)
        }
        refreshCaption()
        if rollUp { scrollCaptionToNewest() }
    }

    func copyReadingContent(from source: CaptionPanel) {
        captionHistory = Array(source.captionHistory.suffix(captionHistoryCount))
        if let current = source.currentCaption {
            currentCaption = current
            refreshCaption()
            if !captionHistory.isEmpty { scrollCaptionToNewest() }
        } else {
            caption.stringValue = source.caption.stringValue
        }
        showDefinitions(source.currentEntries, animated: false, interval: 0)
    }

    private func refreshCaption() {
        let showFrench = showFrenchButton.state == .on
        caption.setAccessibilityLabel(showFrench ? "French and English captions" : "English captions")
        guard let currentCaption else { return }
        func text(for item: CaptionItem) -> String {
            showFrench && !item.french.isEmpty ? "\(item.french)\n\n\(item.english)" : item.english
        }
        let items = captionHistory.isEmpty ? [currentCaption] : Array(captionHistory.reversed())
        guard colorWordPairsButton.state == .on,
              items.contains(where: { !$0.wordPairs.isEmpty }) else {
            caption.stringValue = items.map { text(for: $0) }
                .joined(separator: "\n\n────────────────────────\n\n")
            return
        }

        let attributed = NSMutableAttributedString(string: "")
        let font = caption.font ?? .systemFont(ofSize: captionSize, weight: .medium)
        func append(_ value: String, color: NSColor) {
            attributed.append(NSAttributedString(string: value, attributes: [.font: font, .foregroundColor: color]))
        }
        for (chunkIndex, item) in items.enumerated() {
            if chunkIndex > 0 {
                append("\n\n────────────────────────\n\n", color: .secondaryLabelColor)
            }
            append(text(for: item), color: .white)
            guard !item.wordPairs.isEmpty else { continue }
            append("\n\n", color: .white)
            for (index, pair) in item.wordPairs.enumerated() {
                if index > 0 { append("\n", color: .white) }
                append("\(pair.word) — \(pair.definition)",
                       color: Self.wordPairPalette[index % Self.wordPairPalette.count])
            }
        }
        caption.setAttributedValue(attributed)
    }

    func setFontSize(_ value: CGFloat) {
        captionSize = min(72, max(14, value))
        caption.font = .systemFont(ofSize: captionSize, weight: .medium)
        sizeLabel.stringValue = "\(Int(captionSize))"
        definitions.fontSize = captionSize
        definitions.reflow()
        if mode.includesDefinitions { fitDefinitionRows() }
        if colorWordPairsButton.state == .on { refreshCaption() }
        UserDefaults.standard.set(Double(captionSize), forKey: "captionFontSize")
    }

    func setLineCount(_ value: Int) {
        definitionLineCount = min(20, max(1, value))
        lineLabel.stringValue = "\(definitionLineCount)"
        fewerLinesButton.isEnabled = definitionLineCount > 1
        moreLinesButton.isEnabled = definitionLineCount < 20
        UserDefaults.standard.set(definitionLineCount, forKey: "definitionLineCount")
        definitions.lineCount = definitionLineCount
        definitions.reflow()
        definitions.show(currentEntries, animated: false, duration: 0)
        if mode.includesDefinitions { fitDefinitionRows() }
    }

    func showDefinitions(_ entries: [WordDefinition], animated: Bool, interval: TimeInterval) {
        currentEntries = entries
        definitions.show(entries, animated: animated, duration: wordSpeed.animationDuration(interval: interval))
        scrollWordsToBottom()
    }

    private func scrollWordsToBottom() {
        contentView?.layoutSubtreeIfNeeded()
        let bottom = max(0, definitions.bounds.height - definitionScroll.contentView.bounds.height)
        definitionScroll.contentView.scroll(to: CGPoint(x: 0, y: bottom))
        definitionScroll.reflectScrolledClipView(definitionScroll.contentView)
    }

    func showMessage(_ text: String) {
        currentCaption = nil
        captionHistory.removeAll(keepingCapacity: true)
        caption.stringValue = text
        currentEntries = []
        definitions.showMessage(text)
    }

    private var captionAreaHeight: CGFloat {
        max(224, captionSize * (showFrenchButton.state == .on ? 12 : 8))
    }

    private func updateCaptionHistoryControls() {
        captionHistoryLabel.stringValue = "\(captionHistoryCount)"
        fewerCaptionHistoryButton.isEnabled = captionHistoryCount > 1
        moreCaptionHistoryButton.isEnabled = captionHistoryCount < 20
    }

    private func updateCaptionHistoryVisibility() {
        captionHistoryControls.isHidden = mode != .captions || sourceControl.selectedSegment != CaptureSource.audio.rawValue
    }

    private func updateColorWordPairsVisibility() {
        colorWordPairsButton.isHidden = !mode.includesCaptions
            || sourceControl.selectedSegment != CaptureSource.audio.rawValue
    }

    private func scrollCaptionToNewest() {
        caption.scrollRangeToVisible(NSRange(location: 0, length: 0))
    }

    private func fitDefinitionRows() {
        definitions.lineCount = definitionLineCount
        lineLabel.stringValue = "\(definitionLineCount)"
        definitions.reflow()
        let visibleFrame = (screen ?? NSScreen.main)?.visibleFrame ?? frame
        combinedCaptionHeight.constant = captionAreaHeight
        let captionSpace = mode == .combined ? captionAreaHeight + 25 : 0
        let usageSpace: CGFloat = showsResourceUsage ? 25 : 0
        let minimumHeight: CGFloat = mode == .combined ? 380 : 275
        let height = min(visibleFrame.height - 35, max(minimumHeight, definitions.rowHeight * CGFloat(definitionLineCount) + 210 + captionSpace + usageSpace))
        var next = frame
        next.size.height = height
        next.origin.y = min(frame.maxY - height, visibleFrame.maxY - height)
        next.origin.y = max(visibleFrame.minY, next.origin.y)
        setFrame(next, display: true)
        scrollWordsToBottom()
    }
}
