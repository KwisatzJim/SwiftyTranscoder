# SwiftyTranscoder

SwiftyTranscoder is a native macOS SwiftUI application for turning compatible MKV, MP4, M4V, and MOV sources into understandable, Plex-friendly MP4 files. It inspects every source first, explains every automatic choice, and uses Apple VideoToolbox hardware encoding when it needs to re-encode video.

## Preserving HDR

For compatible HEVC HDR sources with a single picture stream, select original resolution and omit subtitles. SwiftyTranscoder copies the compressed video and converts audio with the selected preset unless you choose video-only output. This preserves compatible HDR10, HLG, and Dolby Vision video at its original bitrate. HDR copy excludes resizing, forced re-encoding, SDR confirmation, subtitle burn-in, and AI restoration.

Before saving the final MP4, SwiftyTranscoder checks the video SHA-256 and HDR metadata. It compares fractions in mastering display metadata by value. For example, MKV can report peak luminance as `1000/1` and MP4 as `10000000/10000`. Both mean 1,000 nits. A genuine change in luminance fails validation.

## Download and install

Download **SwiftyTranscoder_1.8.4_arm64.dmg** from [the latest release](https://github.com/KwisatzJim/SwiftyTranscoder/releases/latest), open it, and drag the app to **Applications**. Requires an Apple Silicon Mac running macOS 14 or later.

The latest release is signed with Developer ID and notarized by Apple, with the notarization ticket attached for offline verification. The release includes a SHA-256 checksum, its CLI launcher, and usage instructions. FFmpeg and the AI models are bundled; Python and Homebrew are not required to run the app.

## Command-line interface

Launching the app normally opens the graphical interface. The DMG includes the `swiftytranscoder` launcher and `CLI-Usage.txt`. After installing the app in `/Applications`, copy the launcher to a permanent folder and run it by path or add that folder to your shell's `PATH`. `Scripts/swiftytranscoder` is the equivalent source-checkout launcher; set `SWIFTYTRANSCODER_APP` to the development bundle while testing:

```sh
export SWIFTYTRANSCODER_APP="$PWD/.build/Milestone101DerivedData/Build/Products/Debug/SwiftyTranscoder.app"
Scripts/swiftytranscoder --help
Scripts/swiftytranscoder "/path/to/input.mkv" --preset plex --output "/path/to/output.mp4"
Scripts/swiftytranscoder "/path/to/input.mp4" --preset plex --gain-db 6 --output "/path/to/output.mp4"
```

The Plex preset defaults to protected +6 dB gain, primary AC-3, and secondary AAC stereo. `--gain-db 0` disables gain; `--aac-stereo off` disables the secondary track. Compatible SDR H.264/HEVC MP4/M4V inputs copy video unchanged while re-encoding audio, unless resizing or subtitle burn-in is selected. Reprocessing an already boosted file applies gain again, so use the original when gain is wanted only once.

Use `--dry-run` to inspect and print the plan without creating output. Sources containing subtitle streams require an explicit `--subtitles omit` or `--subtitles INDEX` choice using a source stream index; ordinary burn-in accepts SubRip and MP4 timed text (mov_text), re-encoding video to HEVC. Untagged MKV/MP4 video requires `--assume-bt709` only after confirming it is SDR. Existing files are refused, output validation precedes final promotion, and Ctrl-C retains any partial output. Exit codes are 0 for success, 1 for processing failure, 2 for usage errors, and 130 for cancellation. Use `--restore lightweight` for explicit AI restoration, and `--checkpoint-dir PATH` with `--resume` for saved jobs. See [CLI usage](Documentation/CLI-Usage.txt).

The launcher defaults to `/Applications/SwiftyTranscoder.app` when the override is absent. Do not target the older 1.1.0 bundle for CLI use. Packaging does not install the app, modify your shell settings, or install a system command automatically.

Source files are always read-only. Conversion is written to a clearly named `.partial.mp4`, independently validated, and only then promoted to the final `.mp4` filename.

## Current capabilities

MOV input is supported through the file picker, drag-and-drop, folder import, and command line. Like MP4 and M4V, MOV supports compatible H.264 or HEVC SDR video and HEVC HDR copy. For SDR, resizing, subtitle burn-in, or forced re-encoding triggers hardware encoding. Output remains MP4.

- Inspect MKV video, audio, subtitles, chapters, attachments, duration, size, and bitrate with `ffprobe`.
- Convert H.264 and HEVC SDR sources to hardware-encoded HEVC MP4 with the Apple-compatible `hvc1` tag.
- Accept compatible MP4/M4V/MOV sources for audio-only processing while copying their video stream unchanged.
- Preserve source resolution, aspect ratio, frame rate, chapters, and useful metadata without automatic upscaling, cropping, denoising, or sharpening.
- Preserve 8-bit SDR as HEVC Main and supported 10-bit SDR as HEVC Main10.
- Preserve mono, stereo, or 5.1 channel layout while creating Plex-friendly 48 kHz AC-3 audio.
- Apply optional +6 dB gain with peak protection. Gain is visible and enabled by default.
- Select explicit forced-English SubRip tracks without confusing them with SDH tracks.
- When forced metadata is missing, show a confirmation-only likely-forced recommendation if one short English SubRip track is clearly sparse compared with a fuller English track.
- For foreign-language audio, prefer a complete ordinary English subtitle over English SDH and burn the visible choice into the video.
- Require explicit confirmation before treating missing color metadata as SDR and tagging the output as limited-range BT.709.
- Explain the exact unresolved safety requirement whenever approval or conversion is disabled.
- Show progress, support safe cancellation, retain clearly labeled incomplete output, and offer confirmation-gated movement of that file to the macOS Trash.
- Review and approve an entire batch before encoding, then process its files sequentially with overall progress, completion notifications, and sleep prevention.
- Move through a focused four-step Choose, Review, Plan, and Convert wizard instead of placing the entire workflow on one long scrolling screen.
- Remove an unwanted source from a batch before encoding without deleting its file or discarding the other approved plans.
- Refuse to overwrite existing output, verify aggregate destination free space, and block duplicate output paths before a batch starts.
- Validate video profile, pixel format, color metadata, dimensions, frame rate, audio format, channel layout, bitrate, duration, and subtitle policy before completing a file.
- Optional local AI restoration using Lightweight FSRCNN, compact Real-ESRGAN, or detailed Real-ESRGAN, with short previews, a 1080p output cap, sequential batches, and validated audio/subtitle integration.
- Restoration requires a full constant-frame-timing check (up to 30 seconds during inspection). Variable or unverified timing blocks restoration; ordinary conversion remains available.
- Restoration preserves non-square pixel proportions, including anamorphic SD sources.
- Opt-in single-video resume preserves verified completed blocks after cancellation or a force quit; it is available in the GUI and CLI.
- Restoration progress, measured remaining-time estimates, elapsed time, and average speed. AI remains off by default.

## Conversion assistant and color confirmation (1.8.0)

Version 1.8.0 adds the conversion assistant, deeper color inspection, and saved file-specific SDR confirmation.

**Help Choose Settings…** in the conversion plan provides advice for manual review. The request “Make this smaller for Plex” uses the app’s sizing rules: propose 720p if it reduces the current planned dimensions, otherwise try 480p. It never enlarges the source and cannot guarantee a particular file size. Current audio and color settings are listed separately and remain unchanged. Other requests currently produce output-size advice only; the assistant cannot apply settings or start conversion.

**Explain Error** appears after an ordinary conversion failure. It opens a window where a second **Explain Error** button asks Apple’s on-device model to explain the displayed diagnostic and suggest one safe next step. Model-generated advice can be wrong. The window shows the diagnostic or plan summary supplied to the model; video frames are not sent to this assistant. There is no cloud-model fallback.

Model-generated advice requires macOS 26 or later, an Apple Intelligence-capable Mac, Apple Intelligence enabled, and its on-device model ready. Common sizing requests use fixed app rules and also work without Apple Intelligence. The app’s existing macOS 14 minimum remains unchanged.

When the primary video stream has incomplete transfer, primaries, or matrix tags, inspection samples decoded-frame metadata using seek points at the beginning, 50%, and 90% of the video. Very short videos or unknown durations use a beginning-only sample. Each interval is limited to 48 packets, and the supplemental check has a 12-second deadline before termination is requested. Seeking may land on earlier keyframes. Consistent explicit tags can fill missing fields; HDR indicators block SDR handling, and conflicting tags prevent automatic classification. This is metadata sampling, not visual AI detection or proof about every frame. Missing information stays unknown.

For an untagged source accepted by the ordinary conversion workflow, choosing **I confirmed SDR — tag as BT.709** saves that decision locally for the exact file. Reloading it restores the choice only when its canonical path, size, modification date, file identifier, and full SHA-256 checksum match. Checking the checksum reads the entire file and can slow inspection of large untagged sources. Saved choices do not override detected HDR or conflicting color tags. **Forget Saved SDR Confirmation** clears the saved choice and restores the confirmation requirement. These saved choices are GUI-only; the CLI still requires its explicit color option. Confirming SDR does not establish that BT.709 is correct for all sources, especially older standard-definition material.

## Requirements

- macOS 14 or later
- Apple Silicon Mac with VideoToolbox HEVC support
- Xcode 27 or a compatible newer version for development builds
- A source-build environment with `curl`, `shasum`, `tar`, `cmake`, `make`, and `pkg-config` when building the application from source

Release application builds contain their own checksum-pinned FFmpeg 9.0.2 tools. Homebrew FFmpeg is not required for normal use. The former Homebrew locations remain development fallbacks if code is run outside a prepared application bundle.

## Build and run

1. Follow [Building from source](Documentation/Building.md) to prepare the media tools and all four checksum-verified model packages.
2. Open `SwiftyTranscoder.xcodeproj` in Xcode.
3. Select the **SwiftyTranscoder** scheme and **My Mac** as the destination.
4. Press **Run** (`Command-R`).

The command-line equivalent is:

```bash
xcodebuild \
  -project SwiftyTranscoder.xcodeproj \
  -scheme SwiftyTranscoder \
  -configuration Debug \
  -destination 'platform=macOS' \
  CODE_SIGNING_ALLOWED=NO \
  build
```

Run the Swift regression tests with:

```fish
swift test
```

The media inspector limits metadata output and times out if ffprobe stalls. Choosing another source cancels the older inspection. If optional color or timing checks fail, SwiftyTranscoder keeps their existing conservative fallbacks.

The proposed conversion offers **Re-encode video to HEVC** to encode compatible MP4/M4V/MOV video at its original size using Apple hardware. SDR video in MKV already uses this encoding path. Compatible HEVC HDR video uses stream copy in all four containers.

## Local releases

Version 1.8.4 (22) fixes media inspection, anamorphic sizing, maintenance of constant frame timing in restoration, and cancellation. See [1.8.4 release notes](Documentation/Release-1.8.4.md).

Version 1.8.3 (21) adds explicit HEVC re-encoding in the GUI and CLI, and checked SDR BT.709 confirmation for untagged MP4. See [1.8.3 release notes](Documentation/Release-1.8.3.md).

Version 1.8.2 (20) adds MP4 subtitle burn-in and includes the required timed-text decoder. See [1.8.2 release notes](Documentation/Release-1.8.2.md).

Version 1.8.1 (19) preserves MP4 filenames when saving to a different folder and retains source-path protection. See [1.8.1 release notes](Documentation/Release-1.8.1.md).

Version 1.8.0 (18) adds reviewed sizing advice, on-device error explanations, bounded three-point color metadata inspection, and checksum-bound saved SDR confirmations. It also fixes Xcode GUI launch arguments, sandboxed packaging, and stale inspection updates. See [1.8.0 release notes](Documentation/Release-1.8.0.md). New builds require fresh notarization; the 1.7.0 ticket does not cover 1.8.0.

The `v1.7.0-notarized` release packages the verified Developer ID-signed, Apple-notarized `1.7.0 (17)` app. It also includes the English-first audio selection fix and MOV input support added after the original v1.7.0 release. The earlier release remains available. The DMG itself is Developer ID-signed; the app inside carries Apple's notarization ticket.

Release builds now use a Developer ID Application certificate and secure signing timestamps for the app and bundled helpers. `Scripts/build-release.sh` builds a signed DMG but does **not** notarize it. To notarize with Xcode, archive for Apple Silicon (`ARCHS=arm64`), use Organizer's Direct Distribution workflow, and export the notarized app. Package that exported app without rebuilding or modifying it, then verify its ticket with `xcrun stapler validate` and Gatekeeper acceptance with `spctl --assess --type execute`. A new build requires its own notarization.

The arm64 `1.7.0 (17)` installer adds Original/720p/480p output sizes for ordinary conversion, with preserved proportions and no enlargement of smaller sources. Use the GUI Output size picker or CLI `--resolution 720p` / `--resolution 480p`, optionally with `--audio omit`. Its artifact is `dist/SwiftyTranscoder_1.7.0_arm64.dmg`. Automated checks, feature review, and installed-version acceptance passed. Version 1.7.0 is published on GitHub.

The arm64 `1.6.0 (16)` installer adds per-file **Remove all audio** and CLI `--audio omit` for ordinary conversion. It also fixes incorrect player durations caused by malformed chapter lists and detects supported 5.1 audio whose layout appears later in the source. Its artifact is `dist/SwiftyTranscoder_1.6.0_arm64.dmg`. Automated checks, feature playback reviews, and installed-version acceptance passed. Version 1.6.0 is published on GitHub.

The personal arm64 `1.5.0 (15)` release adds accepted opt-in single-video resume and CLI saved jobs. Completed blocks survive interruption and are verified before reuse; resumed elapsed time, speed, and remaining-time estimates count new work appropriately. Its artifact is `dist/SwiftyTranscoder_1.5.0_arm64.dmg`. The existing CLI launcher uses the updated app after installation.

The personal arm64 `1.4.0 (14)` release adds restoration completion statistics, a remembered AI model preference, and explicit `--restore lightweight` CLI restoration with dry-run planning, progress, cancellation, and validated output. These features passed their focused user checkpoints. Its artifact is `dist/SwiftyTranscoder_1.4.0_arm64.dmg`; earlier releases remain available.

The personal arm64 `1.3.0 (13)` release adds reviewed restoration batches, numeric progress and current-video time estimates, selectable Lightweight FSRCNN and Compact Real-ESRGAN models, corrected capped-HD assembly, and faster lossless temporary PNG writing. The user accepted a full Pilot run (107 minutes) and a two-file Original Sin batch (50 minutes), including playback. These observations apply to the tested sources on the M6 Mac mini. All four model resources and their licenses are bundled and checksum verified. Its artifact is `dist/SwiftyTranscoder_1.3.0_arm64.dmg`; older installers remain available.

The personal arm64 `1.2.0 (12)` release includes the CLI, responsive preview model preparation, source-specific SD model loading, and scoped cleanup of temporary image/model objects. Benchmarks on the M6 Mac mini reduced SD model setup from approximately 28.6 to 13.3 seconds and held live process memory near 141 MiB during a 120-frame SD sample, with essentially unchanged restoration speed. These are short benchmark results, not an episode-length memory guarantee. Its artifact is `dist/SwiftyTranscoder_1.2.0_arm64.dmg`; it retains the same local ad-hoc signing policy and checksum-pinned resources. Older DMGs remain available.

The personal, arm64 `1.1.0` release adds optional single-video local AI restoration, folder import, Finder drag and drop, and saved AAC stereo defaults. Its artifact is `dist/SwiftyTranscoder_1.1.0_arm64.dmg`, with its SHA-256 checksum in `dist/SHA256SUMS.txt`. It contains its own checksum-pinned FFmpeg, FFprobe, and restoration models. It is ad-hoc signed for local use, not Developer ID signed or notarized. The previous 1.0 DMG is retained.

Create a verified local release from the repository root with:

```fish
env DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer Scripts/build-release.sh
```

The script runs the regression suite, rebuilds the pinned toolchain, verifies the signed application, creates and verifies the DMG, mounts it read-only, and repeats the app checks from the packaged copy. It refuses to replace an existing DMG for the current version. To deliberately rebuild and replace that artifact, use `Scripts/build-release.sh --force`.

## Workflow

1. On **Choose**, select one or more MKV/MP4 sources.
2. On **Review**, read the current file's human-readable media summary. Technical stream details remain available in a disclosure section when needed.
3. On **Plan**, resolve any required color or subtitle decision, choose an output folder, review the storage preflight, and turn protected +6 dB gain on or off.
4. For one source, continue to **Convert** and start the approved plan normally.
5. For a multi-file queue, approve each plan before encoding begins. The wizard returns to **Review** for each waiting video, and any earlier approved video can be revisited from the queue. Before starting, an unwanted queue entry can be removed without changing its source file. At the ready checkpoint, use the separate **Start Approved Batch** button to convert every approved source in order.
6. On **Convert**, follow progress and ETA, then inspect or play the validated final MP4 files before removing the sources.

The wizard returns to the top when changing steps, keeps the current video visible in long queues, and preserves the loaded batch if **Choose** is revisited accidentally.

After successful validation, **Show in Finder** opens the destination folder with the completed MP4 selected.

SwiftyTranscoder never deletes or modifies the source MKV.

While FFmpeg is converting, SwiftyTranscoder asks macOS to prevent automatic idle system sleep. The request ends after completion, cancellation, or failure; it does not block manually selected sleep or closing a MacBook lid.

During a batch, the running display shows the current video's position and per-video ETA alongside a separate overall batch progress bar.

Before a reviewed batch can start, SwiftyTranscoder adds the conservative requirements for all approved outputs on each destination volume and blocks the batch if the combined requirement cannot be satisfied.

Multi-file queues can optionally send a macOS notification when the batch completes, fails, or is cancelled. This is off by default and requires SwiftyTranscoder to be allowed in **System Settings → Notifications**.

The conversion plan can remember gain, optional AAC stereo compatibility audio, and subtitle-policy defaults across sources and app launches. Use **Save Conversion Defaults** after choosing these settings. Specific subtitle stream numbers are never reused. Color confirmations are separate from defaults: the GUI remembers SDR confirmation only for the exact unchanged source file, as described above.

Use **Choose Folder…** to load the MKV, MP4, and M4V files directly inside a folder in filename order. Hidden files, symbolic links, and subfolders are excluded. You can also drag videos or folders from Finder onto the Choose screen; mixed drops skip duplicate paths and unsupported files. A new selection replaces the current queue; all plans still require review before conversion.

## Supported version-1 path

| Area | Supported behavior |
| --- | --- |
| Source container | Matroska/MKV or compatible MP4/M4V/MOV; multiple sources may be reviewed first and then converted as an unattended sequential batch |
| Source video | H.264 or HEVC for SDR, HEVC for HDR. Supported pixel formats include `yuv420p`, `yuvj420p`, and `yuv420p10le`. |
| Output video | MP4 with copied video or VideoToolbox HEVC Main/Main10. HDR copy uses the `hvc1` tag. |
| Video copy | Compatible HEVC HDR from all four containers at original size. Compatible SDR from MP4, M4V, or MOV when no picture changes or forced re-encoding are requested. |
| Source audio | AAC, E-AC-3, AC-3, or DTS when decoded by FFmpeg; mono, stereo, or 5.1 layouts |
| Output audio | Primary/default AC-3 mono 96 kb/s, stereo 192 kb/s, or 5.1 224 kb/s at 48 kHz; optional secondary/non-default AAC stereo at 192 kb/s |
| Gain | Optional +6 dB with a -4 dBFS pre-encode limiter ceiling |
| Subtitles | SubRip burn-in; deterministic forced-English or complete English recommendation |
| Chapters | Preserved as MP4 chapter metadata |

## Intentional limitations

- HDR, HLG, Dolby Vision, and unknown color are never silently converted to SDR.
- If deeper inspection cannot identify the color metadata, supported untagged MKV or MP4 conversion requires explicit SDR/BT.709 confirmation (or a matching saved confirmation in the GUI). This labels the output; it does not reconstruct missing color information or perform HDR-to-SDR tone mapping. Untagged M4V and MOV remain blocked by the existing ordinary-conversion checks.
- Atmos and DTS are not preserved as advanced formats when converted to ordinary AC-3 compatibility audio.
- PGS/VobSub burn-in and subtitle OCR are not implemented.
- Selectable MP4 subtitle output is not implemented; supported subtitles are either burned in or omitted.
- MP4/M4V audio-only processing cannot burn subtitles because that would require video re-encoding.
- Every queued plan must be reviewed and approved before unattended batch conversion begins. A failure or cancellation stops the batch.
- Automatic crop detection and broad encoder controls remain deferred. Optional restoration and AI upscaling are available in 1.1, not in the older 1.0 release. The 1.2.0 release supports ordinary batch conversion; 1.3.0 adds accepted restoration-only batches (see `Documentation/Milestone-113.md`).
- Likely-forced analysis depends on trustworthy Matroska subtitle statistics. Missing, malformed, lone, or ambiguous statistical evidence produces no recommendation.
- The current personal release is arm64 and ad-hoc signed; it is not Developer ID signed or notarized.

The self-contained distribution design is documented in `Documentation/Milestone-52.md`. Milestone 53 adds a checksum-pinned minimal FFmpeg build that passed isolated capability and representative media tests. Milestone 54 proves bundle-relative loading and catches that Homebrew's current supporting libraries require macOS 26 or 27, so they cannot be shipped in an app targeting macOS 14. Milestone 55 replaces that runtime closure with checksum-pinned, macOS 14 static builds of libass, FreeType, FriBidi, and HarfBuzz. Milestone 56 embeds the two verified helpers and six license-notice files in the signed app. Milestone 57 makes inspection and conversion prefer those app-contained helpers and retains Homebrew solely as a development fallback. Milestone 58 packages and independently validates the self-contained `0.9.0` DMG. Milestone 59 makes the automated tests and mounted-DMG inspection mandatory release gates. Milestone 60 completes the verified `1.0.0` local release. The approximately 21 MB Release app passed signed, bundled inspection and conversion tests.

Post-1.0 restoration work begins with the safety and architecture boundary in `Documentation/Milestone-61.md`. Milestone 62 adds a checksum-pinned, reproducible evaluation harness for a provisional Real-ESRGAN 2× Core ML candidate. Milestone 63 adds color-gated, read-only full-frame extraction and side-by-side SD comparisons against conventional Lanczos scaling. Milestone 64 adds deterministic consecutive-frame processing, bounded-memory evidence, cancellation checkpoints, temporal diagnostics, and playable comparison clips. Milestone 65 proves a short hardware-HEVC restored MP4 with synchronized protected-gain audio, explicit color tags, partial-output safety, and independent validation. Milestone 66 adds a pure Swift eligibility planner that refuses unsafe or ambiguous sources and records bounded output dimensions, frame rate, and SDR color metadata before any restoration can run. Milestone 67 adds a reusable Swift restoration-job lifecycle with ordered stages, active cancellation, conflict refusal, labeled partial-output retention, and promotion only after validation. Milestone 68 implements bounded, cancellable native Swift frame extraction through the bundled FFmpeg helper, with exact ordered-frame validation and real SD-source evidence. Milestone 69 adds strict native Core ML model-contract inspection and verified finite Float16 tile inference against the external research model. Milestone 70 extends that boundary to complete native frames with reflected padding, overlapping tiles, stride-safe tensor access, feathered assembly, exact cropping, cancellation, and direct comparison with the confirmed Python result. Milestone 71 adds bounded, sequential native frame restoration with strict input ordering, sequence progress, cancellation propagation, owned-output cleanup, and four-frame temporal comparison evidence. Milestone 72 assembles those native frames into an independently validated silent hardware-HEVC segment with exact cadence, dimensions, and SDR color metadata, while retaining cancellation output only under a clearly labeled partial filename. Milestone 73 coordinates extraction, native restoration, and silent-video assembly with aggregate progress, active-stage cancellation, safely owned workspace cleanup, and a real end-to-end SD preview run. Milestones 74–76 integrate audio, expose the bounded preview, and complete hands-on picture and playback review. Milestone 77 embeds the approved model and its license behind checksum-enforced build and release gates. Milestone 78 adds an off-by-default full-video plan and exposes its conservative temporary-storage cost without enabling production execution. Milestone 79 replaces full-sequence retention with deterministic 120-frame chunks, single-chunk cleanup, and a bounded workspace estimate. Milestone 80 adds copy-only ordered segment joining plus independent full-duration silent-video validation. Milestone 81 adds validated full-duration primary AC-3, optional AAC stereo, and optional peak-protected gain without recompressing the restored picture. Milestone 82 preserves the approved burn-in-or-omit subtitle policy during the only HEVC encode and restores validated chapters and container metadata. Milestone 83 adds capacity-checked destination staging and atomic, non-overwriting final promotion. Milestone 84 coordinates every full-video boundary with aggregate progress, active-stage cancellation, conflict preflight, partial-output reporting, and owned-workspace cleanup. Milestone 85 supplies the production chunk processor: each bounded chunk now performs real extraction, native Core ML restoration, subtitle-aware hardware HEVC encoding, durable segment placement, nested progress, and active cancellation. Milestone 86 constructs the complete production pipeline from one validated set of bundled helpers and model resources, carrying the source-specific subtitle choice into every chunk. Milestone 87 adds the application lifecycle controller that creates the source-specific request, publishes progress and stages, forwards cancellation, and reports completed, cancelled, failed, and partial-output results. Milestone 88 connects one reviewed single-video restoration plan to a dedicated stage-aware progress, cancellation, completion, and partial-output interface while preserving ordinary and batch conversion behavior. Milestone 89 proves the complete production path with a real SD excerpt, the real Core ML model, hardware HEVC, real audio muxing, independent final-output inspection, safe cleanup, and atomic promotion. Milestone 90 makes full-video planning prefer FFprobe's exact stream frame count, correcting the episode-length final-chunk boundary while preserving strict validation and a duration-based fallback. Milestone 91 enables and tests concat support in the bundled FFmpeg helper and checks that capability before full-video processing starts. Conventional Metal scaling and Core Image noise reduction remain accurately labeled as non-AI processing.

Restoration performance measurements and the Debug versus Release comparison are recorded in `Documentation/Milestone-92.md`. Use an optimized Release build for practical full-video restoration runs.

`Documentation/Milestone-93.md` records consecutive-frame profiling that explains the confirmed episode runtime and identifies AI model processing as the main remaining cost.

`Documentation/Milestone-94.md` records an SD frame model that processed three short research comparison scenes about 2.25× faster and passed hands-on picture review. `Documentation/Milestone-95.md` integrates it into preview and full restoration for 624×352 sources. The native 120-frame benchmark improved from 44.5 to 22.4 seconds; other source sizes retain tiled processing. Full-episode timing remains to be measured.

## Plex validation

Representative outputs have been tested through Plex:

- Safari on the MacBook Neo Direct Played both video and audio for HEVC Main10/AC-3 mono, HEVC Main/AC-3 5.1 converted from E-AC-3/Atmos, and HEVC Main/AC-3 5.1 converted from DTS.
- Firefox on the Rossum Linux PC Direct Streamed video and transcoded audio; playback through the normal HomePod pair was successful.
- The official Plex HTPC application on Rossum Direct Played copied H.264 video with the optional AAC stereo track, while Firefox/Plex Web transcoded both AC-3 and AAC audio.
- Confirmed checks include picture and BT.709 color, gain without audible distortion, burned forced and full-English subtitles, audio/video sync, seeking, and chapters.

The Plex application on the Roku TV also passed the representative picture, audio, subtitle, synchronization, seeking, and chapter checks, and Direct Played the dual-audio compatibility output.

Detailed implementation and test evidence is recorded in `Documentation/`.

## Source structure

- `SwiftyTranscoder/App` — application entry point and window configuration
- `SwiftyTranscoder/Models` — inspection summaries, subtitle decisions, and conversion plans
- `SwiftyTranscoder/Services` — `ffprobe`, FFmpeg command construction, progress, cancellation, and output validation
- `SwiftyTranscoder/Views` — native SwiftUI workflow and technical details
- `Documentation` — milestone decisions and runtime validation evidence


Resumable AI restoration is available in 1.5.0. For a
single video, enable **Keep progress so this restoration can be resumed** before
starting. Completed blocks are saved beside the output and survive cancellation
or a force quit. Reopen the same source/output/settings, enable the option, and
choose **Resume Saved Restoration**. The source, actual model/helper version,
settings, and saved block contents are verified before reuse. Completed jobs
remove the saved folder. The CLI exposes `--checkpoint-dir PATH` and `--resume`;
see `Documentation/CLI-Usage.txt`. Ordinary conversions, previews, and restoration
batches retain their existing behavior. The user accepted resumed playback and the interface. Version 1.5.0 packages
these changes; batch resume remains a later enhancement.

## License

Original SwiftyTranscoder code is available under the [MIT license](LICENSE). Bundled third-party software and AI models keep their own licenses; see [Third-party components](Documentation/ThirdPartyComponents.md). Release downloads include component source archives and notices as well as the installer.

Use `--force-reencode` to encode compatible video to Apple hardware HEVC even at its original size (ordinary conversion only). `--assume-bt709` also re-encodes untagged MKV/MP4 after you confirm it is SDR BT.709; HDR requires the original-resolution stream-copy path. Unsupported codecs and pixel formats remain refused.
