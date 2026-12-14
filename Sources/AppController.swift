import AppKit

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var panel: CaptionPanel!
    private let selector = RegionSelector()
    private var statusItem: NSStatusItem!
    private var capture: ScreenCapture?
    private var region: ScreenRegion?
    private var captureSession = 0
    private var paused = false
    private var selecting = false
    private var tracker = CaptionTracker()
    private var lastText = ""
    private var timer: Timer?
    private let translationQueue = DispatchQueue(label: "reader.translation", qos: .userInitiated)
    private var translator: LocalTranslator?
    private var translating = false
    private var pending: (text: String, revision: Int, session: Int)?
    private var cache: [String: String] = [:]
    private var cacheOrder: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        panel = CaptionPanel()
        panel.delegate = self
        bind(panel.selectButton, #selector(selectArea))
        bind(panel.pauseButton, #selector(togglePause))
        bind(panel.smallerButton, #selector(smallerFont))
        bind(panel.largerButton, #selector(largerFont))
        bind(panel.permissionButton, #selector(openPermissions))
        setupMenu()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel.status.stringValue = "Loading the local translator…"
        let model = modelDirectory()
        translationQueue.async {
            let result = Result { try LocalTranslator(directory: model) }
            DispatchQueue.main.async {
                switch result {
                case .success(let translator):
                    self.translator = translator
                    if self.region == nil { self.panel.status.stringValue = "French → English · entirely offline" }
                    self.drainTranslation()
                case .failure(let error): self.showError(error)
                }
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.settleText() }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(displaysChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        panel.makeKeyAndOrderFront(nil)
        return true
    }

    func windowWillClose(_ notification: Notification) { NSApp.terminate(nil) }

    private func bind(_ button: NSButton, _ action: Selector) { button.target = self; button.action = action }

    private func setupMenu() {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, _ key: String = "", modifiers: NSEvent.ModifierFlags = .command) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            item.keyEquivalentModifierMask = modifiers
            menu.addItem(item)
        }
        add("Show Captions", #selector(showPanel))
        add("Select Area…", #selector(selectArea), "r", modifiers: [.command, .shift])
        add("Pause / Resume", #selector(togglePause), "p")
        menu.addItem(.separator())
        add("Larger Captions", #selector(largerFont), "+")
        add("Smaller Captions", #selector(smallerFont), "-")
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
    @objc private func smallerFont() { panel.setFontSize(panel.captionSize - 2) }
    @objc private func largerFont() { panel.setFontSize(panel.captionSize + 2) }
    @objc private func openPermissions() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }

    @objc private func selectArea() {
        guard !selecting else { return }
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            panel.caption.stringValue = "Allow Screen Recording, then select an area."
            panel.status.stringValue = "System Settings → Privacy & Security → Screen & System Audio Recording"
            panel.permissionButton.isHidden = false
            return
        }
        panel.permissionButton.isHidden = true
        selecting = true
        captureSession += 1
        pending = nil
        let oldCapture = capture
        capture = nil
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
        guard region != nil, !selecting else { return }
        paused.toggle()
        captureSession += 1
        pending = nil
        panel.pauseButton.title = paused ? "Resume" : "Pause"
        if paused {
            let oldCapture = capture
            capture = nil
            Task { await oldCapture?.stop() }
            panel.status.stringValue = "Paused · ⌘P to resume"
        } else if let region { beginCapture(region) }
    }

    @objc private func displaysChanged() {
        guard region != nil else { return }
        captureSession += 1
        pending = nil
        let oldCapture = capture
        capture = nil
        region = nil
        Task { await oldCapture?.stop() }
        panel.caption.stringValue = "Your display layout changed. Select an area again."
        panel.status.stringValue = "Ready · French → English · offline"
    }

    private func beginCapture(_ region: ScreenRegion) {
        captureSession += 1
        let session = captureSession
        tracker.reset()
        lastText = ""
        pending = nil
        panel.pauseButton.title = "Pause"
        panel.caption.stringValue = "Watching for French text…"
        panel.status.stringValue = "\(Int(region.rect.width)) × \(Int(region.rect.height)) pt · French → English · offline"
        let capture = ScreenCapture(onText: { [weak self] text in
            guard let self, self.captureSession == session else { return }
            self.lastText = text
            self.settleText()
        }, onError: { [weak self] error in
            guard let self, self.captureSession == session else { return }
            self.showError(error)
        })
        self.capture = capture
        Task { @MainActor in
            do { try await capture.start(region) }
            catch { if self.captureSession == session { self.showError(error) } }
            // A new selection/pause may have happened during the async start.
            if self.captureSession != session { await capture.stop() }
        }
    }

    private func settleText() {
        guard capture != nil, !paused, !selecting else { return }
        let oldRevision = tracker.revision
        let action = tracker.observe(lastText, now: ProcessInfo.processInfo.systemUptime)
        if oldRevision != tracker.revision { pending = nil }
        switch action {
        case .none: break
        case .clear: panel.caption.stringValue = ""
        case .translate(let text):
            if let cached = cache[text] {
                panel.caption.stringValue = cached
            } else {
                pending = (text, tracker.revision, captureSession)
                drainTranslation()
            }
        }
    }

    private func drainTranslation() {
        guard !translating, let translator, let work = pending else { return }
        pending = nil
        guard work.session == captureSession, work.revision == tracker.revision, !paused else { return }
        translating = true
        translationQueue.async {
            let result = Result { try translator.translate(work.text) }
            DispatchQueue.main.async {
                self.translating = false
                switch result {
                case .success(let english):
                    if self.cache[work.text] == nil { self.cacheOrder.append(work.text) }
                    self.cache[work.text] = english
                    if self.cacheOrder.count > 128 { self.cache.removeValue(forKey: self.cacheOrder.removeFirst()) }
                    if work.session == self.captureSession, work.revision == self.tracker.revision, !self.paused {
                        self.panel.caption.stringValue = english
                    }
                case .failure(let error):
                    if work.session == self.captureSession, work.revision == self.tracker.revision { self.showError(error) }
                }
                self.drainTranslation()
            }
        }
    }

    private func showError(_ error: Error) {
        panel.caption.stringValue = "Couldn't read that area."
        panel.status.stringValue = error.localizedDescription
        panel.status.toolTip = error.localizedDescription
    }
}
