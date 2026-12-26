import Foundation
import Testing
@testable import SwiftyTranscoderCore

struct HDRPassthroughTests {
    @Test func masteringMetadataComparesExactValuesAcrossContainers() throws {
        func metadata(_ brightness: String, _ red: String) throws -> Set<ColorSideData> {
            let json = """
            {"side_data_type":"Mastering display metadata","max_luminance":"\(brightness)","red_x":"\(red)"}
            """
            return [try JSONDecoder().decode(ColorSideData.self, from: Data(json.utf8))]
        }

        let source = try metadata("1000/1", "17/25")
        let copy = try metadata("10000000/10000", "34000/50000")
        let changedBrightness = try metadata("10000001/10000", "34000/50000")
        let changedRed = try metadata("1000/1", "34001/50000")
        let invalid = try metadata("1000/0", "17/25")
        #expect(source == copy)
        #expect(source != changedBrightness)
        #expect(source != changedRed)
        #expect(source != invalid)
    }

    @Test(arguments: ["smpte2084", "arib-std-b67"])
    func knownHDRHEVCUsesStreamCopyForMatroska(transfer: String) throws {
        let inspection = try sourceInspection(transfer: transfer)
        let video = try #require(inspection.videoStreams.first)
        let selection = ColorSelection(video: video)
        #expect(selection == .preserveHDR)

        try withHelperFolder { root in
            let command = try makeCommand(root: root, inspection: inspection, colorSelection: selection)
            #expect(command.videoMode == .copyVideo)
            #expect(command.outputWidth == 1920)
            #expect(command.outputHeight == 1080)
            #expect(value(after: "-c:v", in: command.arguments) == "copy")
            #expect(value(after: "-tag:v", in: command.arguments) == "hvc1")
            #expect(value(after: "-strict", in: command.arguments) == "unofficial")
            #expect(value(after: "-c:a:0", in: command.arguments) == "ac3")
            #expect(value(after: "-c:a:1", in: command.arguments) == "aac")
            #expect(!command.arguments.contains("-vf"))
        }
    }

    @Test func HDRRejectsPictureChangesAndSDROverrides() throws {
        let inspection = try sourceInspection()
        try withHelperFolder { root in
            #expect(throws: VideoConversionCommandError.self) {
                try makeCommand(root: root, inspection: inspection, outputResolution: .p720)
            }
            #expect(throws: VideoConversionCommandError.self) {
                try makeCommand(root: root, inspection: inspection, subtitleSelection: .burnIn(streamIndex: 2))
            }
            #expect(throws: VideoConversionCommandError.self) {
                try makeCommand(root: root, inspection: inspection, forceReencode: true)
            }
            #expect(throws: VideoConversionCommandError.self) {
                try makeCommand(root: root, inspection: inspection, colorSelection: .confirmUntaggedAsBT709)
            }
        }
    }

    @Test func NonHEVCHDRRemainsUnsupported() throws {
        let inspection = try sourceInspection(codec: "h264")
        let video = try #require(inspection.videoStreams.first)
        #expect(ColorSelection(video: video) == .unsupportedHDR)

        try withHelperFolder { root in
            #expect(throws: VideoConversionCommandError.self) {
                try makeCommand(root: root, inspection: inspection)
            }
        }
    }

    @Test(arguments: [nil, 2])
    @MainActor
    func rejectsLostOrChangedDolbyVisionMetadata(outputProfile: Int?) async throws {
        let source = try sourceInspection(dolbyVisionProfile: 8)
        let output = try sourceInspection(
            dolbyVisionProfile: outputProfile, tag: "hvc1", videoOnly: true
        )
        let sourceVideo = try #require(source.videoStreams.first)
        let root = try helperFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let command = try VideoConversionCommand(
            sourceURL: root.appendingPathComponent("source.mkv"),
            outputURL: root.appendingPathComponent("output.mp4"), inspection: source,
            gainEnabled: false, aacStereoEnabled: false, colorSelection: .preserveHDR,
            subtitleSelection: .omit, audioMode: .omit, bundleURL: root
        )
        let controller = VideoConversionController { _ in output }
        try controller.start(
            command: command, expectedVideo: sourceVideo, expectedAudio: nil,
            videoMode: command.videoMode, colorSelection: .preserveHDR, durationSeconds: 1
        )

        let deadline = ContinuousClock.now + .seconds(5)
        while controller.isActive, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        guard case .failed(let reason, let partial) = controller.phase else {
            Issue.record("Expected HDR validation to reject changed metadata")
            return
        }
        #expect(reason.contains("output color metadata"))
        #expect(partial == command.partialOutputURL)
        #expect(!FileManager.default.fileExists(atPath: command.finalOutputURL.path))
    }

    private func sourceInspection(
        transfer: String = "smpte2084", codec: String = "hevc",
        dolbyVisionProfile: Int? = nil, tag: String = "[0][0][0][0]", videoOnly: Bool = false
    ) throws -> MediaInspection {
        let dolbyVision = dolbyVisionProfile.map {
            """
            ,"side_data_list":[{"side_data_type":"DOVI configuration record","dv_profile":\($0)}]
            """
        } ?? ""
        let otherTracks = videoOnly ? "" : """
            ,{"index":1,"codec_type":"audio","codec_name":"eac3","sample_rate":"48000",
              "channels":6,"channel_layout":"5.1(side)","tags":{"language":"eng"}},
             {"index":2,"codec_type":"subtitle","codec_name":"subrip","tags":{"language":"eng"}}
            """
        let json = """
        {
          "streams": [
            {"index":0,"codec_type":"video","codec_name":"\(codec)","codec_tag_string":"\(tag)",
             "profile":"Main 10","width":1920,"height":1080,"pix_fmt":"yuv420p10le","color_transfer":"\(transfer)",
             "color_primaries":"bt2020","color_space":"bt2020nc","color_range":"tv",
             "avg_frame_rate":"24/1"\(dolbyVision)}\(otherTracks)
          ],
          "chapters":[],
          "format":{"duration":"1","size":"100","format_name":"matroska,webm"}
        }
        """
        return try JSONDecoder().decode(MediaInspection.self, from: Data(json.utf8))
    }

    private func makeCommand(
        root: URL, inspection: MediaInspection, colorSelection: ColorSelection = .preserveHDR,
        subtitleSelection: SubtitleSelection = .omit, outputResolution: OutputResolution = .original,
        forceReencode: Bool = false
    ) throws -> VideoConversionCommand {
        try VideoConversionCommand(
            sourceURL: root.appendingPathComponent("source.mkv"),
            outputURL: root.appendingPathComponent("output.mp4"), inspection: inspection,
            gainEnabled: true, aacStereoEnabled: true, colorSelection: colorSelection,
            subtitleSelection: subtitleSelection, outputResolution: outputResolution,
            forceReencode: forceReencode, bundleURL: root
        )
    }

    private func value(after key: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: key), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    private func withHelperFolder(_ test: (URL) throws -> Void) throws {
        let root = try helperFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        try test(root)
    }

    private func helperFolder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftyHDR-\(UUID())")
        let helpers = root.appendingPathComponent("Contents/Helpers")
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        let helper = helpers.appendingPathComponent("ffmpeg")
        try "#!/bin/sh\nfor arg do output=\"$arg\"; done\nprintf partial > \"$output\"\n".write(to: helper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        return root
    }
}
