# Contributing

Small, focused pull requests are welcome. Open an issue first for a new feature.

1. Build with `./build.sh`.
2. Run `build/clip-af.app/Contents/MacOS/clip-af --selftest`. It must pass.
3. Add a check to `Sources/clip-af/SelfTest.swift` for any change in behaviour.
4. Use made-up test data only (example.com, Example Person, 555 numbers). Never commit anything
   from a real clipboard, including in screenshots.

Contributions are accepted under the Apache-2.0 licence.
