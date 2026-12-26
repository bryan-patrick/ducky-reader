import AppKit

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private struct Work {
        let text: String
        let revision: Int
        let session: Int
        let generation: Int
        let mode: ReadingMode
        let colorMatchWords: Bool
    }
    private enum Output { case caption(String, [WordDefinition]), definitions([WordDefinition]) }
    private var panel: CaptionPanel!
    private var panels: [CaptionPanel] = []
    private var activePanel: CaptionPanel {
        (NSApp.keyWindow as? CaptionPanel).flatMap { panels.contains($0) ? $0 : nil } ?? panel
    }
    private func reader(for sender: Any?) -> CaptionPanel {
        if let view = sender as? NSView, let owner = view.window as? CaptionPanel,
           panels.contains(owner) { return owner }
        return activePanel
    }
    private let selector = RegionSelector()
    private var statusItem: NSStatusItem!
    private var capture: ScreenCapture?
    private var region: ScreenRegion?
    private var captureSession = 0
    private var generation = 0
    private var paused = false
    private var selecting = false
    private var requestedPermission = false
    private var tracker = CaptionTracker()
    private var lastText = ""
    private var timer: Timer?
    private let resourceUsageMonitor = ResourceUsageMonitor()
    private let processingQueue = DispatchQueue(label: "reader.translation")
    private var translator: LocalTranslator?
    private var workCancellation: WorkCancellation?
    private var processing = false
    private var pending: Work?
    private var audioWork: [Work] = []
    private var source: CaptureSource = .screen
    private var audioStatus = "French audio → English"
    private var audioRevision = 0
    private var cache: [String: String] = [:]
    private var cacheOrder: [String] = []
    private var definitionFeed = DefinitionFeed()
    private var mode: ReadingMode {
        let captions = panels.contains { $0.mode.includesCaptions }
        let words = panels.contains { $0.mode.includesDefinitions }
        return captions && words ? .combined : (words ? .definitions : .captions)
    }
    private var wordSpeed: WordSpeed { panel.wordSpeed }
    private var active: Bool { capture != nil }


    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        panel = CaptionPanel()
        panels = [panel]
        configurePanel(panel)
        setupMenu()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel.status.stringValue = "French → English"
        updateUsageMonitoring()
        let model = modelDirectory()
        processingQueue.async(qos: panel.resourceMode.workQoS) {
            let result = Result { try LocalTranslator(directory: model) }
            DispatchQueue.main.async {
                switch result {
                case .success(let resources):
                    self.translator = resources
                    self.updateStatus()
                    self.drainWork()
                    self.tick()
                case .failure(let error): self.showError(error)
                }
            }
        }
        timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer!, forMode: .common)
        NotificationCenter.default.addObserver(self, selector: #selector(displaysChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)

    }

    private func configurePanel(_ panel: CaptionPanel) {
        panel.delegate = self
        bind(panel.selectButton, #selector(selectArea))
        bind(panel.pauseButton, #selector(togglePause))
        bind(panel.smallerButton, #selector(smallerFont(_:)))
        bind(panel.largerButton, #selector(largerFont(_:)))
        bind(panel.permissionButton, #selector(openPermissions))
        bind(panel.fewerLinesButton, #selector(fewerLines(_:)))
        bind(panel.moreLinesButton, #selector(moreLines(_:)))
        bind(panel.fewerCaptionHistoryButton, #selector(fewerCaptionHistory(_:)))
        bind(panel.moreCaptionHistoryButton, #selector(moreCaptionHistory(_:)))
        bind(panel.clearWordsButton, #selector(clearWords))
        bind(panel.showFrenchButton, #selector(changeCaptionOptions(_:)))
        bind(panel.colorWordPairsButton, #selector(changeColorWordPairs(_:)))
        bind(panel.showUsageButton, #selector(changeUsageVisibility(_:)))
        bind(panel.captionsOnlyButton, #selector(changeCaptureOptions(_:)))
        for button in panel.resourceModeButtons { bind(button, #selector(changeCaptureOptions(_:))) }
        panel.speedControl.target = self
        panel.speedControl.action = #selector(changeWordSpeed(_:))
        panel.modeControl.target = self
        panel.modeControl.action = #selector(changeMode(_:))
        panel.sourceControl.target = self
        panel.sourceControl.action = #selector(changeSource(_:))
        panel.audioSilenceDelayControl.target = self
        panel.audioSilenceDelayControl.action = #selector(changeAudioSilenceDelay(_:))
    }

    @objc private func newReaderWindow() {
        let source = activePanel
        let extra = CaptionPanel(savesFrame: false)
        extra.setMode(source.mode)
        extra.setResourceMode(panel.resourceMode)
        extra.captionsOnlyButton.state = panel.captionsOnlyButton.state
        extra.colorWordPairsButton.state = source.colorWordPairsButton.state
        extra.setAudioSilenceDelay(source.audioSilenceDelay)
        extra.speedControl.selectedSegment = panel.speedControl.selectedSegment
        extra.pauseButton.title = panel.pauseButton.title
        extra.status.stringValue = source.status.stringValue
        extra.status.toolTip = source.status.toolTip
        extra.permissionButton.isHidden = source.permissionButton.isHidden
        extra.resourceUsage.stringValue = source.resourceUsage.stringValue
        extra.copyReadingContent(from: source)
        extra.setSource(self.source)
        extra.selectButton.title = panel.selectButton.title
        extra.captionsOnlyButton.isEnabled = self.source == .screen
        configurePanel(extra)
        panels.append(extra)
        var origin = NSPoint(x: source.frame.minX + 30, y: source.frame.maxY - 30)
        if let screen = source.screen {
            origin.x = max(screen.visibleFrame.minX, min(origin.x, screen.visibleFrame.maxX - extra.frame.width))
            origin.y = min(screen.visibleFrame.maxY, max(origin.y, screen.visibleFrame.minY + extra.frame.height))
        }
        extra.setFrameTopLeftPoint(origin)
        extra.makeKeyAndOrderFront(nil)
        updateUsageMonitoring()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        panel.makeKeyAndOrderFront(nil)
        return true
    }
    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? CaptionPanel else { return }
        panels.removeAll { $0 === closing }
        guard let first = panels.first else { NSApp.terminate(nil); return }
        if panel === closing { panel = first }
        updateUsageMonitoring()
    }
    private func bind(_ button: NSButton, _ action: Selector) { button.target = self; button.action = action }

    private func setupMenu() {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, _ key: String = "", modifiers: NSEvent.ModifierFlags = .command) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            item.keyEquivalentModifierMask = modifiers
            menu.addItem(item)
        }
        add("Show Reader", #selector(showPanel))
        add("New Reader Window", #selector(newReaderWindow), "n")
        add("Select Area…", #selector(selectArea), "r", modifiers: [.command, .shift])
        add("Pause / Resume", #selector(togglePause), "p")
        menu.addItem(.separator())
        add("Captions", #selector(captionMode), "1")
        add("Words", #selector(definitionMode), "2")
        add("Combined", #selector(combinedMode), "3")
        add("Larger Text", #selector(largerFont(_:)), "+")
        add("Smaller Text", #selector(smallerFont(_:)), "-")
        menu.addItem(.separator())
        add("Quit Ducky Reader", #selector(quit), "q")
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "captions.bubble", accessibilityDescription: "Ducky Reader")
        statusItem.menu = menu
        let main = NSMenu()
        let root = NSMenuItem()
        root.submenu = menu.copy() as? NSMenu
        main.addItem(root)
        NSApp.mainMenu = main
    }

    @objc private func showPanel() { panel.makeKeyAndOrderFront(nil) }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func smallerFont(_ sender: Any?) {
        let target = reader(for: sender)
        target.setFontSize(target.captionSize - 2)
    }
    @objc private func largerFont(_ sender: Any?) {
        let target = reader(for: sender)
        target.setFontSize(target.captionSize + 2)
    }
    @objc private func fewerLines(_ sender: Any?) {
        let target = reader(for: sender)
        target.setLineCount(target.definitionLineCount - 1)
        refreshDefinitions()
    }
    @objc private func moreLines(_ sender: Any?) {
        let target = reader(for: sender)
        target.setLineCount(target.definitionLineCount + 1)
        refreshDefinitions()
    }
    @objc private func fewerCaptionHistory(_ sender: Any?) {
        let target = reader(for: sender)
        target.setCaptionHistoryCount(target.captionHistoryCount - 1)
    }
    @objc private func moreCaptionHistory(_ sender: Any?) {
        let target = reader(for: sender)
        target.setCaptionHistoryCount(target.captionHistoryCount + 1)
    }
    @objc private func clearWords() {
        workCancellation?.cancel()
        generation += 1
        pending = nil
        audioWork.removeAll()
        definitionFeed.reset()
        // Keep the tracker so the current phrase isn't queued again after clearing.
        refreshDefinitions()
        updateStatus()
    }
    @objc private func captionMode() { activePanel.modeControl.selectedSegment = 0; changeMode(activePanel.modeControl) }
    @objc private func definitionMode() { activePanel.modeControl.selectedSegment = 1; changeMode(activePanel.modeControl) }
    @objc private func combinedMode() { activePanel.modeControl.selectedSegment = 2; changeMode(activePanel.modeControl) }
    @objc private func openPermissions() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }
    @objc private func changeMode(_ sender: Any?) {
        let target = reader(for: sender)
        let next = ReadingMode(rawValue: target.modeControl.selectedSegment) ?? .captions
        guard next != target.mode else { return }
        target.setMode(next)
        resetPresentation()
        if source == .audio {
            showMessage(active ? "Listening for French speech…" : "Click Start audio to translate French sound playing on your Mac.")
        } else {
            showMessage(active ? "Watching for French \(mode.includesCaptions ? "text" : "words")…" : "Select an area containing French text.")
        }
        updateStatus()
        tick()
    }

    @objc private func changeWordSpeed(_ sender: Any?) {
        let speed = reader(for: sender).speedControl.selectedSegment
        for reader in panels { reader.speedControl.selectedSegment = speed }
        panel.saveWordSpeed()
        definitionFeed.deferNext(now: ProcessInfo.processInfo.systemUptime)
    }

    @objc private func changeCaptionOptions(_ sender: Any?) { reader(for: sender).saveCaptionOptions() }
    @objc private func changeColorWordPairs(_ sender: Any?) { reader(for: sender).saveColorWordPairsOption() }
    @objc private func changeAudioSilenceDelay(_ sender: NSSegmentedControl) {
        let delay = reader(for: sender).audioSilenceDelay
        for reader in panels { reader.setAudioSilenceDelay(delay) }
        capture?.setAudioSilenceDelay(delay)
    }

    @objc private func changeUsageVisibility(_ sender: Any?) {
        reader(for: sender).saveUsageVisibility()
        updateUsageMonitoring()
    }

    @objc private func changeSource(_ sender: NSSegmentedControl) {
        guard !selecting else { sender.selectedSegment = source.rawValue; return }
        guard let next = CaptureSource(rawValue: sender.selectedSegment), next != source else { return }
        source = next
        captureSession += 1
        let session = captureSession
        resetPresentation()
        lastText = ""
        paused = false
        let oldCapture = capture
        capture = nil
        for reader in panels {
            reader.setSource(next)
            reader.selectButton.title = next == .audio ? "Start audio" : "Select area"
            reader.selectButton.toolTip = next == .audio ? "Translate French audio playing on your Mac" : "Select a screen area (⌘⇧R)"
            reader.captionsOnlyButton.isEnabled = next == .screen
            reader.pauseButton.title = "Pause"
        }
        showMessage(next == .audio ? "Preparing French audio translation…" : "Select an area containing French text.")
        updateStatus()
        Task { @MainActor in
            await oldCapture?.stop()
            guard self.captureSession == session else { return }
            if next == .audio { self.selectArea() }
        }
    }

    private func updateUsageMonitoring() {
        resourceUsageMonitor.stop()
        guard panels.contains(where: { $0.showsResourceUsage }) else { return }
        for reader in panels { reader.resourceUsage.stringValue = "Ducky CPU —  ·  GPU —" }
        resourceUsageMonitor.start { [weak self] snapshot in
            for reader in self?.panels ?? [] { reader.resourceUsage.stringValue = snapshot.text }
        }
    }

    @objc private func changeCaptureOptions(_ sender: NSButton) {
        let source = reader(for: sender)
        let captionsOnlyChanged = sender === source.captionsOnlyButton
        if captionsOnlyChanged {
            for reader in panels { reader.captionsOnlyButton.state = source.captionsOnlyButton.state }
            source.saveCaptureOptions()
        } else {
            guard let resourceMode = ResourceMode(rawValue: sender.tag), resourceMode != panel.resourceMode else { return }
            for reader in panels { reader.setResourceMode(resourceMode) }
        }
        guard self.source == .screen, let region, !selecting else { return }
        workCancellation?.cancel()
        captureSession += 1
        let session = captureSession
        let oldCapture = capture
        capture = nil
        if captionsOnlyChanged {
            resetPresentation()
            showMessage(paused ? "Paused." : "Watching for French text…")
        }
        Task { @MainActor in
            await oldCapture?.stop()
            guard self.captureSession == session, !self.paused, !self.selecting else { return }
            self.beginCapture(region, reset: false)
        }
    }

    @objc private func selectArea() {
        guard !selecting else { return }
        if source == .audio {
            guard #available(macOS 26.0, *) else {
                let alert = NSAlert()
                alert.messageText = "Audio translation requires macOS 26 or later"
                alert.informativeText = "Update macOS to use Apple's on-device speech recognition. You can keep using Screen mode on this Mac."
                alert.runModal()
                showMessage("Choose Screen to translate visible French text.")
                return
            }
        }
        var permitted = CGPreflightScreenCaptureAccess()
        if !permitted, !requestedPermission {
            requestedPermission = true
            permitted = CGRequestScreenCaptureAccess()
        }
        guard permitted else { showPermissionHelp(); return }
        for reader in panels { reader.permissionButton.isHidden = true }
        workCancellation?.cancel()
        captureSession += 1
        pending = nil
        let oldCapture = capture
        capture = nil
        if source == .audio {
            paused = false
            let session = captureSession
            Task { @MainActor in
                await oldCapture?.stop()
                guard self.captureSession == session else { return }
                self.beginCapture(nil)
            }
            return
        }
        selecting = true
        Task { @MainActor in
            await oldCapture?.stop()
            self.selector.select { [weak self] selection in
                guard let self else { return }
                self.selecting = false
                if let selection { self.region = selection; self.paused = false }
                if let region = self.region, !self.paused { self.beginCapture(region) }
                self.panel.orderFrontRegardless()
            }
        }
    }

    @objc private func togglePause() {
        guard (source == .audio ? active || paused : region != nil), !selecting else { return }
        paused.toggle()
        workCancellation?.cancel()
        captureSession += 1
        pending = nil
        audioWork.removeAll()
        for reader in panels { reader.pauseButton.title = paused ? "Resume" : "Pause" }
        if paused {
            let oldCapture = capture
            capture = nil
            Task { await oldCapture?.stop() }
        } else {
            let now = ProcessInfo.processInfo.systemUptime
            definitionFeed.deferNext(now: now)
            if source == .audio { beginCapture(nil, reset: false) }
            else if let region { beginCapture(region, reset: false) }
        }
        updateStatus()
    }

    @objc private func displaysChanged() {
        guard source == .screen, region != nil else { return }
        workCancellation?.cancel()
        captureSession += 1
        let oldCapture = capture
        capture = nil
        region = nil
        resetPresentation()
        Task { await oldCapture?.stop() }
        showMessage("Your display layout changed. Select an area again.")
        updateStatus()
    }

    private func resetPresentation() {
        workCancellation?.cancel()
        generation += 1
        tracker.reset()
        pending = nil
        definitionFeed.reset()
        audioWork.removeAll()
    }

    private func beginCapture(_ region: ScreenRegion?, reset: Bool = true) {
        workCancellation?.cancel()
        captureSession += 1
        let session = captureSession
        if reset { resetPresentation(); showMessage(source == .audio ? "Preparing French audio translation…" : "Watching for French text…") }
        tracker.reset()
        lastText = ""
        pending = nil
        for reader in panels { reader.pauseButton.title = "Pause" }
        let capture = ScreenCapture(options: panel.captureOptions, source: source, onStatus: { [weak self] status in
            guard let self, self.captureSession == session else { return }
            self.audioStatus = status
            self.updateStatus()
        }, confirmDownload: { [weak self] language in
            guard let self, self.captureSession == session else { return false }
            let alert = NSAlert()
            alert.messageText = "Download \(language) speech recognition?"
            alert.informativeText = "Audio translation needs an Apple speech model that isn't installed yet. Download it now using an internet connection. After installation, speech recognition and translation run on your Mac."
            alert.addButton(withTitle: "Download")
            alert.addButton(withTitle: "Cancel")
            return alert.runModal() == .alertFirstButtonReturn
        }, onText: { [weak self] text in
            guard let self, self.captureSession == session else { return }
            if self.source == .audio {
                self.audioRevision += 1
                let colorMatchWords = self.panels.contains {
                    $0.mode.includesCaptions && $0.colorWordPairsButton.state == .on
                }
                self.audioWork.append(Work(text: text, revision: self.audioRevision, session: session,
                                           generation: self.generation, mode: self.mode,
                                           colorMatchWords: colorMatchWords))
                // Keep live audio near the present if translation falls behind.
                if self.audioWork.count > 8 { self.audioWork.removeFirst() }
                self.drainWork()
                return
            }
            self.lastText = text
            self.tick()
        }, onError: { [weak self] error in
            guard let self, self.captureSession == session else { return }
            self.showError(error)
        })
        self.capture = capture
        updateStatus()
        Task { @MainActor in
            do { try await capture.start(region) }
            catch is CancellationError {
                await capture.stop()
                if self.captureSession == session {
                    self.capture = nil
                    self.audioStatus = "Audio setup cancelled"
                    self.showMessage("Click Start audio when you're ready.")
                    self.updateStatus()
                }
            }
            catch { if self.captureSession == session { self.showError(error) } }
            if self.captureSession != session { await capture.stop() }
        }
    }

    private func tick() {
        guard active, !paused, !selecting else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if source == .screen {
            let oldRevision = tracker.revision
            let action = tracker.observe(lastText, now: now)
            if oldRevision != tracker.revision { pending = nil }
            switch action {
            case .none: break
            case .clear:
                if mode.includesCaptions { showCaption(french: "", english: "") }
            case .translate(let text):
                if mode.includesCaptions, let cached = cache[text] { showCaption(french: text, english: cached) }
                if mode.includesDefinitions || cache[text] == nil {
                    pending = Work(text: text, revision: tracker.revision, session: captureSession,
                                   generation: generation, mode: mode, colorMatchWords: false)
                    drainWork()
                }
            }
        }
        if mode.includesDefinitions {
            if definitionFeed.advance(now: now, speed: wordSpeed) { refreshDefinitions(animated: true) }
        }
        updateStatus()
    }

    private func refreshDefinitions(animated: Bool = false) {
        for reader in panels where reader.mode.includesDefinitions {
            reader.showDefinitions(definitionFeed.lines(limit: 20), animated: animated, interval: definitionFeed.displayInterval)
        }
    }

    private func drainWork() {
        guard !processing, let translator else { return }
        let next = source == .audio ? (audioWork.isEmpty ? nil : audioWork.removeFirst()) : pending
        guard let work = next else { return }
        if source == .screen { pending = nil }
        guard work.session == captureSession, work.generation == generation, !paused else { return }
        processing = true
        let cancellation = WorkCancellation()
        workCancellation = cancellation
        let cachedCaption = cache[work.text]
        processingQueue.async(qos: panel.resourceMode.workQoS) {
            let result = Result { () throws -> Output in
                var wordPairs: [WordDefinition] = []
                if work.mode.includesDefinitions || work.colorMatchWords {
                    var addedDefinitions = Set<String>()
                    let words = work.colorMatchWords
                        ? FrenchWords.tokens(in: work.text)
                        : FrenchWords.extract(work.text)
                    for word in words.prefix(96) {
                        if cancellation.isCancelled { break }
                        guard let pair = try translator.translateWord(word) else { continue }
                        if work.colorMatchWords { wordPairs.append(pair) }
                        if work.mode.includesDefinitions, addedDefinitions.insert(pair.key).inserted {
                            DispatchQueue.main.async {
                                guard work.session == self.captureSession, work.generation == self.generation,
                                      !self.paused else { return }
                                self.definitionFeed.append([pair], chunkID: work.revision)
                                self.tick()
                            }
                        }
                    }
                }
                guard work.mode.includesCaptions, !cancellation.isCancelled else { return .definitions([]) }
                let english = try cachedCaption ?? translator.translate(work.text)
                return .caption(english, wordPairs)
            }
            DispatchQueue.main.async {
                self.processing = false
                let current = work.session == self.captureSession && work.generation == self.generation && !self.paused
                switch result {
                case .success(.caption(let english, let wordPairs)):
                    if self.cache[work.text] == nil { self.cacheOrder.append(work.text) }
                    self.cache[work.text] = english
                    if self.cacheOrder.count > 128 { self.cache.removeValue(forKey: self.cacheOrder.removeFirst()) }
                    if current && (self.source == .audio || work.revision == self.tracker.revision) {
                        self.showCaption(french: work.text, english: english, wordPairs: wordPairs)
                    }
                case .success(.definitions(let entries)):
                    if current { self.definitionFeed.append(entries, chunkID: work.revision) }
                case .failure(let error):
                    if current { self.showError(error) }
                }
                self.drainWork()
                self.tick()
            }
        }
    }

    private func showCaption(french: String, english: String, wordPairs: [WordDefinition] = []) {
        for reader in panels {
            reader.showCaption(french: french, english: english, wordPairs: wordPairs,
                               rollUp: source == .audio && reader.mode == .captions)
        }
    }

    private func showMessage(_ text: String) {
        for reader in panels { reader.showMessage(text) }
    }

    private func updateStatus() {
        for reader in panels where reader.permissionButton.isHidden {
            reader.status.stringValue = source == .audio ? audioStatus : "French → English"
        }
    }

    private func showPermissionHelp() {
        showMessage("Allow Screen Recording, then quit and reopen Ducky Reader.")
        for reader in panels {
            reader.status.stringValue = "System Settings → Privacy & Security → Screen & System Audio Recording"
            reader.permissionButton.isHidden = false
        }
    }

    private func showError(_ error: Error) {
        workCancellation?.cancel()
        captureSession += 1
        pending = nil
        audioWork.removeAll()
        let oldCapture = capture
        capture = nil
        Task { await oldCapture?.stop() }
        if (error as NSError).code == -3801 { showPermissionHelp(); return }
        showMessage(source == .audio ? "Couldn't translate Mac audio. Click Start audio to retry." : "Couldn't read that area.")
        for reader in panels {
            reader.status.stringValue = error.localizedDescription
            reader.status.toolTip = error.localizedDescription
        }
    }
}
