# Local speech dependencies

`handy` is an adapted subset of [Handy v0.9.3](https://github.com/cjpais/Handy/tree/b9925d01972a933544d0344a2e62360580368f18), matching the Parakeet models used by that release. Its app identifier and model catalog come from `src-tauri/tauri.conf.json` and `src-tauri/src/managers/model.rs`. Model discovery, the SHA-256 check and download logic are adapted from that manager. The int8 model load and segment timestamps follow `src-tauri/src/managers/transcription.rs`. The Swift app replaces Tauri's UI and audio capture. The MIT license is in `handy/LICENSE-Handy`.

`src/text.rs` is adapted from `src-tauri/src/audio_toolkit/text.rs` at the same commit. We keep the upstream dictionary, phonetic matching, 0.18 match threshold, language-specific filler lists, stutter filtering and tests. The punctuation helper uses UTF-8 byte offsets for multibyte quotation marks. `--dictate` reads a length-prefixed vocabulary packet on stdin before the audio. `--transcribe` preserves the raw model result.

Regenerate the catalog from a checkout containing the pinned commit with `python3 lib/handy/sync-catalog.py /path/to/Handy`. Review changed URLs, checksums, inference arguments and file requirements together before updating the revision.

`transcribe-rs` is vendored from the 0.3.8 crate. The local manifest and ONNX module list omit examples, test targets and unrelated ONNX engines. Its upstream README describes more options than this build enables. Only the Parakeet V2 and V3 ONNX path is used. The original MIT license is in `transcribe-rs/LICENSE`. Rust dependencies are locked in `handy/Cargo.lock`.

## Discovery and downloads

The Rust helper resolves the current user's data directory. It checks `HANDY_MODELS_DIR` when set, Switcharoo's own models directory, then Handy's models directory derived from its bundle identifier. Automatic selection prefers a complete installed model, then Handy's saved preference among applicable models, then the recommended entry. Switcharoo never writes into Handy's directory.

Use **Keep a copy in Switcharoo** to copy an existing model. The helper stages the four inference files, compares the SHA-256 digest of each copy against its source and promotes the directory atomically. No transcription data is read from Handy.

Download is explicit. The helper resumes a partial archive if the server confirms the requested range, checks the catalog digest, unpacks into a temporary directory and verifies the required files before renaming. Already installed models are checked for file presence and size. The original archive checksum cannot be applied to an extracted folder.

Swift sends length-prefixed 16 kHz mono signed PCM to the bundled worker over stdin. The worker returns one JSON string per chunk. A serial decoder lazily opens one worker per recording and reuses its model for preview and final frames. No more than one preview request can be outstanding. The worker is released at the end of the session. No remote speech API is enabled. No weights are bundled.
