import AppKit

func runSelfTests() throws {
    func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw DuckyError("Self-test failed: \(message)") }
    }
    var tracker = CaptionTracker()
    try check(tracker.observe("Bonjour", now: 1) == .none, "a new caption must settle")
    try check(tracker.observe("Bonjour", now: 1.25) == .translate("Bonjour"), "stable caption")
    try check(tracker.observe("Bonjour", now: 2) == .none, "duplicate caption")
    let previousRevision = tracker.revision
    try check(tracker.observe("Bonsoir", now: 3) == .none, "changed caption must settle")
    try check(tracker.revision != previousRevision, "invalidate an in-flight translation")
    _ = tracker.observe("Bonjour", now: 3.1)
    try check(tracker.observe("Bonjour", now: 3.4) == .translate("Bonjour"), "a returning caption must be emitted again")
    _ = tracker.observe("", now: 4)
    try check(tracker.observe("", now: 4.25) == .none, "brief OCR blanks must not flicker")
    try check(tracker.observe("", now: 4.9) == .clear, "clear text that disappeared")
    tracker.reset()
    try check(tracker.candidate.isEmpty, "reset on a new region")

    let assembled = TextReader.assemble([
        OCRLine(text: "le monde !", bounds: CGRect(x: 0.3, y: 0.7, width: 0.4, height: 0.1)),
        OCRLine(text: "Comment allez-vous ?", bounds: CGRect(x: 0.1, y: 0.3, width: 0.7, height: 0.1)),
        OCRLine(text: "Bonjour", bounds: CGRect(x: 0.1, y: 0.7, width: 0.15, height: 0.1))
    ])
    try check(assembled == "Bonjour le monde ! Comment allez-vous ?", "OCR reading order")
    try check(TextReader.assemble([OCRLine(text: "This is a long English sentence already.", bounds: .zero)]).isEmpty,
              "skip confidently English passages")
    print("PASS caption stability, duplicate suppression, stale-result revision, clearing, and reading order")

    let start = ProcessInfo.processInfo.systemUptime
    let translator = try LocalTranslator(directory: modelDirectory())
    let samples: [(String, [String])] = [
        ("Bonjour le monde !", ["hello", "world"]),
        ("Je voudrais acheter un billet de train pour demain.", ["ticket", "tomorrow"]),
        ("Les enfants jouent dans le jardin pendant que nous préparons le dîner.", ["children", "garden"]),
        ("Où se trouve la bibliothèque la plus proche ?", ["library"]),
        ("C’est une très bonne idée.", ["good", "idea"])
    ]
    for (french, expected) in samples {
        let tick = ProcessInfo.processInfo.systemUptime
        let english = try translator.translate(french)
        try check(expected.allSatisfy { english.lowercased().contains($0) }, "translation: \(french) → \(english)")
        print(String(format: "PASS %.0f ms · %@ → %@", (ProcessInfo.processInfo.systemUptime - tick) * 1000, french, english))
    }

    // Exercise the actual Vision OCR path with an image rendered locally.
    let width = 1400, height = 260
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        throw DuckyError("Unable to create OCR test image.")
    }
    context.setFillColor(NSColor.white.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    ("Le prochain train arrive dans cinq minutes." as NSString).draw(
        at: CGPoint(x: 45, y: 110),
        withAttributes: [.font: NSFont.systemFont(ofSize: 48), .foregroundColor: NSColor.black])
    NSGraphicsContext.restoreGraphicsState()
    guard let image = context.makeImage() else { throw DuckyError("Unable to render OCR test image.") }
    let french = try TextReader.recognize(image)
    let english = try translator.translate(french)
    try check(french.lowercased().contains("prochain train"), "Vision must recognize the French test image: \(french)")
    try check(english.lowercased().contains("train") && english.lowercased().contains("five minutes"),
              "OCR → English end to end: \(english)")
    print("PASS image → OCR → English: \(english)")
    print(String(format: "All checks passed in %.2f seconds. No screen permission or network is needed for these tests.",
                 ProcessInfo.processInfo.systemUptime - start))
}
