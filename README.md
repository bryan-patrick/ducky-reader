# Ducky Reader

French → English captions and word pairs from a selected area of your Mac screen.

```sh
./ducky-reader
```

Click **Select area**, then drag over the French text.

Choose **Audio** to translate French sound playing on your Mac without visible subtitles. Audio mode requires macOS 26 or later and a Mac supported by Apple's on-device SpeechTranscriber. It prefers Canadian French when Apple provides that locale, otherwise French. If the speech model is missing, Ducky asks before downloading Apple's language assets and shows download progress. After installation, recognition and translation run locally. Cancel leaves capture stopped; click **Start audio** to retry. Audio mode listens to Mac playback, not the microphone, and does not process screen images. Other apps playing sound may also be heard. Pause stops listening; Resume reconnects. Recognition adds a delay and may mishear music, overlapping dialogue, or accents.

- **Captions** translates complete passages immediately, without a speed control.
- **Words** shows simple pairs such as `chat — cat`. New words enter at the bottom and gently push older rows upward.
- Words without a recorded French → English match are skipped entirely. They do not create a row or affect the reading pace.
- **Lines − / +**, in Words, chooses **1–20 visible rows** independently of font size.
- **A− / A+** adjusts the text size in either mode.
- **Slow / Medium / Fast**, in Words, controls the reading pace. Slow gives each word four seconds, Medium uses 1.6 seconds, and Fast follows the recent average arrival rate with smoothing and gradual queue catch-up. The selected word speed is remembered.
- **Pause / Resume** freezes and resumes both capture and the reading queue.
- **Read captions only**, in the top options, applies to Captions, Words, and Combined. It accepts one compact block of up to three consistently sized subtitle-like lines, favoring the top and bottom center equally. Local contrast around the text adds confidence for light or dark lettering, outlines, and backing boxes. Frames without a strong match are ignored. This is a visual heuristic: menus can resemble subtitles, and unusual subtitle layouts may be missed. A tight selection around the subtitles helps.
- **Performance mode**, beside it, reduces capture from four scans per second to two and lowers the image-size limit from 2560 to 1600 pixels. OCR also requests background processing. Updates can be slower and very small text may be harder to read.

Repeated words in overlapping screen text are suppressed. Queued words remain available to read after the source changes. Switching modes or selecting a new area starts a fresh queue. The font size, line count, mode, window position, word speed, caption-only setting, and performance setting are remembered. Both new options apply to Captions and Words, and can be changed without selecting the area again.

The footer simply says **French → English**. Drag or resize the window as needed. If the chosen number of rows exceeds the available screen space, the word list can scroll.

The selection stays at fixed screen coordinates. Select again after moving the source window or changing the display layout. Closing the reader window quits the app. Keyboard shortcuts while focused: `⌘1` Captions, `⌘2` Words, `⌘P` Pause, `⌘⇧R` select area, `⌘−` / `⌘+` text size, `⌘Q` quit.

## Screen permission

On first use, allow **Ducky Reader** in System Settings → Privacy & Security → Screen & System Audio Recording. Quit and reopen if macOS requests it.

Builds reuse a local signing certificate so macOS can recognize the app across updates. When switching from an older ad-hoc signed build, you may need to quit Ducky Reader, remove its old entry with the minus button in these settings, add `dist/Ducky Reader.app` with the plus button, enable it, then reopen using `./start`. Repeatedly reopening without replacing the stale entry does not repair an identity mismatch.

## One self-contained app

The only app is `dist/Ducky Reader.app`. It bundles its translation model, tokenizers, native engine, and compact word-match table. Screen reading and translation run locally without accounts, subscriptions, remote APIs, or model servers. Audio mode can download a missing Apple speech model after confirmation; speech recognition then runs on-device. Captured images, audio, and recognized text stay in memory.

You can copy that app elsewhere; it does not need the repository or build tools to run. It targets Apple Silicon with macOS 15 or later. Clear text works best; protected video can be blank. Word translations are isolated meanings and can be ambiguous without sentence context.

Terminal commands:

```sh
./ducky-reader --translate "Le prochain train arrive dans cinq minutes."
./ducky-reader --define "Le chat joue dans le jardin."
```

## Building and checking

The initial build needs Xcode or compatible Command Line Tools, Python 3.10+, git, and internet access. All build tools are installed inside this project's `build/` directory. The app uses fixed native-library versions and verifies the model archive checksum.

```sh
bash scripts/build.sh
# Rebuild using already-downloaded components:
bash scripts/build.sh --offline
# Verify the packaged app with all network access blocked:
bash scripts/verify.sh
```

Verification checks signatures, runtime libraries, OCR, sentence and word translation, queue ordering, line limits, repeated-text suppression, and word pacing. It needs macOS graphics-service access, but does not capture your screen or ask for screen permission. Tests run through the one app; they do not create additional applications.

The app uses a persistent self-signed certificate and requires no paid Apple developer account. The first signing creates a dedicated local keychain and sets certificate trust for code signing only. The certificate, encrypted private key, keychain, and password stay in the private, git-ignored `.local-signing/` folder. Keep this folder when clearing build files; replacing it changes the app's signing identity. You can re-sign the existing app without rebuilding using `bash scripts/sign-app.sh`. The app is not notarized for general distribution.

Component licenses are in [THIRD_PARTY.md](THIRD_PARTY.md) and inside the app's Resources/Licenses folder. Build logs are in `build/logs/`.
