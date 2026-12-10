import AVFoundation
import Foundation

public struct ImportedAudio: Sendable, Equatable {
    public let fileName: String
    public let title: String
    public let duration: TimeInterval
}

public enum ImportUpdate: Sendable, Equatable {
    case title(String)
    case downloading(received: Int64, total: Int64, secondsLeft: Int?)
    case converting
}

/// Reports a URLSession download's bytes as they arrive (the async API has no progress of its own).
private final class DownloadProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let onUpdate: @Sendable (ImportUpdate) -> Void
    private var observation: NSKeyValueObservation?

    init(onUpdate: @escaping @Sendable (ImportUpdate) -> Void) {
        self.onUpdate = onUpdate
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let onUpdate = onUpdate
        // Byte counters, not `task.progress`: for async downloads that one counts in arbitrary units.
        observation = task.observe(\.countOfBytesReceived) { task, _ in
            let total = task.countOfBytesExpectedToReceive
            guard total > 0 else { return } // No Content-Length: the row keeps its spinner text.
            onUpdate(.downloading(received: task.countOfBytesReceived, total: total, secondsLeft: nil))
        }
    }
}

/// Gets audio from wherever it lives into the cache as a file AVFoundation can loop.
/// Every file an import writes is named `<id>…` so a failed import can be cleaned up by id.
public struct Importer: Sendable {
    public let store: SoundStore
    public let tools: ExternalTools

    public init(store: SoundStore, tools: ExternalTools) {
        self.store = store
        self.tools = tools
    }

    public func importFile(
        at source: URL,
        id: UUID,
        onUpdate: @escaping @Sendable (ImportUpdate) -> Void = { _ in }
    ) async throws -> ImportedAudio {
        let destination = cacheURL(for: id, extension: source.pathExtension)
        try FileManager.default.copyItem(at: source, to: destination)
        let (file, duration) = try await makePlayable(destination, id: id, onUpdate: onUpdate)
        return ImportedAudio(
            fileName: file.lastPathComponent,
            title: source.deletingPathExtension().lastPathComponent,
            duration: duration
        )
    }

    public func importAudioLink(
        _ url: URL,
        id: UUID,
        onUpdate: @escaping @Sendable (ImportUpdate) -> Void = { _ in }
    ) async throws -> ImportedAudio {
        let delegate = DownloadProgressDelegate(onUpdate: onUpdate)
        let (download, response) = try await URLSession.shared.download(from: url, delegate: delegate)
        defer { try? FileManager.default.removeItem(at: download) }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw SeseragiError.httpStatus(http.statusCode)
        }

        let suggested = response.suggestedFilename.map { URL(filePath: $0).pathExtension } ?? ""
        let ext = [url.pathExtension, suggested].first { !$0.isEmpty } ?? ""
        let destination = cacheURL(for: id, extension: ext)
        try FileManager.default.moveItem(at: download, to: destination)
        let (file, duration) = try await makePlayable(destination, id: id, onUpdate: onUpdate)

        let name = url.deletingPathExtension().lastPathComponent
        return ImportedAudio(
            fileName: file.lastPathComponent,
            title: name.removingPercentEncoding ?? name,
            duration: duration
        )
    }

    /// Pulls the audio track out of a YouTube (or any yt-dlp supported) page.
    public func importVideoLink(
        _ url: URL,
        id: UUID,
        ytdlp: URL,
        cookies: CookieSource? = nil,
        onUpdate: @escaping @Sendable (ImportUpdate) -> Void
    ) async throws -> ImportedAudio {
        var jsRuntime = tools.javaScriptRuntime()
        var mayUpdateYTDLP = tools.isManaged(ytdlp)
        let template = store.soundsDirectory.appending(path: "\(id.uuidString).%(ext)s").path(percentEncoded: false)

        while true {
            try Task.checkCancellation()
            let arguments = YTDLP.arguments(
                for: url, outputTemplate: template, ffmpeg: tools.ffmpeg(), jsRuntime: jsRuntime, cookies: cookies
            )
            let output = try await ProcessRunner.run(ytdlp, arguments: arguments, environment: tools.environment) { line in
                switch YTDLP.Event(line: line) {
                case .title(let title):
                    onUpdate(.title(title))
                case .progress(let received, let total, let secondsLeft):
                    onUpdate(.downloading(received: received, total: total, secondsLeft: secondsLeft))
                case .postprocessing(let name) where name != "MoveFiles":
                    onUpdate(.converting)
                case .postprocessing, .file, nil:
                    break
                }
            }

            let events = (output.stdout + output.stderr).compactMap(YTDLP.Event.init(line:))
            let downloaded = events.reversed().lazy.compactMap { if case .file(let path) = $0 { path } else { nil } }.first
            let title = events.lazy.compactMap { if case .title(let title) = $0 { title } else { nil } }.first

            if output.status == 0, let downloaded {
                let (file, duration) = try await makePlayable(URL(filePath: downloaded), id: id, onUpdate: onUpdate)
                return ImportedAudio(fileName: file.lastPathComponent, title: title ?? url.host() ?? "Untitled", duration: duration)
            }

            store.discardFiles(for: id)
            // Older yt-dlp builds don't know --js-runtimes yet.
            if jsRuntime != nil, output.stderr.contains(where: { $0.contains("no such option") }) {
                jsRuntime = nil
                continue
            }
            let failure = YTDLP.failure(output.stderr, status: output.status)
            if output.status != 0 {
                switch failure {
                case .signInRequired, .cookiesUnreadable:
                    throw failure // A newer yt-dlp won't fix these; the user has to.
                default:
                    break // Possibly a site change: worth updating yt-dlp below.
                }
            }
            // Sites change all the time and yt-dlp follows; our own copy we can update ourselves.
            if mayUpdateYTDLP {
                mayUpdateYTDLP = false
                let update = try await ProcessRunner.run(ytdlp, arguments: ["--update"], environment: tools.environment)
                let updated = update.status == 0 && !(update.stdout + update.stderr).contains { $0.contains("up to date") }
                if updated { continue }
            }
            throw output.status == 0 ? SeseragiError.nothingDownloaded : failure
        }
    }

    public func generateNoise(_ color: NoiseColor, id: UUID) async throws -> ImportedAudio {
        let destination = cacheURL(for: id, extension: "wav")
        try NoiseGenerator.write(color, to: destination)
        return ImportedAudio(fileName: destination.lastPathComponent, title: color.title, duration: NoiseGenerator.duration)
    }

    /// Renders a Sound Studio mix to a loop that `LoopBuffer` plays seamlessly.
    public func generateSoundscape(_ scape: Soundscape, title: String, id: UUID) async throws -> ImportedAudio {
        let destination = cacheURL(for: id, extension: "wav")
        try await SoundscapeRenderer.writeLoopInBackground(scape, to: destination)
        return ImportedAudio(fileName: destination.lastPathComponent, title: title, duration: SoundscapeRenderer.loopDuration)
    }

    /// Keeps files AVFoundation can read; converts anything else to AAC with ffmpeg.
    func makePlayable(
        _ file: URL,
        id: UUID,
        onUpdate: @Sendable (ImportUpdate) -> Void = { _ in }
    ) async throws -> (URL, TimeInterval) {
        if let duration = Self.playableDuration(of: file) {
            return (file, duration)
        }
        guard let ffmpeg = tools.ffmpeg() else {
            try? FileManager.default.removeItem(at: file)
            throw SeseragiError.unsupportedFormat(file.pathExtension)
        }
        onUpdate(.converting)

        let converted = store.soundsDirectory.appending(path: "\(id.uuidString)-aac.m4a")
        let result = try await ProcessRunner.run(ffmpeg, arguments: [
            "-nostdin", "-hide_banner", "-loglevel", "error", "-y",
            "-i", file.path(percentEncoded: false),
            "-vn", "-map", "0:a:0", "-c:a", "aac", "-b:a", "192k",
            converted.path(percentEncoded: false),
        ], environment: tools.environment)
        try? FileManager.default.removeItem(at: file)

        guard result.status == 0, let duration = Self.playableDuration(of: converted) else {
            try? FileManager.default.removeItem(at: converted)
            throw SeseragiError.toolFailed(result.stderr.last ?? "ffmpeg couldn't convert this file.")
        }
        return (converted, duration)
    }

    /// Opens the file and decodes a first chunk: a readable header alone doesn't prove the codec works.
    public static func playableDuration(of url: URL) -> TimeInterval? {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0,
              let probe = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4_096),
              (try? file.read(into: probe)) != nil, probe.frameLength > 0 else { return nil }
        return Double(file.length) / file.processingFormat.sampleRate
    }

    private func cacheURL(for id: UUID, extension ext: String) -> URL {
        let ext = ext.isEmpty ? "audio" : ext.lowercased()
        return store.soundsDirectory.appending(path: "\(id.uuidString).\(ext)")
    }
}
