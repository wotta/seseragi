import Foundation

/// The yt-dlp command line we use, and the parsing of what it prints back.
public enum YTDLP {
    public enum Event: Equatable, Sendable {
        case title(String)
        case file(String)
        case progress(received: Int64, total: Int64, secondsLeft: Int?)
        /// A post-processor (ExtractAudio, FixupM4a, MoveFiles, …) started.
        case postprocessing(String)

        static let titleTag = "SFTITLE "
        static let fileTag = "SFFILE "
        static let progressTag = "SFPROG "
        static let postprocessTag = "SFPOST "

        public init?(line: String) {
            if line.hasPrefix(Self.titleTag) {
                self = .title(String(line.dropFirst(Self.titleTag.count)))
            } else if line.hasPrefix(Self.fileTag) {
                self = .file(String(line.dropFirst(Self.fileTag.count)))
            } else if line.hasPrefix(Self.progressTag) {
                // "<received> <total or estimate> <eta>", where any field can be "NA".
                let parts = line.dropFirst(Self.progressTag.count).split(separator: " ")
                guard parts.count >= 2,
                      let received = Double(parts[0]),
                      let total = Double(parts[1]), total > 0 else { return nil }
                let eta = parts.count > 2 ? Double(parts[2]).map { Int($0) } : nil
                self = .progress(received: Int64(min(max(received, 0), total)), total: Int64(total), secondsLeft: eta)
            } else if line.hasPrefix(Self.postprocessTag) {
                let parts = line.dropFirst(Self.postprocessTag.count).split(separator: " ", maxSplits: 1)
                guard parts.count == 2, parts[0] == "started" else { return nil }
                self = .postprocessing(String(parts[1]))
            } else {
                return nil
            }
        }
    }

    public static func arguments(
        for url: URL,
        outputTemplate: String,
        ffmpeg: URL?,
        jsRuntime: ExternalTools.JavaScriptRuntime?,
        cookies: CookieSource? = nil
    ) -> [String] {
        var arguments = [
            "--no-playlist", "--playlist-items", "1",
            "--match-filter", "!is_live",
            "--no-mtime", "--no-simulate",
            "--newline", "--progress",
            "--progress-template",
            "download:\(Event.progressTag)%(progress.downloaded_bytes)s %(progress.total_bytes,progress.total_bytes_estimate)s %(progress.eta)s",
            "--progress-template",
            "postprocess:\(Event.postprocessTag)%(progress.status)s %(progress.postprocessor)s",
            "--print", "video:\(Event.titleTag)%(title)s",
            "--print", "after_move:\(Event.fileTag)%(filepath)s",
            "-o", outputTemplate,
        ]
        if let ffmpeg {
            // Grab the best audio and remux/convert it to AAC so AVFoundation can always play it.
            arguments += [
                "-f", "bestaudio[ext=m4a]/bestaudio/best",
                "-x", "--audio-format", "m4a",
                "--ffmpeg-location", ffmpeg.path(percentEncoded: false),
            ]
        } else {
            // Without ffmpeg only formats AVFoundation reads natively are any use.
            arguments += ["-f", "bestaudio[ext=m4a]/best[ext=mp4]"]
        }
        if let jsRuntime {
            arguments += ["--js-runtimes", "\(jsRuntime.name):\(jsRuntime.url.path(percentEncoded: false))"]
        }
        if let cookies {
            arguments += cookies.ytdlpArguments
        }
        arguments += ["--", url.absoluteString]
        return arguments
    }

    /// Failures the user can fix themselves get their own error; everything else is yt-dlp's message.
    public static func failure(_ stderr: [String], status: Int32) -> SoundFocusError {
        let summary = errorSummary(stderr, status: status)
        if summary.localizedCaseInsensitiveContains("sign in to confirm") {
            return .signInRequired
        }
        let cookieProblems = [
            "cookies database", "Cookies.binarycookies", "cookies.sqlite", "Operation not permitted", "Netscape format",
        ]
        if cookieProblems.contains(where: { summary.localizedCaseInsensitiveContains($0) }) {
            return .cookiesUnreadable(summary)
        }
        return .toolFailed(summary)
    }

    /// Turns `ERROR: [youtube] abc123: Video unavailable` into `Video unavailable`.
    public static func errorSummary(_ stderr: [String], status: Int32) -> String {
        if let line = stderr.last(where: { $0.hasPrefix("ERROR:") }) {
            let message = line.dropFirst("ERROR:".count).trimmingCharacters(in: .whitespaces)
            return message.replacing(/^\[[^\]]+\]\s*[^:\s]+:\s*/, with: "")
        }
        if let line = stderr.last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            return line
        }
        return "yt-dlp stopped with exit code \(status)."
    }
}
