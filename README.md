# Ducky Reader

Local French → English captions for a selected area of your Mac screen.

Run this from the project directory:

```sh
./ducky-reader
```

Click **Select area**, then drag a rectangle around French text. English appears in the floating caption window. Use **A− / A+** to change the font size; drag or resize the window as needed. Long captions can scroll. Font size and window position are saved.

On first use, macOS asks for **Screen Recording** permission. Allow **Ducky Reader** in System Settings → Privacy & Security → Screen & System Audio Recording. If macOS asks to quit and reopen the app, do so, then select an area again. This system permission is the only screen-capture setup.

If the switch is enabled but a development rebuild keeps asking for permission, the old grant may refer to the previous build's signature. Quit Ducky Reader, run `tccutil reset ScreenCapture local.ducky.reader`, reopen the finished app, and enable its fresh entry once. Rebuilding is unnecessary for normal use; keep using the already-built app to preserve the grant.

**Pause / Resume** stops and restarts capture. **Select area** changes the region. Closing the caption window quits the app. A menu-bar icon provides the same controls. Keyboard shortcuts work while Ducky Reader has focus: `⌘⇧R` select, `⌘P` pause, `⌘−` / `⌘+` font, and `⌘Q` quit.

The selection stays at fixed screen coordinates. If you move the source window, select its new area. After a display-layout change, the app asks you to select again. Clear, readable text works best; capture-protected video may be blank. This reads visible text, rather than listening to speech.

## Entirely offline after building

The app bundles its French → English model, tokenizers, and native translation engine. It uses macOS ScreenCaptureKit for capture, Vision for OCR, and an INT8 OPUS-MT model through CTranslate2 for translation. It has no remote API, subscription, account, updater, model server, or runtime package installer. Screenshots and recognized text stay in memory and are not saved. The translation cache holds at most 128 entries and disappears when you quit.

The self-contained app is at `dist/Ducky Reader.app`. You can copy that `.app` elsewhere and launch it directly; it does not need the repository or build tools. macOS system frameworks remain prerequisites. The build targets Apple Silicon on macOS 15 or later.

To translate directly in your terminal:

```sh
./ducky-reader --translate "Le prochain train arrive dans cinq minutes."
```

## Build once

The initial build needs Xcode (or compatible Command Line Tools), Python 3.10+, git, and internet access. Build dependencies are installed into `build/python`, inside this project. The script prefers an installed Python 3.11. Override with `PYTHON=/path/to/python3` if needed.

```sh
bash scripts/build.sh
```

The script fetches fixed native-library versions, verifies their revisions and the model archive's SHA-256, converts the model, builds the native app, includes license notices, and applies a local ad-hoc signature. No paid Apple developer membership is required for local use. It is not notarized for general distribution.

Subsequent source-only rebuilds can use cached components:

```sh
bash scripts/build.sh --offline
```

The built `.app` is the deliverable. Keep a copy of it and there is no reason to rebuild for ordinary use. Major macOS changes may eventually require a compatibility fix. Rebuilding with an ad-hoc signature can cause macOS to ask for screen permission again.

## Verification

```sh
bash scripts/verify.sh
```

This verifies signatures and runtime library paths, then runs the packaged app with **all network access denied**. Checks cover caption stability, duplicate suppression, stale-result invalidation, clearing disappeared text, OCR reading order, several French translations, and a rendered French image through Vision OCR into English. It requires access to macOS graphics services, but does not request screen permission or capture your screen. In a restricted coding sandbox, run this verification with host graphics access.

Live screen capture and rectangle selection also require the Screen Recording permission described above.

For a local visual test target, `bash scripts/build-fixture.sh` builds `build/French Caption Test.app`. Its **Next sample** button cycles French sentences, a blank, and an English sentence. The fixture is not shipped with Ducky Reader.

See [THIRD_PARTY.md](THIRD_PARTY.md) for component versions and licenses. Build logs are in `build/logs/`.
