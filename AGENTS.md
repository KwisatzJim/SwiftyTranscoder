# SwiftyTranscoder repository guidance

Build with the `SwiftyTranscoder` scheme on Apple Silicon macOS. Run the SwiftPM tests with `swift test`. Use the checksum-verified tools, model packages and notices described in [Building from source](Documentation/Building.md) for a full app build.

Use disposable files generated with synthetic sources to test media behavior. Keep application builds and test outputs outside the working tree during portfolio validation. Keep reference-media and hardware benchmark tests opt-in. Preserve the user's source media and completed conversion outputs.

For HDR copy changes, verify the bundled FFmpeg hash muxer, video payload equality and HDR metadata before final promotion. Test incompatible picture-changing options.
