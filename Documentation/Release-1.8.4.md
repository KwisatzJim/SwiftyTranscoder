# SwiftyTranscoder 1.8.4

- Cancelling a conversion during output validation now prevents the app from publishing that output. The CLI also cancels active inspection when interrupted.
- The app cancels superseded source inspections and stops reading saved SDR confirmation files when the selection changes.
- Restoration preserves the display proportions of anamorphic sources and uses stricter checks for constant frame timing.
- Media inspection uses bounded reads and handles FFprobe timeouts more reliably. Subtitle conversion and restoration use the matching, updated bundled media tools.

The Apple Silicon installer requires macOS 14 or later. It includes the command-line launcher, FFmpeg, FFprobe and all four restoration models. Matching third-party sources and SHA-256 checksums are available with the download.
