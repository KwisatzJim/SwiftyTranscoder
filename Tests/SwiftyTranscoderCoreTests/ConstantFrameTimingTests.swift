import Foundation
import Testing
@testable import SwiftyTranscoderCore

struct ConstantFrameTimingTests {
    @Test func probeAcceptsCFRAndRejectsVFR() async throws {
        let generator = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
        try #require(FileManager.default.isExecutableFile(atPath: generator.path))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let helpers = root.appendingPathComponent("Contents/Helpers")
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createSymbolicLink(at: helpers.appendingPathComponent("ffprobe"),
            withDestinationURL: URL(fileURLWithPath: "/opt/homebrew/bin/ffprobe"))
        for variable in [false, true] {
            let source = root.appendingPathComponent(variable ? "variable.mp4" : "constant.mp4")
            let process = Process()
            process.executableURL = generator
            process.arguments = ["-hide_banner", "-nostdin", "-v", "error", "-n", "-f", "lavfi",
                "-i", "testsrc2=size=160x90:rate=30:duration=10"]
                + (variable ? ["-vf", "select='gte(t,5)+not(mod(n,2))'"] : [])
                + ["-fps_mode", "vfr", "-c:v", "libx264",
                   "-x264-params", "colorprim=bt709:transfer=bt709:colormatrix=bt709", "-pix_fmt", "yuv420p",
                   "-color_range", "tv", "-colorspace", "bt709", "-color_trc", "bt709",
                   "-color_primaries", "bt709", source.path]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            try #require(process.terminationStatus == 0)
            let inspection = try await MediaProbe(bundleURL: root).inspect(source)
            #expect(inspection.videoStreams.first?.hasVerifiedConstantFrameTiming == !variable)
            let result = RestorationPlanner().plan(for: inspection)
            if variable {
                guard case .unavailable = result else { Issue.record("VFR must be refused"); continue }
            } else {
                guard case .eligible = result else { Issue.record("CFR must remain eligible"); continue }
            }
        }
    }

    private func timestamps(_ values: [Double]) -> String {
        values.map { "best_effort_timestamp_time=\(String(format: "%.6f", $0))" }.joined(separator: "\n")
    }

    @Test func acceptsRoundedMatroskaCadence() {
        let values = (0..<1000).map { (Double($0) * 1001 / 24000 * 1000).rounded() / 1000 }
        #expect(ConstantFrameTiming.verify(timestamps(values), frameRate: "24000/1001"))
    }

    @Test func refusesChangingTimingAndLateDiscontinuity() {
        let variable: [Double] = (0..<225).map { index in
            if index < 75 { return Double(index) / 15.0 }
            return 5.0 + Double(index - 75) / 30.0
        }
        #expect(!ConstantFrameTiming.verify(timestamps(variable), frameRate: "3375/151"))
        let lateChange = (0..<1000).map { Double($0) / 25 + ($0 >= 900 ? 0.04 : 0) }
        #expect(!ConstantFrameTiming.verify(timestamps(lateChange), frameRate: "25/1"))
    }

    @Test func refusesMissingInvalidAndRepeatedTimestamps() {
        for text in ["", "best_effort_timestamp_time=N/A", timestamps([0]), timestamps([0, 0])] {
            #expect(!ConstantFrameTiming.verify(text, frameRate: "25/1"))
        }
        #expect(!ConstantFrameTiming.verify(timestamps([0, 0.04]), frameRate: "inf/1"))
    }
}
