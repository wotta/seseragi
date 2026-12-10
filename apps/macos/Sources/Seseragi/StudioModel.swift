import AppKit
import Observation
import SeseragiKit
import SwiftUI

/// The Sound Studio: mix synthesized layers, hear them live, add the result to the library.
@MainActor
@Observable
final class StudioModel {
    var soundscape: Soundscape {
        didSet {
            if soundscape != oldValue { preview.update(soundscape) }
        }
    }

    /// Empty means "use the suggested title".
    var title = ""
    private(set) var lastAdded: String?
    let preview = SoundscapePreview()

    /// The recordings, fetched the first time the studio opens. Until they're here the studio
    /// synthesizes every layer.
    enum Recordings: Equatable {
        case ready
        case downloading(received: Int64, total: Int64)
        case failed(String)
    }

    private(set) var recordings: Recordings

    @ObservationIgnored private let sounds: AppModel
    @ObservationIgnored private var download: Task<Void, Never>?
    /// Set when the preview paused the library's sound, so closing the studio brings it back.
    @ObservationIgnored private var pausedLibrarySound = false
    @ObservationIgnored private var window: NSWindow?
    @ObservationIgnored private var windowDelegate: WindowDelegate?

    init(sounds: AppModel) {
        self.sounds = sounds
        var start = SoundscapePreset.all[0].soundscape
        start.seed = .random(in: .min ... .max)
        soundscape = start
        recordings = SampleLibrary.shared == nil ? .downloading(received: 0, total: SoundPack.size) : .ready
    }

    var effectiveTitle: String {
        let typed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty ? soundscape.suggestedTitle : typed
    }

    var canAdd: Bool { !soundscape.activeLayers.isEmpty }

    var isDownloading: Bool {
        if case .downloading = recordings { return true }
        return false
    }

    // MARK: Editing

    func apply(_ preset: SoundscapePreset) {
        var scape = preset.soundscape
        scape.seed = .random(in: .min ... .max)
        soundscape = scape
        title = ""
        lastAdded = nil
    }

    /// Same settings, everything lands somewhere else.
    func shuffle() {
        soundscape.seed = .random(in: .min ... .max)
    }

    func clear() {
        for layer in SoundscapeLayer.allCases {
            soundscape[layer].isOn = false
        }
        title = ""
    }

    func addToLibrary() {
        guard canAdd, !isDownloading else { return }
        let name = effectiveTitle
        sounds.addSoundscape(soundscape, title: name)
        lastAdded = name
    }

    // MARK: Preview

    func togglePreview() {
        if preview.isPlaying {
            stopPreview()
        } else {
            if sounds.isPlaying {
                sounds.togglePlayback()
                pausedLibrarySound = true
            }
            preview.volume = Float(sounds.volume)
            preview.play(soundscape)
        }
    }

    func stopPreview() {
        preview.stop()
        if pausedLibrarySound {
            pausedLibrarySound = false
            if sounds.player.state == .paused { sounds.togglePlayback() }
        }
    }

    // MARK: Recordings

    /// Fetches the recordings unless they're here or already on their way.
    func downloadRecordings() {
        guard SampleLibrary.shared == nil else {
            recordings = .ready
            return
        }
        guard download == nil else { return }
        let store: SoundStore
        do {
            store = try SoundStore.standard()
        } catch {
            recordings = .failed(error.localizedDescription)
            return
        }
        recordings = .downloading(received: 0, total: SoundPack.size)
        // The studio lives as long as the app, so holding on to it here is fine.
        download = Task {
            do {
                try await SoundPack.install(in: store) { received, total in
                    Task { @MainActor in
                        guard case .downloading = self.recordings else { return }
                        self.recordings = .downloading(received: received, total: total)
                    }
                }
                recordings = .ready
                // What's playing was sketched with the synthesizer: hear the real thing.
                preview.refresh(soundscape)
            } catch {
                recordings = .failed(error.localizedDescription)
            }
            download = nil
        }
    }

    // MARK: Window

    /// Opens the studio, optionally with a saved sound's recipe to start from.
    func show(remixing sound: Sound? = nil) {
        if let sound, let recipe = sound.recipe {
            soundscape = recipe
            title = sound.title
            lastAdded = nil
        }
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 640, height: 720),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "Sound Studio"
            window.contentViewController = NSHostingController(rootView: StudioView().environment(self))
            window.setContentSize(NSSize(width: 640, height: 720))
            window.contentMinSize = NSSize(width: 600, height: 480)
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("SoundStudio")
            if !window.setFrameUsingName("SoundStudio") { window.center() }
            let delegate = WindowDelegate { [weak self] in self?.stopPreview() }
            window.delegate = delegate
            windowDelegate = delegate
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        downloadRecordings()
    }

    private final class WindowDelegate: NSObject, NSWindowDelegate {
        let onClose: @MainActor () -> Void

        init(onClose: @escaping @MainActor () -> Void) {
            self.onClose = onClose
        }

        func windowWillClose(_ notification: Notification) {
            MainActor.assumeIsolated { onClose() }
        }
    }
}
