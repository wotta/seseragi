import Foundation

public struct ProcessOutput: Sendable {
    public let status: Int32
    public let stdout: [String]
    public let stderr: [String]
}

public enum ProcessRunner {
    /// Runs a command, streaming every stdout/stderr line to `onLine` as it arrives.
    /// Cancelling the calling task terminates the process.
    public static func run(
        _ executable: URL,
        arguments: [String],
        environment: [String: String]? = nil,
        onLine: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> ProcessOutput {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let environment {
            process.environment = environment
        }
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        let running = RunningProcess(process)
        try process.run()

        let stdoutHandle = stdoutPipe.fileHandleForReading
        let stderrHandle = stderrPipe.fileHandleForReading

        return try await withTaskCancellationHandler {
            async let stdout = lines(of: stdoutHandle, onLine: onLine)
            async let stderr = lines(of: stderrHandle, onLine: onLine)
            let (out, err) = try await (stdout, stderr)
            let status = await running.waitForExit()
            try Task.checkCancellation()
            return ProcessOutput(status: status, stdout: out, stderr: err)
        } onCancel: {
            running.terminate()
        }
    }

    private static func lines(
        of handle: FileHandle,
        onLine: @escaping @Sendable (String) -> Void
    ) async throws -> [String] {
        var result: [String] = []
        for try await line in handle.bytes.lines {
            result.append(line)
            onLine(line)
        }
        return result
    }
}

/// `Process` isn't Sendable; this wrapper only exposes the thread-safe bits we need.
private final class RunningProcess: @unchecked Sendable {
    private let process: Process

    init(_ process: Process) {
        self.process = process
    }

    func terminate() {
        if process.isRunning {
            process.terminate()
        }
    }

    func waitForExit() async -> Int32 {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                self.process.waitUntilExit()
                continuation.resume(returning: self.process.terminationStatus)
            }
        }
    }
}
