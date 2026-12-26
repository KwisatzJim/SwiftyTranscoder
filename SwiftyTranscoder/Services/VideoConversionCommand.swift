import Foundation

struct DestinationSpaceCheck: Sendable {
    let availableBytes: Int64
    let requiredBytes: Int64

    var isSufficient: Bool { availableBytes >= requiredBytes }

    static func evaluate(inspection: MediaInspection, outputURL: URL) -> DestinationSpaceCheck? {
        guard let sizeText = inspection.format.size,
              let sourceBytes = Int64(sizeText) else { return nil }
        guard let requiredBytes = DestinationStorageRequirement.requiredBytes(forSourceBytes: sourceBytes),
              let availableBytes = try? outputURL.deletingLastPathComponent()
                .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                .volumeAvailableCapacityForImportantUsage else { return nil }
        return DestinationSpaceCheck(
            availableBytes: availableBytes,
            requiredBytes: requiredBytes
        )
    }

    static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

enum VideoConversionMode: Sendable, Equatable {
    case transcodeToHEVC
    case copyVideo
}

struct VideoConversionCommand: Sendable {
    let executableURL: URL
    let arguments: [String]
    let sourceURL: URL
    let partialOutputURL: URL
    let finalOutputURL: URL
    let burnedSubtitleStreamIndex: Int?
    let videoMode: VideoConversionMode
    let includesAACStereoTrack: Bool
    let outputWidth: Int?
    let outputHeight: Int?
    let audioMode: ConversionAudioMode

    static func partialOutputURL(for finalOutputURL: URL) -> URL {
        finalOutputURL
            .deletingPathExtension()
            .appendingPathExtension("partial")
            .appendingPathExtension("mp4")
    }

    init(
        sourceURL: URL,
        outputURL: URL?,
        inspection: MediaInspection,
        gainEnabled: Bool,
        aacStereoEnabled: Bool,
        colorSelection: ColorSelection,
        subtitleSelection: SubtitleSelection,
        audioMode: ConversionAudioMode = .convert,
        outputResolution: OutputResolution = .original,
        forceReencode: Bool = false,
        bundleURL: URL = Bundle.main.bundleURL,
        fileManager: FileManager = .default
    ) throws {
        let isMP4Source = ["mp4", "m4v", "mov"].contains(sourceURL.pathExtension.lowercased())
        guard let video = inspection.videoStreams.first else {
            throw VideoConversionCommandError.noVideo(file: sourceURL.lastPathComponent)
        }

        let dimensions = outputResolution.dimensions(width: video.width ?? 0, height: video.height ?? 0)
        outputWidth = dimensions?.width ?? video.width
        outputHeight = dimensions?.height ?? video.height
        let scalesVideo = outputWidth != video.width || outputHeight != video.height
        let burnsSubtitles: Bool
        if case .burnIn = subtitleSelection { burnsSubtitles = true }
        else { burnsSubtitles = false }
        let preserveHDR = colorSelection == .preserveHDR
        if preserveHDR {
            let pictureStreams = inspection.videoStreams.filter { $0.disposition?.attachedPicture != 1 }
            guard pictureStreams.map(\.index) == [video.index] else {
                throw VideoConversionCommandError.ambiguousHDRVideo
            }
            guard !forceReencode, !scalesVideo, !burnsSubtitles else {
                throw VideoConversionCommandError.hdrRequiresUnchangedPicture
            }
        }
        let canCopyMP4 = isMP4Source && !forceReencode && colorSelection != .confirmUntaggedAsBT709
            && !scalesVideo && !burnsSubtitles
        videoMode = preserveHDR || canCopyMP4 ? .copyVideo : .transcodeToHEVC

        guard ["h264", "hevc"].contains(video.codecName?.lowercased()) else {
            throw VideoConversionCommandError.unsupportedCodec(
                file: sourceURL.lastPathComponent,
                codec: video.codecName ?? "unknown"
            )
        }

        guard ["yuv420p", "yuvj420p", "yuv420p10le"].contains(video.pixelFormat) else {
            throw VideoConversionCommandError.unsupportedPixelFormat(
                file: sourceURL.lastPathComponent,
                pixelFormat: video.pixelFormat ?? "unknown"
            )
        }

        let detectedColor = ColorSelection(video: video)
        if detectedColor == .unsupportedHDR {
            throw VideoConversionCommandError.unsupportedHDRCodec
        }
        let confirmedSDR = colorSelection == .preserveConfirmedSDR && detectedColor == .preserveConfirmedSDR
        let confirmedHDR = preserveHDR && detectedColor == .preserveHDR
        let assumedSDR = ["mkv", "mp4"].contains(sourceURL.pathExtension.lowercased())
            && colorSelection == .confirmUntaggedAsBT709
            && VideoSummary(stream: video).dynamicRange == "Not identified"
        guard confirmedSDR || confirmedHDR || assumedSDR else {
            throw VideoConversionCommandError.unconfirmedColor(
                file: sourceURL.lastPathComponent
            )
        }

        let audio = inspection.preferredAudioStream
        let audioSettings = audio.flatMap(CompatibilityAudioSettings.init(source:))
        if audioMode == .convert {
            guard let audio else { throw VideoConversionCommandError.noAudio(file: sourceURL.lastPathComponent) }
            guard audioSettings != nil else {
                throw VideoConversionCommandError.unsupportedAudio(file: sourceURL.lastPathComponent,
                    layout: audio.channelLayout ?? "unknown", sampleRate: audio.sampleRate ?? "unknown")
            }
        }
        guard let outputURL else {
            throw VideoConversionCommandError.outputNotSelected
        }
        guard !fileManager.fileExists(atPath: outputURL.path(percentEncoded: false)) else {
            throw VideoConversionCommandError.outputExists(file: outputURL.lastPathComponent)
        }
        guard let spaceCheck = DestinationSpaceCheck.evaluate(
            inspection: inspection,
            outputURL: outputURL
        ) else {
            throw VideoConversionCommandError.cannotCheckDiskSpace
        }
        guard spaceCheck.isSufficient else {
            throw VideoConversionCommandError.insufficientDiskSpace(
                available: spaceCheck.availableBytes,
                required: spaceCheck.requiredBytes
            )
        }

        let partialOutputURL = Self.partialOutputURL(for: outputURL)
        guard !fileManager.fileExists(atPath: partialOutputURL.path(percentEncoded: false)) else {
            throw VideoConversionCommandError.partialOutputExists(
                file: partialOutputURL.lastPathComponent
            )
        }

        guard let executableURL = MediaToolLocator.executableURL(
            for: .ffmpeg,
            bundleURL: bundleURL,
            fileManager: fileManager
        ) else {
            throw VideoConversionCommandError.ffmpegFullNotFound
        }

        var videoFilters: [String] = []
        switch subtitleSelection {
        case .burnIn(let streamIndex):
            guard let subtitleOrdinal = inspection.subtitleStreams.firstIndex(where: {
                $0.index == streamIndex
            }), let stream = inspection.subtitleStreams[safe: subtitleOrdinal] else {
                throw VideoConversionCommandError.subtitleNotFound(streamIndex: streamIndex)
            }
            guard ["subrip", "mov_text"].contains(stream.codecName) else {
                throw VideoConversionCommandError.unsupportedSubtitle(
                    streamIndex: streamIndex,
                    codec: stream.codecName ?? "unknown"
                )
            }
            let escapedSource = FFmpegFilterEscaping.optionValue(
                sourceURL.path(percentEncoded: false)
            )
            videoFilters.append("subtitles=filename=\(escapedSource):stream_index=\(subtitleOrdinal):force_style='FontName=Helvetica,FontSize=22,Outline=2,Shadow=0,MarginV=36'")
            burnedSubtitleStreamIndex = streamIndex
        case .omit:
            burnedSubtitleStreamIndex = nil
        case .needsChoice:
            throw VideoConversionCommandError.subtitleChoiceRequired
        }
        if ["mkv", "mp4"].contains(sourceURL.pathExtension.lowercased()) && colorSelection == .confirmUntaggedAsBT709 {
            videoFilters.append("setparams=range=limited:color_primaries=bt709:color_trc=bt709:colorspace=bt709")
        }

        // JPEG-style 4:2:0 uses full range. Copying preserves it; encoding
        // converts the samples to limited range before hardware HEVC encoding.
        let convertsFullRange = videoMode == .transcodeToHEVC && video.pixelFormat == "yuvj420p"
        if scalesVideo, let outputWidth, let outputHeight {
            let rangeOptions = convertsFullRange ? ":in_range=full:out_range=limited" : ""
            videoFilters.append("scale=\(outputWidth):\(outputHeight):flags=lanczos\(rangeOptions)")
        } else if convertsFullRange {
            videoFilters.append("scale=in_range=full:out_range=limited")
        }
        if convertsFullRange {
            videoFilters.append("format=yuv420p,setparams=range=limited")
        }

        let quality = (video.height ?? 0) > 1_080 ? "50" : "60"
        let isTenBit = video.pixelFormat == "yuv420p10le"
        let outputProfile = isTenBit ? "main10" : "main"
        let outputPixelFormat = isTenBit ? "p010le" : "yuv420p"
        let audioLanguage = audio?.tags?["language"]?.isEmpty == false
            ? audio?.tags?["language"] ?? "und"
            : "und"

        self.executableURL = executableURL
        self.sourceURL = sourceURL
        self.partialOutputURL = partialOutputURL
        self.finalOutputURL = outputURL
        self.audioMode = audioMode
        includesAACStereoTrack = audioMode == .convert && aacStereoEnabled
        var arguments = [
            "-hide_banner",
            "-nostdin",
            "-n",
            "-i", sourceURL.path(percentEncoded: false),
            "-map", "0:\(video.index)",
            "-sn",
            "-dn",
        ]
        if audioMode == .convert, let audio {
            arguments += ["-map", "0:\(audio.index)"]
            if aacStereoEnabled { arguments += ["-map", "0:\(audio.index)"] }
        } else { arguments += ["-an"] }
        if !videoFilters.isEmpty {
            arguments += ["-vf", videoFilters.joined(separator: ",")]
        }
        if videoMode == .copyVideo {
            arguments += ["-c:v", "copy"]
            if preserveHDR {
                arguments += ["-tag:v", "hvc1", "-strict", "unofficial"]
            }
        } else {
            arguments += [
                "-c:v", "hevc_videotoolbox",
                "-allow_sw", "0",
                "-profile:v", outputProfile,
                "-pix_fmt", outputPixelFormat,
                "-q:v", quality,
                "-tag:v", "hvc1",
                "-fps_mode", "passthrough",
            ]
        }
        if audioMode == .convert, let audioSettings {
            let gainFilter = "volume=6dB,alimiter=limit=0.630957:level=false:latency=true"
            if gainEnabled {
                arguments += ["-filter:a:0", gainFilter]
            }
            arguments += [
                "-c:a:0", "ac3",
                "-b:a:0", audioSettings.bitRate,
                "-ar:a:0", "48000",
                "-ac:a:0", String(audioSettings.channels),
                "-metadata:s:a:0", "language=\(audioLanguage)",
                "-metadata:s:a:0", gainEnabled
                    ? "title=Primary Audio AC-3 \(audioSettings.description) Compatibility +6 dB Limited"
                    : "title=Primary Audio AC-3 \(audioSettings.description) Compatibility",
                "-disposition:a:0", "default",
            ]
            if aacStereoEnabled {
                let stereoFilter = gainEnabled
                    ? "aformat=channel_layouts=stereo,\(gainFilter)"
                    : "aformat=channel_layouts=stereo"
                arguments += [
                    "-filter:a:1", stereoFilter,
                    "-c:a:1", "aac",
                    "-b:a:1", "192000",
                    "-ar:a:1", "48000",
                    "-ac:a:1", "2",
                    "-metadata:s:a:1", "language=\(audioLanguage)",
                    "-metadata:s:a:1", gainEnabled
                        ? "title=Secondary Audio AAC stereo at 192 kb/s Compatibility +6 dB Limited"
                        : "title=Secondary Audio AAC stereo at 192 kb/s Compatibility",
                    "-disposition:a:1", "0",
                ]
            }
        }
        arguments += [
            "-map_metadata", "0",
            "-map_chapters", inspection.chaptersAreSafeToCopy ? "0" : "-1",
            "-movflags", "+faststart",
            "-progress", "pipe:1",
            "-nostats",
            partialOutputURL.path(percentEncoded: false)
        ]
        self.arguments = arguments
    }


}

private extension Collection {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

enum VideoConversionCommandError: LocalizedError {
    case noVideo(file: String)
    case noAudio(file: String)
    case unsupportedAudio(file: String, layout: String, sampleRate: String)
    case unsupportedCodec(file: String, codec: String)
    case unsupportedPixelFormat(file: String, pixelFormat: String)
    case unconfirmedColor(file: String)
    case ambiguousHDRVideo
    case hdrRequiresUnchangedPicture
    case unsupportedHDRCodec
    case outputNotSelected
    case outputExists(file: String)
    case cannotCheckDiskSpace
    case insufficientDiskSpace(available: Int64, required: Int64)
    case partialOutputExists(file: String)
    case ffmpegFullNotFound
    case subtitleNotFound(streamIndex: Int)
    case unsupportedSubtitle(streamIndex: Int, codec: String)
    case subtitleChoiceRequired

    var errorDescription: String? {
        switch self {
        case .noVideo(let file):
            "\(file) has no video stream to convert."
        case .noAudio(let file):
            "\(file) has no primary audio stream to convert."
        case .unsupportedAudio(let file, let layout, let sampleRate):
            "\(file) uses unsupported \(layout) audio at \(sampleRate) Hz. Conversion currently supports mono, stereo, and 5.1 layouts; sample rate is safely normalized to 48000 Hz."
        case .unsupportedCodec(let file, let codec):
            "\(file) uses unsupported video codec \(codec). The first conversion path supports H.264 and HEVC only."
        case .unsupportedPixelFormat(let file, let pixelFormat):
            "\(file) uses \(pixelFormat). Conversion supports yuv420p, yuvj420p (full range), and yuv420p10le sources only."
        case .unconfirmedColor(let file):
            "The color metadata for \(file) could not be confirmed. Conversion is blocked to preserve the source colors."
        case .ambiguousHDRVideo:
            "HDR copying requires a single picture stream. Multiple video streams may contain separate HDR layers."
        case .hdrRequiresUnchangedPicture:
            "HDR requires copying the picture unchanged. Use the original size, turn off re-encoding, and omit subtitles."
        case .unsupportedHDRCodec:
            "HDR stream copy requires HEVC video."
        case .outputNotSelected:
            "Choose an output folder before conversion."
        case .outputExists(let file):
            "The destination \(file) already exists and will not be overwritten."
        case .cannotCheckDiskSpace:
            "Available space at the destination could not be checked, so conversion was not started."
        case .insufficientDiskSpace(let available, let required):
            "The destination has \(DestinationSpaceCheck.format(available)) available. Keep at least \(DestinationSpaceCheck.format(required)) free for this conversion and its safety reserve."
        case .partialOutputExists(let file):
            "The incomplete output \(file) already exists. Move or remove it before retrying."
        case .ffmpegFullNotFound:
            "The bundled ffmpeg helper is unavailable, and no Homebrew development fallback was found. Reinstall SwiftyTranscoder."
        case .subtitleNotFound(let streamIndex):
            "Selected subtitle stream \(streamIndex) is no longer present in the inspected source."
        case .unsupportedSubtitle(let streamIndex, let codec):
            "Selected subtitle stream \(streamIndex) uses unsupported codec \(codec). This burn-in path supports SubRip and MP4 timed text (mov_text)."
        case .subtitleChoiceRequired:
            "Choose a subtitle track or select Omit subtitles before conversion."
        }
    }
}
