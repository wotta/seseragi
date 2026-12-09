import Foundation

/// Where yt-dlp gets a signed-in session from when a site (YouTube) refuses anonymous downloads.
public enum CookieSource: Codable, Hashable, Sendable {
    case browser(CookieBrowser)
    /// A Netscape-format cookies.txt, for browsers yt-dlp can't read directly (Dia, Arc, …).
    case file(URL)

    public var title: String {
        switch self {
        case .browser(let browser): browser.title
        case .file: "cookies.txt File"
        }
    }

    var ytdlpArguments: [String] {
        switch self {
        case .browser(let browser): ["--cookies-from-browser", browser.rawValue]
        case .file(let url): ["--cookies", url.path(percentEncoded: false)]
        }
    }
}

/// The macOS browsers yt-dlp can read cookies from; raw values are yt-dlp's names.
public enum CookieBrowser: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case chrome, brave, edge, firefox, safari, chromium, opera, vivaldi

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .chrome: "Google Chrome"
        case .brave: "Brave"
        case .edge: "Microsoft Edge"
        case .firefox: "Firefox"
        case .safari: "Safari"
        case .chromium: "Chromium"
        case .opera: "Opera"
        case .vivaldi: "Vivaldi"
        }
    }

    public var bundleIdentifier: String {
        switch self {
        case .chrome: "com.google.Chrome"
        case .brave: "com.brave.Browser"
        case .edge: "com.microsoft.edgemac"
        case .firefox: "org.mozilla.firefox"
        case .safari: "com.apple.Safari"
        case .chromium: "org.chromium.Chromium"
        case .opera: "com.operasoftware.Opera"
        case .vivaldi: "com.vivaldi.Vivaldi"
        }
    }

    /// What the user has to allow before yt-dlp can read this browser's cookies, if anything.
    public var permissionHint: String? {
        switch self {
        case .firefox:
            nil
        case .safari:
            "Safari's cookies need Full Disk Access for SoundFocus (System Settings › Privacy & Security)."
        case .chrome, .brave, .edge, .chromium, .opera, .vivaldi:
            "macOS will ask to share “\(keychainItem)” from your keychain. Choose Always Allow."
        }
    }

    public enum Access: Sendable {
        case available, needsFullDiskAccess, noCookies
    }

    /// Safari keeps its cookies in its sandbox container, which macOS only opens to apps with
    /// Full Disk Access (and yt-dlp runs under SoundFocus's permissions). Chromium browsers ask
    /// through the keychain instead, and Firefox just works, so they always report `.available`.
    public var access: Access {
        guard self == .safari else { return .available }
        let cookies = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies")
        let descriptor = open(cookies.path(percentEncoded: false), O_RDONLY)
        guard descriptor >= 0 else {
            return errno == EPERM || errno == EACCES ? .needsFullDiskAccess : .noCookies
        }
        close(descriptor)
        return .available
    }

    private var keychainItem: String {
        switch self {
        case .chrome: "Chrome Safe Storage"
        case .brave: "Brave Safe Storage"
        case .edge: "Microsoft Edge Safe Storage"
        case .chromium: "Chromium Safe Storage"
        case .opera: "Opera Safe Storage"
        case .vivaldi: "Vivaldi Safe Storage"
        case .firefox, .safari: ""
        }
    }
}
