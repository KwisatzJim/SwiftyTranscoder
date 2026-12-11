import Foundation
import Testing
@testable import SwiftyTranscoderCore

struct ReviewRegressionTests {
    @Test func subtitlePathsSurviveBothFFmpegParsingLayers() throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let ffmpeg = bundledFFmpeg()
        try #require(FileManager.default.isExecutableFile(atPath: ffmpeg.path))
        let image = root.appendingPathComponent("input.png")
        try RestorationPNGEncoder.encode([UInt8](repeating: 128, count: 160 * 90 * 4), width: 160, height: 90).write(to: image)
        let subtitle = root.appendingPathComponent("input.srt")
        try "1\n00:00:00,000 --> 00:00:01,000\nVisible subtitle\n".write(to: subtitle, atomically: false, encoding: .utf8)
        // Homebrew is only the fixture generator; both burn-in paths use the bundled helper.
        let generator = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
        try #require(FileManager.default.isExecutableFile(atPath: generator.path))
        for (index, name) in ["Jim's video.mkv", "colon: comma, brackets[]; slash\\.mkv", " leading space.mkv"].enumerated() {
            let source = root.appendingPathComponent(name)
            let fixture = try run(generator, ["-hide_banner", "-nostdin", "-v", "error", "-i", image.path, "-i", subtitle.path, "-map", "0:v", "-map", "1:s", "-c:v", "png", "-c:s", "srt", source.path])
            try #require(fixture.status == 0, "\(fixture.error)")
            let filter = "subtitles=filename=\(FFmpegFilterEscaping.optionValue(source.path)):stream_index=0:force_style='FontName=Helvetica,FontSize=22,Outline=2,Shadow=0,MarginV=36'"
            let output = root.appendingPathComponent("ordinary-\(index).png")
            let result = try run(ffmpeg, ["-hide_banner", "-nostdin", "-v", "error", "-i", source.path, "-vf", filter, "-frames:v", "1", "-c:v", "png", output.path])
            #expect(result.status == 0, "\(name): \(result.error)")
            let restoration = try RestorationSubtitleBurn(sourceURL: source, subtitleStreamOrdinal: 0, chunkStartSeconds: 0)
            let restoredOutput = root.appendingPathComponent("restored-\(index).png")
            let restored = try run(ffmpeg, ["-hide_banner", "-nostdin", "-v", "error", "-i", source.path, "-vf", restoration.filter, "-frames:v", "1", "-c:v", "png", restoredOutput.path])
            #expect(restored.status == 0, "\(name): \(restored.error)")
            #expect(FileManager.default.fileExists(atPath: output.path))
            #expect(FileManager.default.fileExists(atPath: restoredOutput.path))
        }
    }

    @Test func restoresAnamorphicDisplayProportions() async throws {
        // An H.264 DVD encode with 720x480 samples and 8:9 pixels displays at 4:3.
        let data = Data(#"{"index":0,"codec_name":"h264","codec_type":"video","width":720,"height":480,"pix_fmt":"yuv420p","color_range":"tv","color_space":"smpte170m","color_transfer":"smpte170m","color_primaries":"smpte170m","avg_frame_rate":"30000/1001","sample_aspect_ratio":"8:9"}"#.utf8)
        var video = try JSONDecoder().decode(MediaStream.self, from: data)
        video.hasVerifiedConstantFrameTiming = true
        let inspection = MediaInspection(streams: [video], chapters: [], format: MediaFormat(filename: nil, streamCount: 1, formatName: "matroska", formatLongName: nil, duration: "1", size: "100", bitRate: nil, tags: nil))
        guard case .eligible(let plan) = RestorationPlanner().plan(for: inspection) else {
            Issue.record("Anamorphic SDR should be eligible"); return
        }
        #expect(plan.outputWidth == 1440 && plan.outputHeight == 960)
        #expect(plan.outputSampleAspectRatio == "8:9")
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let frame = root.appendingPathComponent("frame-00000001.png")
        try RestorationPNGEncoder.encode([UInt8](repeating: 128, count: 1440 * 960 * 4), width: 1440, height: 960).write(to: frame)
        let assembly = try RestorationVideoAssembly(frameURLs: [frame], workspaceURL: root, plan: plan)
        let assembler = RestorationVideoAssembler(ffmpegURL: bundledFFmpeg(), ffprobeURL: bundledFFmpeg().deletingLastPathComponent().appendingPathComponent("ffprobe"))
        let output = try await assembler.assemble(assembly)
        let result = try run(bundledFFmpeg().deletingLastPathComponent().appendingPathComponent("ffprobe"), ["-v", "error", "-select_streams", "v:0", "-show_entries", "stream=sample_aspect_ratio,display_aspect_ratio", "-of", "default=noprint_wrappers=1", output.path])
        #expect(result.status == 0)
        #expect(result.error.contains("sample_aspect_ratio=8:9"), "\(result.error)")
        #expect(result.error.contains("display_aspect_ratio=4:3"), "\(result.error)")
        #expect(PixelAspectRatio.matches("16:18", plan.outputSampleAspectRatio))
        #expect(!PixelAspectRatio.matches("1:1", plan.outputSampleAspectRatio))
        #expect(PixelAspectRatio.matches(nil, "1:1"))
    }

    @Test func pixelProportionsAccountForRoundedOutputDimensions() throws {
        let ratio = try #require(PixelAspectRatio("8:9"))
        let output = ratio.outputRatio(sourceWidth: 853, sourceHeight: 479, outputWidth: 1706, outputHeight: 958)
        #expect(PixelAspectRatio.matches(output, "8:9"))
        let rounded = ratio.outputRatio(sourceWidth: 1279, sourceHeight: 719, outputWidth: 1920, outputHeight: 1080)
        let parts = rounded.split(separator: ":").compactMap { Double($0) }
        let display = 1920.0 / 1080.0 * parts[0] / parts[1]
        #expect(abs(display - 1279.0 / 719.0 * 8.0 / 9.0) < 0.000001)
        #expect(PixelAspectRatio("invalid") == nil)
        #expect(PixelAspectRatio("0:0") == nil)
        #expect(PixelAspectRatio.matches("N/A", "1:1"))
    }

    @Test @MainActor func cancellationDuringValidationRetainsPartial() async throws {
        for probeThrows in [false, true] {
            let root = try temporaryFolder()
            defer { try? FileManager.default.removeItem(at: root) }
            let helpers = root.appendingPathComponent("Contents/Helpers")
            try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
            let helper = helpers.appendingPathComponent("ffmpeg")
            try "#!/bin/sh\nfor arg do output=\"$arg\"; done\nprintf partial > \"$output\"\n".write(to: helper, atomically: false, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
            let video = mediaStream(codecName: "h264", codecType: "video", width: 16, height: 16, pixelFormat: "yuv420p", colorRange: "tv", colorSpace: "bt709", colorTransfer: "bt709", colorPrimaries: "bt709", averageFrameRate: "25/1")
            let inspection = MediaInspection(streams: [video], chapters: [], format: MediaFormat(filename: nil, streamCount: 1, formatName: "matroska", formatLongName: nil, duration: "1", size: "100", bitRate: nil, tags: nil))
            let output = root.appendingPathComponent("result.mp4")
            let command = try VideoConversionCommand(sourceURL: root.appendingPathComponent("source.mkv"), outputURL: output, inspection: inspection, gainEnabled: false, aacStereoEnabled: false, colorSelection: .preserveConfirmedSDR, subtitleSelection: .omit, audioMode: .omit, bundleURL: root)
            let gate = InspectionGate()
            let controller = VideoConversionController { _ in
                await gate.wait()
                if probeThrows { throw CancellationError() }
                return inspection
            }
            try controller.start(command: command, expectedVideo: video, expectedAudio: nil, videoMode: command.videoMode, colorSelection: .preserveConfirmedSDR, durationSeconds: 1)
            let deadline = ContinuousClock.now + .seconds(5)
            while !(await gate.waiting), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            let waiting = await gate.waiting
            try #require(waiting)
            controller.cancel()
            #expect(controller.phase == .cancelling)
            await gate.release()
            while controller.isActive, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            #expect(controller.phase == .cancelled(partialOutput: command.partialOutputURL))
            #expect(FileManager.default.fileExists(atPath: command.partialOutputURL.path))
            #expect(!FileManager.default.fileExists(atPath: output.path))
        }
    }

    private func temporaryFolder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftyReview-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }

    private func bundledFFmpeg() -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".build/toolchain/bundle/SwiftyTranscoderToolchain/Contents/Helpers/ffmpeg")
    }

    private func run(_ executable: URL, _ arguments: [String]) throws -> (status: Int32, error: String) {
        let process = Process(), pipe = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}

private actor InspectionGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private(set) var waiting = false
    func wait() async {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            waiting = true
        }
    }
    func release() { continuation?.resume(); continuation = nil }
}
