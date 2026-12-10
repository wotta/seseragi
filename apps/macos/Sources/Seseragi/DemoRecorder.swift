#if DEBUG
import AppKit
import SeseragiKit
import SwiftUI

/// Renders the README's demo GIF frames: the real popover with made-up sounds and a checklist,
/// hanging from a pretend menu bar, next to a terminal running `seseragi todo`. Nothing is recorded
/// from the screen, so it needs no permissions and comes out the same every time.
///
/// Debug builds only. Run it through `scripts/make-demo-gif.sh`, which gives it a scratch data
/// folder and its own settings domain, so your library, checklist and timer stay untouched.
@MainActor
enum DemoRecorder {
    static let processName = "SeseragiDemo"
    static let fps = 12.0
    static let size = CGSize(width: 880, height: 580)

    static func main(_ arguments: [String]) -> Never {
        guard let output = arguments.first.map({ URL(filePath: $0, directoryHint: .isDirectory) }) else {
            FileHandle.standardError.write(Data("Usage: SeseragiDemo demo <frames folder> [light|dark]\n".utf8))
            exit(2)
        }
        // Refuse anything that could reach the real library or settings.
        guard Bundle.main.bundleIdentifier == nil,
              ProcessInfo.processInfo.processName == processName,
              let dataDirectory = ProcessInfo.processInfo.environment["SESERAGI_DATA_DIR"], !dataDirectory.isEmpty else {
            FileHandle.standardError.write(Data("Run the demo through scripts/make-demo-gif.sh.\n".utf8))
            exit(2)
        }
        let dark = arguments.dropFirst().first == "dark"

        UserDefaults.standard.removePersistentDomain(forName: processName)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task {
            do {
                try await Recording(output: output, data: URL(filePath: dataDirectory), dark: dark).run()
                UserDefaults.standard.removePersistentDomain(forName: processName)
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("Demo failed: \(error)\n".utf8))
                exit(1)
            }
        }
        app.run()
        exit(0)
    }
}

// MARK: - The script

@MainActor
private final class Recording {
    private let output: URL
    private let model: AppModel
    private let focus: FocusModel
    private let stage = DemoStage()
    private let hosting: NSHostingView<AnyView>
    private let window: NSWindow
    private var frameNumber = 0
    private let writes = FrameWrites()

    init(output: URL, data: URL, dark: Bool) throws {
        self.output = output
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try Self.seedLibrary(in: SoundStore(root: data))

        // Capturing a frame takes longer than showing one, so the timer runs on frame time instead.
        let start = Date.now
        FocusModel.currentTime = { [unowned stage] in start.addingTimeInterval(Double(stage.frame) / DemoRecorder.fps) }
        model = AppModel()
        focus = FocusModel(sounds: model)
        focus.pane = .sounds

        let view = DemoStageView(stage: stage)
            .environment(model)
            .environment(focus)
            .environment(StudioModel(sounds: model))
            .environment(\.colorScheme, dark ? .dark : .light)
        hosting = NSHostingView(rootView: AnyView(view))
        hosting.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: -20_000, y: -20_000), size: DemoRecorder.size),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.appearance = hosting.appearance
        window.contentView = hosting
        window.orderFrontRegardless()
    }

    func run() async throws {
        let rain = model.sounds[0]
        // Where things sit on the stage, measured from rendered frames.
        let rainRow = CGPoint(x: 640, y: 190)
        let focusTab = CGPoint(x: 727, y: 134)
        let startButton = CGPoint(x: 802, y: 217)

        stage.cursor = CGPoint(x: 420, y: 420)
        try await hold(0.8)

        // Pick a sound.
        try await moveCursor(to: rainRow, seconds: 0.7)
        try await click { self.model.select(rain) }
        model.player.volume = 0 // Looks like it plays; stays quiet while rendering.
        try await hold(1.4)

        // Over to the timer, then fill the checklist from the terminal.
        try await moveCursor(to: focusTab, seconds: 0.6)
        try await click { self.focus.pane = .focus }
        try await hold(0.6)
        try await moveCursor(to: CGPoint(x: 300, y: 300), seconds: 0.6)
        try await type(#"seseragi todo add "Draft the release notes" "Review the open PR" "Answer support email""#)
        try await hold(1.4)

        // Start focusing: the countdown shows in the menu bar.
        try await moveCursor(to: startButton, seconds: 0.8)
        try await click { self.focus.startFocus() }
        try await moveCursor(to: CGPoint(x: 700, y: 470), seconds: 0.5)
        try await hold(1.4)

        // An agent (or you) ticks one off from the shell; the popover follows along.
        try await moveCursor(to: CGPoint(x: 300, y: 330), seconds: 0.6)
        try await type("seseragi todo done release")
        try await hold(1.2)
        try await type("seseragi todo")
        try await hold(2.6)
        await writes.wait()
    }

    // MARK: Steps

    private func hold(_ seconds: Double) async throws {
        for _ in 0..<frames(seconds) { try await frame() }
    }

    private func moveCursor(to target: CGPoint, seconds: Double) async throws {
        let start = stage.cursor
        let count = frames(seconds)
        for step in 1...count {
            let t = Double(step) / Double(count)
            let eased = t * t * (3 - 2 * t)
            stage.cursor = CGPoint(x: start.x + (target.x - start.x) * eased, y: start.y + (target.y - start.y) * eased)
            try await frame()
        }
    }

    private func click(_ action: @escaping () -> Void) async throws {
        stage.isPressed = true
        try await frame()
        action()
        stage.isPressed = false
        try await frame()
    }

    /// Types a command into the terminal, runs it for real against the demo checklist, and prints its output.
    private func type(_ command: String) async throws {
        var typed = ""
        stage.typing = typed
        var characters = command[...]
        while !characters.isEmpty {
            typed += String(characters.prefix(3))
            characters = characters.dropFirst(3)
            stage.typing = typed
            try await frame()
        }
        try await hold(0.3)
        stage.typing = nil
        stage.lines.append(.init(text: command, isCommand: true))
        var todo = TodoCommand(store: try FocusTaskStore.standard())
        todo.standardOutput = { [stage] text in
            stage.lines.append(contentsOf: text.split(separator: "\n").map { .init(text: String($0), isCommand: false) })
        }
        _ = todo.run(Self.shellWords(command).dropFirst(2).map { $0 })
        try await frame()
    }

    private func frames(_ seconds: Double) -> Int { max(1, Int((seconds * DemoRecorder.fps).rounded())) }

    /// Lets SwiftUI catch up, then saves what the stage looks like now.
    private func frame() async throws {
        stage.frame = frameNumber
        try await Task.sleep(for: .seconds(1 / DemoRecorder.fps))
        hosting.layoutSubtreeIfNeeded()
        guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        guard let image = bitmap.cgImage else { return }
        frameNumber += 1
        let url = output.appending(path: String(format: "%04d.png", frameNumber))
        // Encoding is the slow part. Off the main actor, so the timer on screen keeps pace with the frames.
        writes.addTask { Self.writePNG(image, to: url) }
    }

    private nonisolated static func writePNG(_ image: CGImage, to url: URL) {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
    }

    // MARK: Setup

    /// A plausible library. Every entry plays the same generated noise, muted anyway.
    private static func seedLibrary(in store: SoundStore) throws {
        try store.prepare()
        let audio = store.soundsDirectory.appending(path: "noise.wav")
        try NoiseGenerator.write(.brown, to: audio)
        let entries: [(String, Sound.Origin, String?, TimeInterval)] = [
            ("Rain on a tin roof", .video, "https://www.youtube.com/watch?v=demo", 36_000),
            ("Forest stream at dawn", .video, "https://www.youtube.com/watch?v=demo2", 11_565),
            ("Café murmur", .file, nil, 3_730),
            ("Brown Noise", .generated, nil, NoiseGenerator.duration),
            ("Pink Noise", .generated, nil, NoiseGenerator.duration),
            ("White Noise", .generated, nil, NoiseGenerator.duration),
        ]
        let sounds = entries.map { title, origin, link, duration in
            Sound(id: UUID(), title: title, fileName: audio.lastPathComponent, origin: origin,
                  sourceURL: link.flatMap(URL.init(string:)), duration: duration)
        }
        try store.save(sounds)
        try FocusTaskStore(url: store.root.appending(path: "focus-tasks.json")).update { $0 = [] }
    }

    /// Splits a command line on spaces, keeping "quoted parts" together.
    private static func shellWords(_ line: String) -> [String] {
        var words: [String] = []
        var current = ""
        var quoted = false
        for character in line {
            if character == "\"" {
                quoted.toggle()
            } else if character == " ", !quoted {
                if !current.isEmpty { words.append(current) }
                current = ""
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { words.append(current) }
        return words
    }
}

/// PNG writes still in flight.
private final class FrameWrites: @unchecked Sendable {
    private let group = DispatchGroup()
    private let queue = DispatchQueue(label: "demo.frames", qos: .userInitiated, attributes: .concurrent)

    func addTask(_ work: @escaping @Sendable () -> Void) {
        queue.async(group: group, execute: work)
    }

    func wait() async {
        await withCheckedContinuation { continuation in
            group.notify(queue: .global()) { continuation.resume() }
        }
    }
}

// MARK: - The stage

@MainActor
@Observable
private final class DemoStage {
    struct Line: Identifiable {
        let id = UUID()
        let text: String
        let isCommand: Bool
    }

    var lines: [Line] = []
    var typing: String? = ""
    var cursor = CGPoint.zero
    var isPressed = false
    @ObservationIgnored var frame = 0
}

/// A pretend desktop: menu bar, a terminal on the left, the popover under its menu bar icon.
private struct DemoStageView: View {
    let stage: DemoStage
    @Environment(AppModel.self) private var model
    @Environment(FocusModel.self) private var focus
    @Environment(\.colorScheme) private var colorScheme

    static let popoverOrigin = CGPoint(x: 524, y: 30)

    var body: some View {
        ZStack(alignment: .topLeading) {
            desktop
            DemoTerminal(stage: stage)
                .frame(width: 460, height: 340)
                .offset(x: 32, y: 120)
            MenuContentView()
                .background(Color(nsColor: .windowBackgroundColor))
                .clipShape(.rect(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.12)))
                .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
                .offset(x: Self.popoverOrigin.x, y: Self.popoverOrigin.y)
            menuBar
            pointer
        }
        .frame(width: DemoRecorder.size.width, height: DemoRecorder.size.height, alignment: .topLeading)
        .clipped()
    }

    private var desktop: some View {
        LinearGradient(
            colors: colorScheme == .dark
                ? [Color(red: 0.16, green: 0.13, blue: 0.16), Color(red: 0.10, green: 0.15, blue: 0.19)]
                : [Color(red: 0.98, green: 0.945, blue: 0.97), Color(red: 0.88, green: 0.96, blue: 1)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
    }

    private var menuBar: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(.bar)
            HStack(spacing: 18) {
                Image(systemName: "apple.logo")
                Text("Terminal").fontWeight(.bold)
                Text("Shell")
                Text("Edit")
                Text("View")
                Spacer()
                Image(systemName: "wifi")
                Image(systemName: "battery.75percent")
                Text("Wed 9 Dec  09:41")
            }
            .padding(.horizontal, 16)
            .frame(height: 24)
            MenuBarLabel(model: model, focus: focus)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(.primary.opacity(0.1), in: .rect(cornerRadius: 5))
                .offset(x: Self.popoverOrigin.x + 6, y: 1)
        }
        .font(.system(size: 13))
        .frame(height: 24)
    }

    private var pointer: some View {
        Image(nsImage: NSCursor.arrow.image)
            .scaleEffect(stage.isPressed ? 0.85 : 1, anchor: .topLeading)
            .background(alignment: .topLeading) {
                if stage.isPressed {
                    Circle()
                        .fill(Color.accentColor.opacity(0.3))
                        .frame(width: 26, height: 26)
                        .offset(x: -9, y: -9)
                }
            }
            .offset(x: stage.cursor.x - 4, y: stage.cursor.y - 4)
    }
}

private struct DemoTerminal: View {
    let stage: DemoStage
    private static let pink = Color(red: 0.882, green: 0.078, blue: 0.525)

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18), Color(red: 0.16, green: 0.78, blue: 0.25)], id: \.self) {
                    Circle().fill($0).frame(width: 12, height: 12)
                }
                Spacer()
                Text("~ — zsh").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.55))
                Spacer()
                Color.clear.frame(width: 52, height: 1)
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Color(white: 0.2))

            VStack(alignment: .leading, spacing: 3) {
                ForEach(stage.lines.suffix(14)) { line in
                    if line.isCommand {
                        prompt(line.text)
                    } else {
                        Text(line.text).foregroundStyle(.white.opacity(0.72))
                    }
                }
                if let typing = stage.typing {
                    prompt(typing + "▋")
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 12, design: .monospaced))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(12)
        }
        .background(Color(white: 0.11))
        .clipShape(.rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.12)))
        .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
        .environment(\.colorScheme, .dark)
    }

    private func prompt(_ text: String) -> some View {
        (Text("❯ ").foregroundColor(Self.pink).bold() + Text(text).foregroundColor(.white))
            .fixedSize(horizontal: false, vertical: true)
    }
}
#endif
