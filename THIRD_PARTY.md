# Bundled components

Ducky Reader performs capture, OCR, speech recognition, and translation locally. Audio mode uses Apple's on-device SpeechTranscriber on macOS 26 or later and prompts before downloading missing Apple speech assets. There are no remote inference API calls.

- **CTranslate2 4.9.3** — MIT; native inference engine. https://github.com/OpenNMT/CTranslate2/tree/v4.9.3
- **SentencePiece 0.2.1** — Apache 2.0; native source and target tokenizers. https://github.com/google/sentencepiece/tree/v0.2.1
- **OPUS-MT French → English, opus-2020-02-26** — Apache 2.0; original Marian model converted to CTranslate2 INT8 format. https://huggingface.co/Helsinki-NLP/opus-mt-fr-en
- **French → English word matches** — English Wiktionary contributors, extracted by Kaikki.org / Wiktextract (Tatu Ylonen), CC BY-SA 4.0. Snapshot extracted 2026-10-30 from the 2026-10-01 dump. Short English meanings and recorded inflections are indexed by `scripts/prepare-word-matches.py`; this adapted word data remains CC BY-SA 4.0. Source and author histories: `https://en.wiktionary.org/wiki/<WORD>#French`. Data source: https://kaikki.org/dictionary/French/index.html. Full notices are bundled with the app.
- CTranslate2's compiled dependencies include Ruy, cpuinfo, cpu_features, spdlog, BS::thread_pool (https://github.com/bshoshany/thread-pool), nlohmann/json, and half. Their notices are included with the application.
- SentencePiece includes bundled Protocol Buffers, Abseil, and Darts-clone components. Their notices are included with the application.
- ScreenCaptureKit, Speech, AVFoundation, Vision, NaturalLanguage, AppKit, and Accelerate are frameworks supplied by macOS.

Model archive SHA-256: `9bfe937fd2bf1467b6a31ab1730870d4057bd171bd2c5d8083af5528cadbe770`.

The app bundle includes full available license notices in `Contents/Resources/Licenses`. Build-only Python packages are not shipped with the app.
