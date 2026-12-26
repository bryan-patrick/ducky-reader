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

    try check(FrenchWords.extract("Bonjour, bonjour ! L’ami est là aujourd’hui.") == ["Bonjour", "L’ami", "est", "là", "aujourd’hui"],
              "word tokenization preserves accents and apostrophes while suppressing repeats")
    let entries = [WordDefinition(word: "chat", definition: "cat"),
                   WordDefinition(word: "jardin", definition: "garden"),
                   WordDefinition(word: "pomme", definition: "apple")]
    var feed = DefinitionFeed()
    feed.append(entries, now: 0)
    feed.append(entries, now: 0)
    try check(feed.pendingCount == 3, "do not queue the same words on every OCR frame")
    try check(feed.advance(now: 1, speed: .medium), "first word can appear immediately")
    try check(!feed.advance(now: 2, speed: .medium), "normal definition reading interval")
    try check(feed.advance(now: 3, speed: .medium), "next word enters")
    try check(feed.lines(limit: 2).map(\.word) == ["chat", "jardin"], "new words enter at the bottom")
    try check(feed.lines(limit: 1).map(\.word) == ["jardin"], "honor the selected line limit")
    try check(!feed.advance(now: 6, speed: .slow), "slow definitions hold for four seconds")
    try check(feed.advance(now: 7.1, speed: .slow), "slow queue eventually advances")
    try check(feed.lines(limit: 20).map(\.word) == ["chat", "jardin", "pomme"], "older rows move upward")
    try check(feed.lines(limit: 2).map(\.word) == ["jardin", "pomme"], "keep the newest rows when older rows leave the top")
    feed.reset()
    try check(feed.pendingCount == 0 && feed.visible.isEmpty, "clear the queue when switching modes or areas")
    var slowCaptions = ReadingQueue<String>(maximumCount: 2)
    slowCaptions.append("First caption")
    slowCaptions.append("Second caption")
    try check(slowCaptions.next(now: 1, interval: 4) == "First caption", "slow captions retain FIFO order")
    try check(slowCaptions.next(now: 3, interval: 4) == nil, "slow captions preserve reading time")
    try check(slowCaptions.next(now: 5, interval: 4) == "Second caption", "slow captions advance after the hold")
    slowCaptions.append("old")
    slowCaptions.append("new")
    slowCaptions.append("newest")
    try check(slowCaptions.pending == ["new", "newest"], "bound a slow queue when incoming text outpaces reading")
    print("PASS word extraction, line limits, bottom entry ordering, and both reading speeds")

    let start = ProcessInfo.processInfo.systemUptime
    let translator = try LocalTranslator(directory: modelDirectory())
    for (word, expected) in [("chat", "cat"), ("jardin", "garden"), ("pomme", "apple")] {
        guard let pair = try translator.translateWord(word) else { throw DuckyError("Missing word match: \(word)") }
        try check(pair.word == word && pair.definition.lowercased().contains(expected), "simple word pair: \(pair.line)")
    }
    print("PASS simple French word → English pairs")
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
