# LyricsKit (vendored copy, MPL-2.0)

- Upstream: https://github.com/ddddxxx/LyricsKit @ v0.11.3 (commit 675a696588eaddf3e5661080c223102acdf8f404)
- License: MPL-2.0 — see `LICENSE`; all files stay under MPL-2.0 with original headers.

## Why vendored
Swift 6 toolchain rejects throwing calls in global initializers
(`call can throw, but errors cannot be thrown out of a global variable initializer`).
LyricsKit 0.11.3 calls the throwing `Regex(_:options:)` initializer in global `let`s,
so it no longer compiles unmodified.

## Local changes (Eaves Sparrow / 檐雀)
- `Sources/LyricsCore/RegexPattern.swift`: `Regex(...)` → `try! Regex(...)`
- `Sources/LyricsService/Utilities/RegexPattern.swift`: `Regex(...)` → `try! Regex(...)`
- `Sources/LyricsService/Provider/NetEase.swift`: `netEaseTimeTagFixer = try! Regex(...)`

Everything else is upstream code, unmodified.
