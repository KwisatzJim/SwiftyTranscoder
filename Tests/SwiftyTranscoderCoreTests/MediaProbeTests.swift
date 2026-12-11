import Foundation
import Testing
@testable import SwiftyTranscoderCore

struct MediaProbeTests {
    @Test func drainsNoisyStderrAndPreservesTheFormatSchema() async throws {
        let fixture = try Fixture(script: """
        /usr/bin/head -c 1048576 /dev/zero >&2
        printf '%s' '{"streams":[{"index":0,"codec_type":"audio"}],"chapters":[],"format":{"nb_streams":1,"format_name":"mov,mp4","duration":"1.0","size":"10","bit_rate":"80"}}'
        """)
        defer { fixture.remove() }
        let result = try await MediaProbe(bundleURL: fixture.root, timeout: .seconds(3)).inspect(fixture.source)
        #expect(result.audioStreams.first?.index == 0)
        #expect(result.format.streamCount == 1)
        #expect(result.format.formatName == "mov,mp4")
        #expect(result.format.duration == "1.0")
        #expect(result.format.size == "10")
        #expect(result.format.bitRate == "80")
    }

    @Test func retainsABoundedDiagnosticAndTheOriginalExitStatus() async throws {
        let fixture = try Fixture(script: """
        printf 'First diagnostic.\\n' >&2
        /usr/bin/head -c 1048576 /dev/zero | /usr/bin/tr '\\000' x >&2
        printf 'Last diagnostic.\\n' >&2
        exit 7
        """)
        defer { fixture.remove() }
        do {
            _ = try await MediaProbe(bundleURL: fixture.root, timeout: .seconds(3)).inspect(fixture.source)
            Issue.record("A failing helper should produce a probeFailed error.")
        } catch MediaProbeError.probeFailed(let file, let exitCode, let reason) {
            #expect(file == fixture.source.lastPathComponent)
            #expect(exitCode == 7)
            #expect(reason.hasPrefix("First diagnostic."))
            #expect(reason.utf8.count <= 16 * 1024)
            #expect(!reason.contains("Last diagnostic."))
        }
    }

    @Test func refusesOversizedMetadata() async throws {
        let fixture = try Fixture(script: "exec /usr/bin/head -c 17825792 /dev/zero")
        defer { fixture.remove() }
        do {
            _ = try await MediaProbe(bundleURL: fixture.root, timeout: .seconds(3)).inspect(fixture.source)
            Issue.record("Oversized metadata should fail before JSON decoding.")
        } catch MediaProbeError.invalidResponse(_, let reason) {
            #expect(reason.contains("output limit"))
        }
    }

    @Test func timesOutWhenTheHelperIgnoresTerminate() async throws {
        let fixture = try Fixture(script: """
        trap '' TERM
        exec /bin/sleep 8
        """)
        defer { fixture.remove() }
        let clock = ContinuousClock()
        let started = clock.now
        do {
            _ = try await MediaProbe(bundleURL: fixture.root, timeout: .milliseconds(200)).inspect(fixture.source)
            Issue.record("A sleeping helper should time out.")
        } catch MediaProbeError.timedOut(let file) {
            #expect(file == fixture.source.lastPathComponent)
            #expect(started.duration(to: clock.now) < .seconds(3))
        }
    }

    @Test func cancellationStopsAnAlreadyRunningHelper() async throws {
        let fixture = try Fixture(script: """
        trap '' TERM
        for source do :; done
        printf ready > "$source"
        exec /bin/sleep 8
        """)
        defer { fixture.remove() }
        let probe = try MediaProbe(bundleURL: fixture.root)
        let task = Task { try await probe.inspect(fixture.source) }
        defer { task.cancel() }
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(3)
        while !FileManager.default.fileExists(atPath: fixture.source.path), clock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(FileManager.default.fileExists(atPath: fixture.source.path))
        let cancelledAt = clock.now
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(cancelledAt.duration(to: clock.now) < .seconds(3))
    }

    @Test func inspectsGeneratedMediaWithTheRequestedBundledHelper() async throws {
        // A source-only test run can omit the external fixture and app bundle.
        let environment = ProcessInfo.processInfo.environment
        guard let bundle = environment["SWIFTYTRANSCODER_TEST_PROBE_BUNDLE"],
              let media = environment["SWIFTYTRANSCODER_TEST_PROBE_MEDIA"] else { return }
        let bundleURL = URL(fileURLWithPath: bundle)
        let helper = try #require(MediaToolLocator.executableURL(for: .ffprobe, bundleURL: bundleURL, fallbackPaths: []))
        #expect(helper.deletingLastPathComponent() == bundleURL.appendingPathComponent("Contents/Helpers", isDirectory: true))
        let inspection = try await MediaProbe(bundleURL: bundleURL).inspect(URL(fileURLWithPath: media))
        let video = try #require(inspection.videoStreams.first)
        #expect(video.width == 160)
        #expect(video.height == 90)
        #expect(inspection.format.formatName?.split(separator: ",").contains("mp4") == true)
        #expect(inspection.format.streamCount == 1)
    }

    private struct Fixture {
        let root: URL
        var source: URL { root.appendingPathComponent("source sample.mp4") }

        init(script: String) throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let helpers = root.appendingPathComponent("Contents/Helpers")
            do {
                try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
                let helper = helpers.appendingPathComponent("ffprobe")
                try ("#!/bin/sh\n" + script + "\n").write(to: helper, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
            } catch {
                try? FileManager.default.removeItem(at: root)
                throw error
            }
            self.root = root
        }

        func remove() {
            try? FileManager.default.removeItem(at: root)
        }
    }
}
