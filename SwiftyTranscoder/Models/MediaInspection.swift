import Foundation

struct MediaInspection: Decodable, Sendable {
    var streams: [MediaStream]
    let chapters: [MediaChapter]
    let format: MediaFormat

    var videoStreams: [MediaStream] { streams.filter { $0.codecType == "video" } }
    var audioStreams: [MediaStream] { streams.filter { $0.codecType == "audio" } }
    // Prefer English even when another language is first or marked default.
    // Preserve source order among English tracks and when no English is tagged.
    var preferredAudioStream: MediaStream? {
        audioStreams.first { stream in
            let language = (stream.tags?["language"] ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            return ["eng", "en"].contains(language)
                || language.hasPrefix("en-")
        } ?? audioStreams.first
    }

    var subtitleStreams: [MediaStream] { streams.filter { $0.codecType == "subtitle" } }
    var attachmentStreams: [MediaStream] { streams.filter { $0.codecType == "attachment" } }

    // MP4 players may use the chapter track's length instead of the movie's.
    // Do not copy a malformed list that extends beyond the actual media.
    var chaptersAreSafeToCopy: Bool {
        guard !chapters.isEmpty,
              let text = format.duration, let duration = Double(text),
              duration.isFinite, duration > 0 else { return false }
        return chapters.allSatisfy { chapter in
            guard let startText = chapter.startTime, let start = Double(startText),
                  let endText = chapter.endTime, let end = Double(endText),
                  start.isFinite, end.isFinite else { return false }
            return start >= 0 && end >= start && start < duration && end <= duration + 0.1
        }
    }
}

struct MediaStream: Decodable, Identifiable, Sendable {
    let index: Int
    let codecName: String?
    let codecLongName: String?
    let codecTagString: String?
    let profile: String?
    let codecType: String
    let width: Int?
    let height: Int?
    let pixelFormat: String?
    var colorRange: String?
    var colorSpace: String?
    var colorTransfer: String?
    var colorPrimaries: String?
    var sampleAspectRatio: String?
    let averageFrameRate: String?
    let duration: String?
    let numberOfFrames: String?
    let channels: Int?
    let channelLayout: String?
    let sampleRate: String?
    let bitRate: String?
    let tags: [String: String]?
    let disposition: StreamDisposition?

    // Set only by the full timestamp check, never trusted from probe JSON.
    var hasVerifiedConstantFrameTiming = false

    var colorInspectionNote: String?
    var sideDataList: [ColorSideData]?

    var id: Int { index }
    var subtitleEvidence: SubtitleTrackEvidence? { SubtitleTrackEvidence(stream: self) }

    init(
        index: Int,
        codecName: String?,
        codecLongName: String?,
        codecTagString: String?,
        profile: String?,
        codecType: String,
        width: Int?,
        height: Int?,
        pixelFormat: String?,
        colorRange: String?,
        colorSpace: String?,
        colorTransfer: String?,
        colorPrimaries: String?,
        averageFrameRate: String?,
        sampleAspectRatio: String? = nil,
        numberOfFrames: String? = nil,
        duration: String? = nil,
        channels: Int?,
        channelLayout: String?,
        sampleRate: String?,
        bitRate: String?,
        tags: [String: String]?,
        disposition: StreamDisposition?
    ) {
        self.index = index
        self.codecName = codecName
        self.codecLongName = codecLongName
        self.codecTagString = codecTagString
        self.profile = profile
        self.codecType = codecType
        self.width = width
        self.height = height
        self.pixelFormat = pixelFormat
        self.colorRange = colorRange
        self.colorSpace = colorSpace
        self.colorTransfer = colorTransfer
        self.colorPrimaries = colorPrimaries
        self.sampleAspectRatio = sampleAspectRatio
        self.averageFrameRate = averageFrameRate
        self.duration = duration
        self.numberOfFrames = numberOfFrames
        self.channels = channels
        self.channelLayout = channelLayout
        self.sampleRate = sampleRate
        self.bitRate = bitRate
        self.tags = tags
        self.disposition = disposition
    }

    enum CodingKeys: String, CodingKey {
        case index, profile, width, height, channels, tags, disposition, duration
        case codecName = "codec_name"
        case codecLongName = "codec_long_name"
        case codecTagString = "codec_tag_string"
        case codecType = "codec_type"
        case pixelFormat = "pix_fmt"
        case colorInspectionNote
        case sideDataList = "side_data_list"
        case colorRange = "color_range"
        case colorSpace = "color_space"
        case colorTransfer = "color_transfer"
        case colorPrimaries = "color_primaries"
        case sampleAspectRatio = "sample_aspect_ratio"
        case averageFrameRate = "avg_frame_rate"
        case numberOfFrames = "nb_frames"
        case channelLayout = "channel_layout"
        case sampleRate = "sample_rate"
        case bitRate = "bit_rate"
    }
}

struct StreamDisposition: Decodable, Sendable {
    let isDefault: Int?
    let forced: Int?
    let hearingImpaired: Int?
    let attachedPicture: Int?

    enum CodingKeys: String, CodingKey {
        case isDefault = "default"
        case forced
        case hearingImpaired = "hearing_impaired"
        case attachedPicture = "attached_pic"
    }
}

struct MediaChapter: Decodable, Identifiable, Sendable {
    let id: Int
    let startTime: String?
    let endTime: String?
    let tags: [String: String]?

    enum CodingKeys: String, CodingKey {
        case id, tags
        case startTime = "start_time"
        case endTime = "end_time"
    }
}

struct MediaFormat: Decodable, Sendable {
    let filename: String?
    let streamCount: Int?
    let formatName: String?
    let formatLongName: String?
    let duration: String?
    let size: String?
    let bitRate: String?
    let tags: [String: String]?

    enum CodingKeys: String, CodingKey {
        case filename, duration, size, tags
        case streamCount = "nb_streams"
        case formatName = "format_name"
        case formatLongName = "format_long_name"
        case bitRate = "bit_rate"
    }
}
