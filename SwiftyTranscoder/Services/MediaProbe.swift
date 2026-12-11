import Foundation
import Darwin

struct MediaProbe: Sendable {
    private let executableURL: URL
    private let timeout: DispatchTimeInterval

    init(
        bundleURL: URL = Bundle.main.bundleURL,
        fileManager: FileManager = .default,
        timeout: DispatchTimeInterval = .seconds(30)
    ) throws {
        guard let executableURL = MediaToolLocator.executableURL(
            for: .ffprobe,
            bundleURL: bundleURL,
            fileManager: fileManager
        ) else {
            throw MediaProbeError.executableNotFound
        }
        self.executableURL = executableURL
        self.timeout = timeout
    }

    func inspect(_ sourceURL: URL) async throws -> MediaInspection {
        let executableURL = self.executableURL

        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let accessGranted = sourceURL.startAccessingSecurityScopedResource()
            defer {
                if accessGranted {
                    sourceURL.stopAccessingSecurityScopedResource()
                }
            }

            let arguments = [
                "-v", "error",
                // Some E-AC-3 sources need more packets before the decoder
                // identifies their speaker layout. Keep inspection bounded.
                "-analyzeduration", "20000000",
                "-probesize", "20000000",
                "-print_format", "json",
                "-show_format",
                "-show_streams",
                "-show_chapters",
                sourceURL.path(percentEncoded: false)
            ]
            let result: ProbeProcess.Result
            do {
                result = try ProbeProcess.run(executableURL, arguments, timeout: timeout, outputLimit: 16 * 1024 * 1024)
            } catch let error as ProbeProcess.Failure {
                throw error.mediaError(file: sourceURL.lastPathComponent)
            }
            guard result.status == 0 else {
                let detail = String(decoding: result.diagnostics, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                throw MediaProbeError.probeFailed(
                    file: sourceURL.lastPathComponent,
                    exitCode: result.status,
                    reason: detail.isEmpty ? "ffprobe did not provide a reason." : detail
                )
            }

            var inspection: MediaInspection
            do {
                inspection = try JSONDecoder().decode(MediaInspection.self, from: result.output)
            } catch {
                throw MediaProbeError.invalidResponse(file: sourceURL.lastPathComponent, reason: error.localizedDescription)
            }
            if let index = inspection.streams.firstIndex(where: { $0.codecType == "video" }) {
                let video = inspection.streams[index]
                if [video.colorTransfer, video.colorPrimaries, video.colorSpace].contains(where: { FrameColorEvidence.known($0) == nil }) {
                    inspection.streams[index] = try Self.inspectFrameColors(
                        video, duration: inspection.format.duration ?? video.duration,
                        sourceURL: sourceURL, executableURL: executableURL
                    )
                }
                var candidate = inspection
                candidate.streams[index].hasVerifiedConstantFrameTiming = true
                if case .eligible = RestorationPlanner().plan(for: candidate) {
                    inspection.streams[index].hasVerifiedConstantFrameTiming = try Self.verifyFrameTiming(
                        inspection.streams[index], sourceURL: sourceURL, executableURL: executableURL
                    )
                }
            }
            try Task.checkCancellation()
            return inspection
        }
        return try await withTaskCancellationHandler {
            let result = try await worker.value
            try Task.checkCancellation()
            return result
        } onCancel: {
            worker.cancel()
        }
    }

    /// Scan the whole stream: matching summary rates or short samples cannot exclude VFR.
    private static func verifyFrameTiming(_ video: MediaStream, sourceURL: URL, executableURL: URL) throws -> Bool {
        let arguments = ["-v", "error", "-threads", "1", "-select_streams", String(video.index),
            "-show_frames", "-show_entries", "frame=best_effort_timestamp_time",
            "-of", "default=noprint_wrappers=1:nokey=0", sourceURL.path(percentEncoded: false)]
        do {
            let result = try ProbeProcess.run(executableURL, arguments, timeout: .seconds(30), outputLimit: 63_999_999)
            guard result.status == 0, let text = String(data: result.output, encoding: .utf8) else { return false }
            return ConstantFrameTiming.verify(text, frameRate: video.averageFrameRate)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return false
        }
    }

    private static func inspectFrameColors(
        _ video: MediaStream, duration: String?, sourceURL: URL, executableURL: URL
    ) throws -> MediaStream {
        var fallback = video
        fallback.colorInspectionNote = "Deeper color check was unavailable; original metadata and confirmation requirements are unchanged."
        let samplePlan = ColorSamplePlan(duration: duration)
        // Packet bounds across all seeks and one overall deadline keep this check short.
        let arguments = ["-v", "error", "-threads", "1", "-select_streams", String(video.index),
            "-read_intervals", samplePlan.readIntervals, "-show_frames",
            "-show_entries", "frame=color_range,color_space,color_transfer,color_primaries:frame_side_data=side_data_type",
            "-of", "json", sourceURL.path(percentEncoded: false)]
        do {
            let result = try ProbeProcess.run(executableURL, arguments, timeout: .seconds(12), outputLimit: 1_999_999)
            guard result.status == 0 else { return fallback }
            return try JSONDecoder().decode(FrameColorEvidence.self, from: result.output)
                .applying(to: video, sampleDescription: samplePlan.description)
        } catch is CancellationError {
            throw CancellationError()
        } catch ProbeProcess.Failure.timedOut {
            fallback.colorInspectionNote = "Deeper color check reached its time limit; no color assumptions were made."
            return fallback
        } catch {
            return fallback
        }
    }
}

enum MediaProbeError: LocalizedError {
    case executableNotFound
    case couldNotLaunch(file: String, reason: String)
    case probeFailed(file: String, exitCode: Int32, reason: String)
    case timedOut(file: String)
    case invalidResponse(file: String, reason: String)

    var errorDescription: String? {
        switch self {
        case .executableNotFound:
            "The bundled ffprobe helper is unavailable, and no Homebrew development fallback was found. Reinstall SwiftyTranscoder."
        case .couldNotLaunch(let file, let reason):
            "Could not start ffprobe for \(file): \(reason)"
        case .probeFailed(let file, let exitCode, let reason):
            "ffprobe could not inspect \(file) (exit code \(exitCode)): \(reason)"
        case .timedOut(let file):
            "ffprobe timed out while inspecting \(file)."
        case .invalidResponse(let file, let reason):
            "ffprobe returned unreadable metadata for \(file): \(reason)"
        }
    }
}

private enum ProbeProcess {
    struct Result {
        let status: Int32
        let output: Data
        let diagnostics: Data
    }

    enum Failure: Error {
        case launch(POSIXError)
        case read(POSIXError)
        case timedOut
        case outputTooLarge

        func mediaError(file: String) -> MediaProbeError {
            switch self {
            case .launch(let error): .couldNotLaunch(file: file, reason: error.localizedDescription)
            case .read(let error): .invalidResponse(file: file, reason: error.localizedDescription)
            case .timedOut: .timedOut(file: file)
            case .outputTooLarge: .invalidResponse(file: file, reason: "ffprobe exceeded the metadata output limit.")
            }
        }
    }

    static func run(_ executable: URL, _ arguments: [String], timeout: DispatchTimeInterval, outputLimit: Int) throws -> Result {
        try Task.checkCancellation()
        let output = Pipe()
        let errors = Pipe()
        let readers = [output.fileHandleForReading, errors.fileHandleForReading]
        let writers = [output.fileHandleForWriting, errors.fileHandleForWriting]
        defer { (readers + writers).forEach { try? $0.close() } }
        for handle in readers + writers {
            guard fcntl(handle.fileDescriptor, F_SETFD, FD_CLOEXEC) == 0 else {
                throw Failure.launch(posixError(errno))
            }
        }
        for handle in readers {
            guard fcntl(handle.fileDescriptor, F_SETFL, O_NONBLOCK) == 0 else {
                throw Failure.launch(posixError(errno))
            }
        }

        var child: Child
        do {
            child = try spawn(executable, arguments, stdout: writers[0].fileDescriptor, stderr: writers[1].fileDescriptor)
        } catch let error as POSIXError {
            throw Failure.launch(error)
        }
        defer { child.terminateAndReap() }
        try writers.forEach { try $0.close() }
        return try capture(readers.map(\.fileDescriptor), child: &child,
                           deadline: .now() + timeout, outputLimit: outputLimit)
    }

    private static func spawn(_ executable: URL, _ arguments: [String], stdout: Int32, stderr: Int32) throws -> Child {
        func check(_ status: Int32) throws {
            if status != 0 { throw posixError(status) }
        }

        // Keep dup sources separate from stdin/stdout/stderr even if the caller closed one.
        let output = fcntl(stdout, F_DUPFD_CLOEXEC, 3)
        guard output >= 0 else { throw posixError(errno) }
        defer { _ = Darwin.close(output) }
        let errors = fcntl(stderr, F_DUPFD_CLOEXEC, 3)
        guard errors >= 0 else { throw posixError(errno) }
        defer { _ = Darwin.close(errors) }

        var actions: posix_spawn_file_actions_t?
        try check(posix_spawn_file_actions_init(&actions))
        defer { posix_spawn_file_actions_destroy(&actions) }
        try check(posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0))
        try check(posix_spawn_file_actions_adddup2(&actions, output, STDOUT_FILENO))
        try check(posix_spawn_file_actions_adddup2(&actions, errors, STDERR_FILENO))

        var attributes: posix_spawnattr_t?
        try check(posix_spawnattr_init(&attributes))
        defer { posix_spawnattr_destroy(&attributes) }
        try check(posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)))

        let path = executable.path(percentEncoded: false)
        var argv = ([path] + arguments).map { strdup($0) }
        defer { argv.forEach { free($0) } }
        guard argv.allSatisfy({ $0 != nil }) else { throw POSIXError(.ENOMEM) }
        argv.append(nil)
        var pid: pid_t = 0
        try check(posix_spawn(&pid, path, &actions, &attributes, &argv, environ))
        return Child(pid: pid)
    }

    private static func capture(
        _ readers: [Int32], child: inout Child, deadline: DispatchTime, outputLimit: Int
    ) throws -> Result {
        var descriptors = readers.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        let diagnosticsLimit = 16 * 1024
        var output = Data()
        var diagnostics = Data()
        while true {
            try Task.checkCancellation()
            let running = try !child.reap(WNOHANG)
            let now = DispatchTime.now()
            guard now < deadline else { throw Failure.timedOut }
            let remaining = deadline.uptimeNanoseconds - now.uptimeNanoseconds
            // After exit, read buffered output without waiting on inherited pipes.
            let wait = running ? Int32(min(50, ceil(Double(remaining) / 1_000_000))) : 0
            let ready = descriptors.withUnsafeMutableBufferPointer {
                Darwin.poll($0.baseAddress, nfds_t($0.count), wait)
            }
            if ready < 0 {
                if errno == EINTR { continue }
                throw Failure.read(posixError(errno))
            }
            if ready == 0, !running {
                return Result(status: child.status, output: output, diagnostics: diagnostics)
            }
            for index in descriptors.indices where descriptors[index].revents != 0 {
                let count = buffer.withUnsafeMutableBytes {
                    Darwin.read(descriptors[index].fd, $0.baseAddress, $0.count)
                }
                if count < 0 {
                    if errno == EINTR || errno == EAGAIN { continue }
                    throw Failure.read(posixError(errno))
                }
                if count == 0 {
                    descriptors[index].fd = -1
                } else if index == 0 {
                    guard count <= outputLimit - output.count else { throw Failure.outputTooLarge }
                    output.append(contentsOf: buffer.prefix(count))
                } else {
                    diagnostics.append(contentsOf: buffer.prefix(min(count, diagnosticsLimit - diagnostics.count)))
                }
            }
        }
    }

    // Sole waitpid owner. Until the exit is collected, the kernel cannot reuse this PID.
    private struct Child {
        var pid: pid_t?
        private(set) var status: Int32 = 0

        mutating func reap(_ options: Int32) throws -> Bool {
            guard let pid else { return true }
            var waitStatus: Int32 = 0
            while true {
                let result = waitpid(pid, &waitStatus, options)
                if result == 0 { return false }
                if result < 0 {
                    if errno == EINTR { continue }
                    let error = posixError(errno)
                    self.pid = nil
                    throw Failure.read(error)
                }
                let signal = waitStatus & 0x7f
                status = signal == 0 ? (waitStatus >> 8) & 0xff : signal
                self.pid = nil
                return true
            }
        }

        mutating func terminateAndReap() {
            guard (try? reap(WNOHANG)) == false, let pid else { return }
            _ = Darwin.kill(pid, SIGTERM)
            let grace = DispatchTime.now() + .milliseconds(200)
            while DispatchTime.now() < grace {
                guard (try? reap(WNOHANG)) == false else { return }
                Thread.sleep(forTimeInterval: 0.01)
            }
            if let pid = self.pid {
                _ = Darwin.kill(pid, SIGKILL)
                _ = try? reap(0)
            }
        }
    }

    private static func posixError(_ code: Int32) -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }
}
