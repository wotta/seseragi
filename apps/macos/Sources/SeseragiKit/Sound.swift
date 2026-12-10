import Foundation

/// A cached, ready-to-loop sound in the library.
public struct Sound: Codable, Identifiable, Hashable, Sendable {
    public enum Origin: String, Codable, Sendable {
        /// Copied from a local file.
        case file
        /// Downloaded from a direct audio URL.
        case link
        /// Extracted from a video page (YouTube, SoundCloud, …) with yt-dlp.
        case video
        /// Rendered by Seseragi itself: white/pink/brown noise, or a Sound Studio mix (with `recipe`).
        case generated
    }

    public let id: UUID
    public var title: String
    /// File name inside the store's sounds directory.
    public var fileName: String
    public var origin: Origin
    public var sourceURL: URL?
    public var duration: TimeInterval
    public var addedAt: Date
    /// How a Sound Studio mix was made, so it can be opened there again. Nil for everything else.
    public var recipe: Soundscape?

    public init(
        id: UUID,
        title: String,
        fileName: String,
        origin: Origin,
        sourceURL: URL? = nil,
        duration: TimeInterval,
        addedAt: Date = .now,
        recipe: Soundscape? = nil
    ) {
        self.id = id
        self.title = title
        self.fileName = fileName
        self.origin = origin
        self.sourceURL = sourceURL
        self.duration = duration
        self.addedAt = addedAt
        self.recipe = recipe
    }
}

public enum SeseragiError: LocalizedError, Equatable {
    case unsupportedFormat(String)
    case httpStatus(Int)
    case toolFailed(String)
    case nothingDownloaded
    case cannotDecode
    /// YouTube's "Sign in to confirm you're not a bot" (or age check). Cookies from a signed-in browser fix it.
    case signInRequired
    case cookiesUnreadable(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let ext):
            let type = ext.isEmpty ? "This file type" : "A .\(ext) file"
            return "\(type) can't be played. Install ffmpeg (brew install ffmpeg) so Seseragi can convert it."
        case .httpStatus(let code):
            return "The server answered with HTTP \(code)."
        case .toolFailed(let message):
            return message
        case .nothingDownloaded:
            return "Nothing was downloaded. Live streams can't be cached."
        case .cannotDecode:
            return "The audio couldn't be decoded."
        case .signInRequired:
            return "YouTube wants a signed-in session before it hands over this video."
        case .cookiesUnreadable(let detail):
            return "Couldn't read the browser's cookies: \(detail)"
        }
    }
}
