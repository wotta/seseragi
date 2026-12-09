import Foundation

/// What to do with a pasted link: download it straight away, or hand it to yt-dlp.
public enum LinkKind: Equatable, Sendable {
    case directAudio(URL)
    case video(URL)

    public static let audioExtensions: Set<String> = [
        "mp3", "m4a", "aac", "wav", "wave", "aif", "aiff", "aifc", "caf", "flac", "ogg", "oga", "opus", "m4b",
    ]

    public init?(_ text: String) {
        var string = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !string.isEmpty, !string.contains(where: \.isWhitespace) else { return nil }
        if !string.contains("://") {
            string = "https://" + string
        }
        guard let url = URL(string: string),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host(), host.contains(".") else { return nil }

        self = Self.audioExtensions.contains(url.pathExtension.lowercased()) ? .directAudio(url) : .video(url)
    }

    public var url: URL {
        switch self {
        case .directAudio(let url), .video(let url): url
        }
    }
}
