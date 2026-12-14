# Bundled components

Ducky Reader performs all capture, OCR, and translation locally. There are no runtime downloads or remote API calls.

- **CTranslate2 4.9.3** — MIT; native inference engine. https://github.com/OpenNMT/CTranslate2/tree/v4.9.3
- **SentencePiece 0.2.1** — Apache 2.0; native source and target tokenizers. https://github.com/google/sentencepiece/tree/v0.2.1
- **OPUS-MT French → English, opus-2020-02-26** — Apache 2.0; original Marian model converted to CTranslate2 INT8 format. https://huggingface.co/Helsinki-NLP/opus-mt-fr-en
- CTranslate2's compiled dependencies include Ruy, cpuinfo, cpu_features, spdlog, BS::thread_pool (https://github.com/bshoshany/thread-pool), nlohmann/json, and half. Their notices are included with the application.
- SentencePiece includes bundled Protocol Buffers, Abseil, and Darts-clone components. Their notices are included with the application.
- ScreenCaptureKit, Vision, NaturalLanguage, AppKit, and Accelerate are frameworks supplied by macOS.

Model archive SHA-256: `9bfe937fd2bf1467b6a31ab1730870d4057bd171bd2c5d8083af5528cadbe770`.

The app bundle includes full available license notices in `Contents/Resources/Licenses`. Build-only Python packages are not shipped with the app.
