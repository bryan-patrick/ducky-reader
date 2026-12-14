import AppKit

// A local visual target for manually verifying the real screen-capture path.
// This fixture is not included in the production app.
final class Fixture: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private let label = NSTextField(wrappingLabelWithString: "Le prochain train arrive dans cinq minutes.")
    private let examples = [
        "Le prochain train arrive dans cinq minutes.",
        "Je voudrais acheter un billet pour demain.",
        "Les enfants jouent dans le jardin.",
        "", "This is an English sentence that needs no translation."
    ]
    private var index = 0
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        window = NSWindow(contentRect: CGRect(x: 120, y: 360, width: 1000, height: 280),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "French caption test"
        window.isReleasedWhenClosed = false
        let content = NSView()
        window.contentView = content
        label.font = .systemFont(ofSize: 36)
        label.textColor = .black
        label.translatesAutoresizingMaskIntoConstraints = false
        let next = NSButton(title: "Next sample", target: self, action: #selector(nextSample))
        next.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(label)
        content.addSubview(next)
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor.white.cgColor
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 35),
            label.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -35),
            label.topAnchor.constraint(equalTo: content.topAnchor, constant: 65),
            next.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 35),
            next.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -25)
        ])
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc private func nextSample() {
        index = (index + 1) % examples.count
        label.stringValue = examples[index]
    }
}
let application = NSApplication.shared
let fixture = Fixture()
application.delegate = fixture
application.run()
