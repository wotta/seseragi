import AppKit
import Observation
import ServiceManagement
import SeseragiKit
import UniformTypeIdentifiers

@MainActor
@Observable
final class AppModel {
    enum CookieProblem: Equatable {
        case needsFullDiskAccess
        case unreadable(String)
    }

    struct ImportJob: Identifiable {
        enum Phase: Equatable {
            case preparing(String)
            case downloading(received: Int64, total: Int64, secondsLeft: Int?)
            case converting
        }

        let id: UUID
        var title: String
        var phase: Phase
    }

    private enum DefaultsKey {
        static let volume = "volume"
        static let lastSound = "lastSound"
        static let cookieSource = "cookieSource"
        static let breakPause = "breakPause"
    }

    /// The sound a pomodoro break paused, and where. Saved, so quitting during a break doesn't
    /// lose it.
    private struct BreakPause: Codable {
        var soundID: Sound.ID
        var position: TimeInterval
    }

    private(set) var sounds: [Sound] = []
    private(set) var jobs: [ImportJob] = []
    private(set) var currentID: Sound.ID?
    private(set) var linksWaitingForYTDLP: [URL] = []
    private(set) var isInstallingYTDLP = false
    /// Video links YouTube refused without a signed-in session, waiting for the user to pick one.
    private(set) var linksNeedingSignIn: [URL] = []
    private(set) var cookieSource: CookieSource?
    private(set) var cookieProblem: CookieProblem?
    let installedCookieBrowsers: [CookieBrowser]
    /// Set when the default browser is one yt-dlp can't read cookies from (Dia, Arc, …).
    let unsupportedDefaultBrowser: String?
    private(set) var sleepDeadline: Date?
    private(set) var cacheSize: Int64 = 0
    private(set) var launchesAtLogin = false
    var renamingID: Sound.ID?
    var errorMessage: String?
    var linkText = ""
    var volume: Double = 0.6 {
        didSet {
            player.volume = Float(volume)
            UserDefaults.standard.set(volume, forKey: DefaultsKey.volume)
        }
    }

    let player = LoopPlayer()
    @ObservationIgnored private let store: SoundStore
    @ObservationIgnored private let tools: ExternalTools
    @ObservationIgnored private var importTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var lastProgressRedraw: [UUID: Date] = [:]
    @ObservationIgnored private var libraryObserver: DistributedObserver?
    @ObservationIgnored private var sleepTask: Task<Void, Never>?
    @ObservationIgnored private var breakPause: BreakPause? {
        didSet {
            let data = breakPause.flatMap { try? JSONEncoder().encode($0) }
            UserDefaults.standard.set(data, forKey: DefaultsKey.breakPause)
        }
    }

    init() {
        let store = (try? SoundStore.standard()) ?? SoundStore(root: URL.temporaryDirectory.appending(path: "Seseragi"))
        self.store = store
        try? store.prepare()
        guard InstanceLock.acquire(at: store.lockURL) else {
            FileHandle.standardError.write(Data("Seseragi is already running. Quit the other copy first.\n".utf8))
            exit(0)
        }
        tools = ExternalTools(managedDirectory: store.toolsDirectory)
        installedCookieBrowsers = CookieBrowser.allCases.filter {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleIdentifier) != nil
        }
        unsupportedDefaultBrowser = Self.defaultBrowserNameIfUnsupported()
        cookieSource = UserDefaults.standard.data(forKey: DefaultsKey.cookieSource)
            .flatMap { try? JSONDecoder().decode(CookieSource.self, from: $0) }
        if let saved = UserDefaults.standard.object(forKey: DefaultsKey.volume) as? Double {
            volume = saved
        }
        player.volume = Float(volume)
        breakPause = UserDefaults.standard.data(forKey: DefaultsKey.breakPause)
            .flatMap { try? JSONDecoder().decode(BreakPause.self, from: $0) }
        launchesAtLogin = SMAppService.mainApp.status == .enabled
        loadLibrary()
        libraryObserver = DistributedObserver(SoundStore.didChangeNotification) { [weak self] in self?.reloadLibrary() }
    }

    var currentSound: Sound? {
        guard let currentID else { return nil }
        return sounds.first { $0.id == currentID }
    }

    var isPlaying: Bool { player.state == .playing }

    // MARK: Playback

    /// Clicking a row: toggles the current sound, or switches to another one.
    func select(_ sound: Sound) {
        if sound.id == currentID, player.state != .idle {
            togglePlayback()
        } else {
            play(sound)
        }
    }

    func play(_ sound: Sound, from position: TimeInterval = 0) {
        breakPause = nil // Your choice now; the end of the break leaves it alone.
        currentID = sound.id
        UserDefaults.standard.set(sound.id.uuidString, forKey: DefaultsKey.lastSound)
        let url = store.fileURL(for: sound)
        Task {
            do {
                try await player.play(url, from: position)
            } catch {
                show(error, context: "Couldn't play “\(sound.title)”")
            }
        }
    }

    func togglePlayback() {
        breakPause = nil
        switch player.state {
        case .playing:
            Task { await player.pause() }
        case .paused:
            Task {
                do { try await player.resume() } catch { show(error, context: "Couldn't resume") }
            }
        case .idle:
            if let sound = currentSound ?? sounds.first {
                play(sound)
            }
        }
    }

    /// Pomodoro breaks pause the loop. Only a sound the break interrupted comes back afterwards,
    /// from where it stopped. Playing, pausing or removing it by hand during the break cancels that.
    func pauseForBreak() {
        guard isPlaying, let currentID else { return }
        breakPause = BreakPause(soundID: currentID, position: player.position ?? 0)
        Task { await player.pause() }
    }

    func endBreak(resumingPlayback: Bool) {
        guard let pause = breakPause else { return }
        breakPause = nil
        guard resumingPlayback else { return }
        switch player.state {
        case .paused:
            togglePlayback()
        case .idle:
            // Seseragi was quit during the break: start the sound again where it was.
            if let sound = sounds.first(where: { $0.id == pause.soundID }) {
                play(sound, from: pause.position)
            }
        case .playing:
            break
        }
    }

    func setSleepTimer(minutes: Int?) {
        sleepTask?.cancel()
        sleepTask = nil
        guard let minutes else {
            sleepDeadline = nil
            return
        }
        sleepDeadline = .now.addingTimeInterval(TimeInterval(minutes * 60))
        sleepTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(minutes * 60))
            guard !Task.isCancelled, let self else { return }
            sleepDeadline = nil
            sleepTask = nil
            breakPause = nil
            await player.stop(fadeDuration: 8)
        }
    }

    // MARK: Adding sounds

    func submitLink() {
        guard !linkText.isEmpty else { return }
        guard let link = LinkKind(linkText) else {
            errorMessage = "That doesn't look like a link. Paste a YouTube, SoundCloud or direct audio URL."
            return
        }
        linkText = ""
        add(link)
    }

    func add(_ link: LinkKind) {
        switch link {
        case .directAudio(let url):
            startImport(title: url.lastPathComponent, origin: .link, source: url) { importer, id, onUpdate in
                try await importer.importAudioLink(url, id: id, onUpdate: onUpdate)
            }
        case .video(let url):
            guard let ytdlp = tools.ytdlp() else {
                if !linksWaitingForYTDLP.contains(url) {
                    linksWaitingForYTDLP.append(url)
                }
                return
            }
            let cookies = cookieSource
            if case .browser(let browser)? = cookies, browser.access == .needsFullDiskAccess {
                // Don't even start yt-dlp: it would fail the same way.
                cookieProblem = .needsFullDiskAccess
                needsSignIn(url)
                return
            }
            startImport(title: Self.shortDescription(of: url), origin: .video, source: url) { importer, id, onUpdate in
                try await importer.importVideoLink(url, id: id, ytdlp: ytdlp, cookies: cookies, onUpdate: onUpdate)
            }
        }
    }

    func add(droppedURLs urls: [URL]) {
        for url in urls {
            if url.isFileURL {
                addFiles([url])
            } else if let link = LinkKind(url.absoluteString) {
                add(link)
            }
        }
    }

    func chooseFiles() {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.title = "Add Sounds"
        panel.prompt = "Add"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.audio, .audiovisualContent]
        guard panel.runModal() == .OK else { return }
        addFiles(panel.urls)
    }

    func addFiles(_ urls: [URL]) {
        for url in urls {
            startImport(title: url.deletingPathExtension().lastPathComponent, origin: .file, source: nil) { importer, id, onUpdate in
                try await importer.importFile(at: url, id: id, onUpdate: onUpdate)
            }
        }
    }

    func addNoise(_ color: NoiseColor) {
        startImport(title: color.title, origin: .generated, source: nil) { importer, id, _ in
            try await importer.generateNoise(color, id: id)
        }
    }

    /// Renders a Sound Studio mix into the library, with an import row while it works.
    func addSoundscape(_ scape: Soundscape, title: String) {
        startImport(title: title, origin: .generated, source: nil, recipe: scape) { importer, id, _ in
            try await importer.generateSoundscape(scape, title: title, id: id)
        }
    }

    func cancelImport(_ id: UUID) {
        importTasks[id]?.cancel()
    }

    func installYTDLP() {
        guard !isInstallingYTDLP else { return }
        isInstallingYTDLP = true
        Task {
            defer { isInstallingYTDLP = false }
            do {
                if tools.ytdlp() == nil {
                    _ = try await tools.installYTDLP()
                }
                let waiting = linksWaitingForYTDLP
                linksWaitingForYTDLP = []
                for url in waiting {
                    add(.video(url))
                }
            } catch {
                show(error, context: "Couldn't install yt-dlp")
            }
        }
    }

    func dismissYTDLPPrompt() {
        linksWaitingForYTDLP = []
    }

    // MARK: YouTube sign-in

    func useCookies(_ source: CookieSource?) {
        cookieSource = source
        if let source, let data = try? JSONEncoder().encode(source) {
            UserDefaults.standard.set(data, forKey: DefaultsKey.cookieSource)
        } else {
            UserDefaults.standard.removeObject(forKey: DefaultsKey.cookieSource)
        }
        if case .file = source {} else {
            try? FileManager.default.removeItem(at: cookiesFileURL) // Don't keep a copy of the login around.
        }
    }

    func retrySignIn(with source: CookieSource) {
        useCookies(source)
        cookieProblem = nil
        let links = linksNeedingSignIn
        linksNeedingSignIn = []
        for url in links {
            add(.video(url))
        }
    }

    func dismissSignInPrompt() {
        linksNeedingSignIn = []
        cookieProblem = nil
    }

    func openFullDiskAccessSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }

    private func needsSignIn(_ url: URL) {
        if !linksNeedingSignIn.contains(url) {
            linksNeedingSignIn.append(url)
        }
    }

    /// For browsers yt-dlp can't read (Dia, Arc): a cookies.txt exported with a browser extension.
    /// It's copied into the app's folder, readable by you only, so the export itself can be deleted.
    func chooseCookiesFile(retrying: Bool) {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.title = "Choose a cookies.txt File"
        panel.message = "Export your YouTube cookies in Netscape format with a browser extension, then pick the file."
        panel.prompt = "Use"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let picked = panel.url else { return }

        let destination = cookiesFileURL
        do {
            if FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: picked, to: destination)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path(percentEncoded: false))
        } catch {
            show(error, context: "Couldn't use that cookies file")
            return
        }
        if retrying {
            retrySignIn(with: .file(destination))
        } else {
            useCookies(.file(destination))
        }
    }

    private var cookiesFileURL: URL { store.root.appending(path: "cookies.txt") }

    private static func defaultBrowserNameIfUnsupported() -> String? {
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://www.youtube.com")!),
              let bundleID = Bundle(url: app)?.bundleIdentifier,
              !CookieBrowser.allCases.contains(where: { $0.bundleIdentifier == bundleID }) else { return nil }
        return app.deletingPathExtension().lastPathComponent
    }

    // MARK: Library

    func rename(_ sound: Sound, to title: String) {
        renamingID = nil
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        changeLibrary { sounds in
            guard let index = sounds.firstIndex(where: { $0.id == sound.id }) else { return }
            sounds[index].title = title
        }
    }

    func remove(_ sound: Sound) {
        if sound.id == currentID {
            currentID = nil
            UserDefaults.standard.removeObject(forKey: DefaultsKey.lastSound)
            Task { await player.stop() }
        }
        if breakPause?.soundID == sound.id {
            breakPause = nil
        }
        player.forget(store.fileURL(for: sound))
        changeLibrary { $0.removeAll { $0.id == sound.id } }
        store.delete(sound)
        refreshCacheSize()
    }

    func revealInFinder(_ sound: Sound) {
        NSWorkspace.shared.activateFileViewerSelecting([store.fileURL(for: sound)])
    }

    func openSource(of sound: Sound) {
        if let url = sound.sourceURL {
            NSWorkspace.shared.open(url)
        }
    }

    func revealCache() {
        NSWorkspace.shared.open(store.soundsDirectory)
    }

    // MARK: App

    var canLaunchAtLogin: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    func setLaunchesAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            show(error, context: "Couldn't change the login item")
        }
        let status = SMAppService.mainApp.status
        launchesAtLogin = status == .enabled
        if status == .requiresApproval {
            errorMessage = "Allow Seseragi under System Settings › General › Login Items."
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    // MARK: Private

    private typealias ImportWork = @Sendable (
        Importer, UUID, @escaping @Sendable (ImportUpdate) -> Void
    ) async throws -> ImportedAudio

    private func startImport(
        title: String,
        origin: Sound.Origin,
        source: URL?,
        recipe: Soundscape? = nil,
        work: @escaping ImportWork
    ) {
        let id = UUID()
        let importer = Importer(store: store, tools: tools)
        let firstStep = switch origin {
        case .video: "Looking up video…"
        case .link: "Connecting…"
        case .file: "Importing…"
        case .generated: "Generating…"
        }
        jobs.insert(ImportJob(id: id, title: title, phase: .preparing(firstStep)), at: 0)
        importTasks[id] = Task {
            do {
                let result = try await work(importer, id) { [weak self] update in
                    Task { @MainActor in self?.apply(update, toJob: id) }
                }
                // A fresh id: reusing the job's would put two rows with one identity in the list
                // for a moment (undefined behaviour in SwiftUI; it froze the list).
                let sound = Sound(
                    id: UUID(),
                    title: result.title,
                    fileName: result.fileName,
                    origin: origin,
                    sourceURL: source,
                    duration: result.duration,
                    recipe: recipe
                )
                changeLibrary { $0.insert(sound, at: 0) }
            } catch {
                store.discardFiles(for: id)
                let latestTitle = jobs.first { $0.id == id }?.title ?? title
                if Task.isCancelled || error is CancellationError {
                    // Cancelled by the user: nothing to report.
                } else if let source, error as? SeseragiError == .signInRequired {
                    needsSignIn(source)
                } else if let source, case .cookiesUnreadable(let detail)? = error as? SeseragiError {
                    // Keep the link in the sign-in prompt, where the user can fix this and retry.
                    cookieProblem = detail.contains("Cookies.binarycookies") ? .needsFullDiskAccess : .unreadable(detail)
                    needsSignIn(source)
                } else {
                    show(error, context: "Couldn't add “\(latestTitle)”")
                }
            }
            jobs.removeAll { $0.id == id }
            importTasks[id] = nil
            lastProgressRedraw[id] = nil
            refreshCacheSize()
        }
    }

    private func apply(_ update: ImportUpdate, toJob id: UUID) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        switch update {
        case .title(let title):
            jobs[index].title = title
        case .downloading(let received, let total, let secondsLeft):
            // Updates hop over in separate tasks; a late one mustn't drag a conversion back to "downloading".
            guard jobs[index].phase != .converting else { return }
            // yt-dlp and URLSession report many times a second; redrawing ~8 times a second is plenty.
            let now = Date.now
            if received < total, let last = lastProgressRedraw[id], now.timeIntervalSince(last) < 0.12 { return }
            lastProgressRedraw[id] = now
            jobs[index].phase = .downloading(received: received, total: total, secondsLeft: secondsLeft)
        case .converting:
            jobs[index].phase = .converting
        }
    }

    private func loadLibrary() {
        let isFirstRun = !store.hasLibrary
        do {
            try store.prepare()
            // Under the lock, so a sound `seseragi mcp` is just adding isn't taken for an orphan.
            sounds = try store.update { sounds in
                store.removeOrphans(keeping: sounds)
                return sounds
            }
        } catch {
            show(error, context: "Couldn't read your sound library")
        }

        if let id = UserDefaults.standard.string(forKey: DefaultsKey.lastSound).flatMap(UUID.init(uuidString:)),
           let sound = sounds.first(where: { $0.id == id }) {
            currentID = id
            player.preload(store.fileURL(for: sound))
        }

        if isFirstRun {
            seedBuiltInNoise()
        }
        refreshCacheSize()
    }

    /// First run only: one at a time, so the list reliably reads brown, pink, white.
    private func seedBuiltInNoise() {
        let importer = Importer(store: store, tools: tools)
        Task {
            for color in NoiseColor.allCases {
                let id = UUID()
                do {
                    let noise = try await importer.generateNoise(color, id: id)
                    let sound = Sound(
                        id: id, title: noise.title, fileName: noise.fileName,
                        origin: .generated, duration: noise.duration
                    )
                    changeLibrary { $0.append(sound) }
                } catch {
                    store.discardFiles(for: id)
                }
            }
            refreshCacheSize()
        }
    }

    /// Every change is made to the library on disk, so sounds added by `seseragi mcp` aren't lost.
    private func changeLibrary(_ change: (inout [Sound]) -> Void) {
        do {
            sounds = try store.update { sounds in
                change(&sounds)
                return sounds
            }
        } catch {
            show(error, context: "Couldn't save your sound library")
        }
    }

    private func reloadLibrary() {
        do {
            sounds = try store.load()
            refreshCacheSize()
        } catch {
            show(error, context: "Couldn't read your sound library")
        }
    }

    private func refreshCacheSize() {
        cacheSize = store.cacheSize()
    }

    private func show(_ error: any Error, context: String) {
        let detail = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        errorMessage = "\(context). \(detail)"
    }

    static func shortDescription(of url: URL) -> String {
        let host = (url.host() ?? "").replacing(/^www\./, with: "")
        let query = url.query(percentEncoded: false).map { "?\($0)" } ?? ""
        return host + url.path(percentEncoded: false) + query
    }
}
