import AppKit

func modelDirectory() -> URL {
    Bundle.main.resourceURL!.appendingPathComponent("model", isDirectory: true)
}

let arguments = Array(CommandLine.arguments.dropFirst())
if !arguments.isEmpty {
    do {
        switch arguments[0] {
        case "--help", "-h":
            print("""
            Ducky Reader — offline French screen captions

            ducky-reader                       Open the caption window
            ducky-reader --translate "Bonjour"  Translate text locally in the terminal
            ducky-reader --define "Les chats"    Translate individual French words
            ducky-reader --self-test            Check the bundled translator and image OCR
            ducky-reader --version              Print the version

            In the app: Select area, then drag over French text. A− / A+ adjusts the font.
            Shortcuts when the app is focused: ⌘⇧R select, ⌘P pause, ⌘− / ⌘+ font, ⌘Q quit.
            Screen Recording permission is required for screen captions.
            """)
        case "--version": print("Ducky Reader 1.1.0")
        case "--translate":
            guard arguments.count > 1 else { throw DuckyError("Pass French text after --translate.") }
            let translator = try LocalTranslator(directory: modelDirectory())
            print(try translator.translate(arguments.dropFirst().joined(separator: " ")))
        case "--define":
            guard arguments.count > 1 else { throw DuckyError("Pass French words after --define.") }
            let translator = try LocalTranslator(directory: modelDirectory())
            for word in FrenchWords.extract(arguments.dropFirst().joined(separator: " ")) {
                if let pair = try translator.translateWord(word) { print(pair.line) }
            }
        case "--self-test": try runSelfTests()
        default: throw DuckyError("Unknown option: \(arguments[0]). Use --help.")
        }
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
        exit(1)
    }
}

MainActor.assumeIsolated {
    let application = NSApplication.shared
    let controller = AppController()
    application.delegate = controller
    withExtendedLifetime(controller) { application.run() }
}
