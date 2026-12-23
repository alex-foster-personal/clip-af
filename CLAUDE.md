# clip-af

A macOS menu-less clipboard manager. Swift Package, no dependencies, sources in `Sources/clip-af/`.

- Build: `./build.sh`. Test: `build/clip-af.app/Contents/MacOS/clip-af --selftest`.
- `Recorder.swift` writes the history; `Store.swift` has settings, snippets and the pure `Rules`;
  `AISources.swift` fills the AI tab; `Panel.swift` and `Views.swift` are the UI.

Rules:

- Tests use temporary folders and a private named `NSPasteboard`. Never read the real clipboard
  or the real data folder in a test.
- Never log, print or commit anything that was copied.
- New files holding user content go through `Private` (0600 in 0700 folders).
- Keep the skip list in `Recorder.privateTypes` and the pause switch covered by the selftest.
- No network access and no third-party dependencies without discussing it in an issue.
- Use `@ViewState`, not `@State`: see `ViewState.swift`. `@State` does not build with the Command Line Tools and the macOS 27 SDK.
