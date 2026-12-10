import SeseragiKit
import SwiftUI

struct MenuContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(FocusModel.self) private var focus

    var body: some View {
        @Bindable var focus = focus
        VStack(spacing: 0) {
            NowPlayingView()
                .padding(14)
            Picker("Show", selection: $focus.pane) {
                Text("Sounds").tag(FocusModel.Pane.sounds)
                Text("Focus").tag(FocusModel.Pane.focus)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding([.horizontal, .bottom], 12)
            Divider()
            switch focus.pane {
            case .sounds:
                LibraryView()
                Divider()
                AddSoundView()
                    .padding(12)
            case .focus:
                FocusView()
            }
            if !model.linksWaitingForYTDLP.isEmpty {
                YTDLPPrompt()
                    .padding([.horizontal, .bottom], 12)
            }
            if !model.linksNeedingSignIn.isEmpty {
                SignInPrompt()
                    .padding([.horizontal, .bottom], 12)
            }
            if let message = model.errorMessage {
                ErrorBanner(message: message)
                    .padding([.horizontal, .bottom], 12)
            }
            Divider()
            FooterView()
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
        .frame(width: 340)
        .dropDestination(for: URL.self) { urls, _ in
            model.add(droppedURLs: urls)
            return !urls.isEmpty
        }
    }
}

// MARK: - Now playing

private struct NowPlayingView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Button(action: model.togglePlayback) {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(Color.accentColor))
                }
                .buttonStyle(.plain)
                .disabled(model.sounds.isEmpty)
                .pointingHandOnHover(!model.sounds.isEmpty)
                .help(model.isPlaying ? "Pause" : "Play")

                VStack(alignment: .leading, spacing: 2) {
                    Text(model.currentSound?.title ?? "Nothing playing")
                        .font(.headline)
                        .lineLimit(1)
                    status
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                SleepTimerMenu()
            }

            HStack(spacing: 8) {
                Image(systemName: "speaker.fill")
                Slider(value: $model.volume, in: 0...1)
                    .controlSize(.small)
                Image(systemName: "speaker.wave.3.fill")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var status: some View {
        if let deadline = model.sleepDeadline {
            HStack(spacing: 3) {
                Text("Stops in")
                Text(timerInterval: min(Date.now, deadline)...deadline, countsDown: true)
                    .monospacedDigit()
            }
        } else {
            switch model.player.state {
            case .playing: Text("Looping")
            case .paused: Text("Paused")
            case .idle:
                if model.sounds.isEmpty {
                    Text("Add a sound below")
                } else {
                    Text(model.currentSound == nil ? "Pick a sound to loop" : "Ready")
                }
            }
        }
    }
}

private struct SleepTimerMenu: View {
    @Environment(AppModel.self) private var model

    private let options: [(minutes: Int, label: String)] = [
        (15, "15 minutes"), (30, "30 minutes"), (45, "45 minutes"),
        (60, "1 hour"), (90, "1½ hours"), (120, "2 hours"),
    ]

    var body: some View {
        Menu {
            Section("Stop playing after") {
                ForEach(options, id: \.minutes) { option in
                    Button(option.label) { model.setSleepTimer(minutes: option.minutes) }
                }
            }
            if model.sleepDeadline != nil {
                Divider()
                Button("Turn Off Timer") { model.setSleepTimer(minutes: nil) }
            }
        } label: {
            Image(systemName: model.sleepDeadline == nil ? "moon.zzz" : "moon.zzz.fill")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .pointingHandOnHover()
        .help("Sleep timer")
    }
}

// MARK: - Library

private struct LibraryView: View {
    @Environment(AppModel.self) private var model

    private static let rowHeight: CGFloat = 40
    private static let rowSpacing: CGFloat = 2
    private static let maxHeight: CGFloat = 300

    var body: some View {
        if model.sounds.isEmpty, model.jobs.isEmpty {
            EmptyLibraryView()
        } else {
            ScrollView {
                LazyVStack(spacing: Self.rowSpacing) {
                    ForEach(model.jobs) { ImportRow(job: $0) }
                    ForEach(model.sounds) { SoundRow(sound: $0) }
                }
                .padding(6)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: listHeight)
        }
    }

    private var listHeight: CGFloat {
        let rows = CGFloat(model.jobs.count + model.sounds.count)
        return min(rows * (Self.rowHeight + Self.rowSpacing) + 12, Self.maxHeight)
    }
}

private struct EmptyLibraryView: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "waveform")
                .font(.title2)
                .foregroundStyle(.tertiary)
            Text("No sounds yet")
                .font(.subheadline.weight(.medium))
            Text("Drop audio files here, paste a YouTube link below, or create a sound of your own with +.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
    }
}

private struct SoundRow: View {
    let sound: Sound
    @Environment(AppModel.self) private var model
    @State private var isHovering = false
    @State private var draftTitle = ""
    @FocusState private var renameFieldFocused: Bool

    private var isCurrent: Bool { model.currentID == sound.id }
    private var isPlaying: Bool { isCurrent && model.isPlaying }
    private var isRenaming: Bool { model.renamingID == sound.id }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isPlaying ? "speaker.wave.2.fill" : sound.symbolName)
                .symbolEffect(.variableColor.iterative, isActive: isPlaying)
                .foregroundStyle(isCurrent ? Color.accentColor : Color.secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 1) {
                if isRenaming {
                    TextField("Name", text: $draftTitle)
                        .textFieldStyle(.plain)
                        .focused($renameFieldFocused)
                        .onSubmit { model.rename(sound, to: draftTitle) }
                        .onExitCommand { model.renamingID = nil }
                        .onAppear {
                            draftTitle = sound.title
                            renameFieldFocused = true
                        }
                        .onChange(of: renameFieldFocused) { _, focused in
                            if !focused, isRenaming { model.rename(sound, to: draftTitle) }
                        }
                } else {
                    Text(sound.title)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Text("\(sound.formattedDuration) · \(sound.sourceLabel)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            if isHovering, !isRenaming {
                Menu {
                    SoundActions(sound: sound)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .foregroundStyle(.secondary)
                .pointingHandOnHover()
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
        .background(rowBackground, in: .rect(cornerRadius: 8))
        .contentShape(.rect)
        .onTapGesture {
            if !isRenaming { model.select(sound) }
        }
        .onHover { isHovering = $0 }
        .pointingHandOnHover(!isRenaming)
        .contextMenu { SoundActions(sound: sound) }
        .help(sound.title)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(sound.title)
        .accessibilityValue(isPlaying ? "Playing" : "")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            if !isRenaming { model.select(sound) }
        }
    }

    private var rowBackground: Color {
        if isCurrent { return Color.accentColor.opacity(0.16) }
        return isHovering ? Color.primary.opacity(0.06) : .clear
    }
}

private struct SoundActions: View {
    let sound: Sound
    @Environment(AppModel.self) private var model
    @Environment(StudioModel.self) private var studio

    var body: some View {
        if sound.recipe != nil {
            Button("Open in Sound Studio…") { studio.show(remixing: sound) }
        }
        Button("Rename…") { model.renamingID = sound.id }
        Button("Show in Finder") { model.revealInFinder(sound) }
        if sound.sourceURL != nil {
            Button("Open Original Link") { model.openSource(of: sound) }
        }
        Divider()
        Button("Remove", role: .destructive) { model.remove(sound) }
    }
}

private struct ImportRow: View {
    let job: AppModel.ImportJob
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle")
                .symbolEffect(.pulse)
                .foregroundStyle(Color.accentColor)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(job.title)
                    .lineLimit(1)
                    .truncationMode(.middle)
                switch job.phase {
                case .downloading(let received, let total, let secondsLeft):
                    HStack(spacing: 6) {
                        ProgressView(value: Double(received), total: Double(total))
                            .controlSize(.small)
                            .frame(width: 80)
                        Text(Self.detail(received: received, total: total, secondsLeft: secondsLeft))
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                case .converting:
                    status("Converting audio…")
                case .preparing(let step):
                    status(step)
                }
            }
            Spacer(minLength: 0)
            Button {
                model.cancelImport(job.id)
            } label: {
                Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.hoverIcon)
            .foregroundStyle(.tertiary)
            .help("Cancel")
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
    }

    private func status(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    /// "45% of 106 MB · 2 min left"
    static func detail(received: Int64, total: Int64, secondsLeft: Int?) -> String {
        let percent = Int(Double(received) / Double(total) * 100)
        var text = "\(percent)% of \(total.formatted(.byteCount(style: .file)))"
        if let secondsLeft, secondsLeft > 0, received < total {
            let remaining = switch secondsLeft {
            case ..<60: "\(secondsLeft) s left"
            case ..<3600: "\(secondsLeft / 60) min left"
            default: "\(secondsLeft / 3600) h \(secondsLeft % 3600 / 60) min left"
            }
            text += " · \(remaining)"
        }
        return text
    }
}

// MARK: - Adding

private struct AddSoundView: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioModel.self) private var studio

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 6) {
            TextField("Paste a YouTube or audio link", text: $model.linkText)
                .textFieldStyle(.roundedBorder)
                .onSubmit(model.submitLink)
            Button(action: model.submitLink) {
                Image(systemName: "arrow.down.circle")
            }
            .buttonStyle(.hoverIcon)
            .foregroundStyle(Color.accentColor)
            .disabled(model.linkText.trimmingCharacters(in: .whitespaces).isEmpty)
            .help("Download and cache this link")
            Menu {
                Button("Create a Sound…") { studio.show() }
                Button("Choose Audio Files…", action: model.chooseFiles)
                Section("Built-in Noise") {
                    ForEach(NoiseColor.allCases, id: \.self) { color in
                        Button(color.title) { model.addNoise(color) }
                    }
                }
                Divider()
                Menu("YouTube Sign-In") {
                    Picker("Use Login From", selection: Binding(
                        get: { model.cookieSource },
                        set: { model.useCookies($0) }
                    )) {
                        Text("Off").tag(CookieSource?.none)
                        ForEach(model.installedCookieBrowsers) { browser in
                            Text(browser.title).tag(CookieSource?.some(.browser(browser)))
                        }
                        if case .file? = model.cookieSource {
                            Text(model.cookieSource?.title ?? "").tag(model.cookieSource)
                        }
                    }
                    .pickerStyle(.inline)
                    Divider()
                    Button("Choose cookies.txt File…") { model.chooseCookiesFile(retrying: false) }
                }
            } label: {
                Image(systemName: "plus")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .pointingHandOnHover()
            .help("Create a sound, or add files or built-in noise")
        }
    }
}

private struct YTDLPPrompt: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Video links need yt-dlp", systemImage: "arrow.down.app")
                .font(.subheadline.weight(.semibold))
            Text("Seseragi can download the open-source yt-dlp tool from GitHub to grab the audio. Use Homebrew? Run `brew install yt-dlp` instead.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Not Now", action: model.dismissYTDLPPrompt)
                Spacer()
                if model.isInstallingYTDLP {
                    ProgressView().controlSize(.small)
                }
                Button("Install yt-dlp", action: model.installYTDLP)
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isInstallingYTDLP)
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 10))
    }
}

private struct SignInPrompt: View {
    @Environment(AppModel.self) private var model
    @State private var browser: CookieBrowser?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("YouTube wants you to sign in", systemImage: "person.badge.key")
                .font(.subheadline.weight(.semibold))
            // Show what's parked here: a submitted link otherwise seems to vanish from the field.
            Label(waitingLinks, systemImage: "link")
                .font(.caption.monospaced())
                .lineLimit(1)
                .truncationMode(.middle)
            Text(explanation)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !model.installedCookieBrowsers.isEmpty {
                Picker("Use login from", selection: $browser) {
                    ForEach(model.installedCookieBrowsers) { browser in
                        Text(browser.title).tag(CookieBrowser?.some(browser))
                    }
                }
                .controlSize(.small)
                if let hint = browser?.permissionHint, model.cookieProblem != .needsFullDiskAccess {
                    Text(hint)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if browser == .safari, model.cookieProblem == .needsFullDiskAccess {
                Button("Open Full Disk Access Settings…", action: model.openFullDiskAccessSettings)
                    .controlSize(.small)
            }

            HStack {
                Button("Not Now", action: model.dismissSignInPrompt)
                Button("Use cookies.txt…") { model.chooseCookiesFile(retrying: true) }
                Spacer()
                Button("Retry") {
                    if let browser { model.retrySignIn(with: .browser(browser)) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(browser == nil)
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 10))
        .onAppear {
            guard browser == nil else { return }
            if case .browser(let current)? = model.cookieSource {
                browser = current
            } else {
                browser = model.installedCookieBrowsers.first
            }
        }
    }

    private var waitingLinks: String {
        let links = model.linksNeedingSignIn
        guard let first = links.first else { return "" }
        let name = AppModel.shortDescription(of: first)
        return links.count == 1 ? name : "\(name) + \(links.count - 1) more"
    }

    private var explanation: String {
        switch model.cookieProblem {
        case .needsFullDiskAccess:
            return "macOS only shares Safari's cookies with apps that have Full Disk Access. Switch Seseragi on in that list (choose Quit & Reopen if asked), then press Retry. Or pick another browser."
        case .unreadable(let detail):
            return "Couldn't read cookies from \(model.cookieSource?.title ?? "the browser"): \(detail)"
        case nil:
            break
        }
        if let source = model.cookieSource {
            return "Still blocked using \(source.title). Check that you're signed in to YouTube there, or try another browser."
        }
        var text = "Seseragi can borrow your YouTube login from a browser you're signed in to. The cookies stay on this Mac and only go to YouTube."
        if let unsupported = model.unsupportedDefaultBrowser {
            text += " \(unsupported) can't share them directly: use another browser, or export a cookies.txt from \(unsupported)."
        }
        return text
    }
}

private struct ErrorBanner: View {
    let message: String
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
            Button {
                model.errorMessage = nil
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.hoverIcon)
            .foregroundStyle(.secondary)
        }
        .padding(10)
        .background(Color.orange.opacity(0.12), in: .rect(cornerRadius: 10))
    }
}

// MARK: - Footer

private struct FooterView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            if model.canLaunchAtLogin {
                Toggle("Open at Login", isOn: Binding(
                    get: { model.launchesAtLogin },
                    set: { model.setLaunchesAtLogin($0) }
                ))
                .toggleStyle(.checkbox)
            }
            Spacer()
            Button(action: model.revealCache) {
                Text(model.cacheSize, format: .byteCount(style: .file))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .pointingHandOnHover()
            .help("Show the sound cache in Finder")
            Link("GitHub", destination: URL(string: "https://github.com/wotta/seseragi")!)
                .foregroundStyle(.secondary)
                .pointingHandOnHover()
                .help("Seseragi on GitHub: github.com/wotta/seseragi")
            Button("Quit") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
        .font(.caption)
        .controlSize(.small)
    }
}

// MARK: - Formatting

extension Sound {
    var formattedDuration: String {
        let total = Int(duration.rounded())
        let hours = total / 3600
        let minutes = total % 3600 / 60
        let seconds = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%d:%02d", minutes, seconds)
    }

    var sourceLabel: String {
        switch origin {
        case .file: "File"
        case .generated: recipe == nil ? "Built-in" : "Sound Studio"
        case .link, .video: sourceURL?.host()?.replacing(/^www\./, with: "") ?? "Web"
        }
    }

    var symbolName: String {
        switch origin {
        case .file: "music.note"
        case .generated: recipe == nil ? "waveform" : "slider.horizontal.3"
        case .link: "link"
        case .video: "play.rectangle"
        }
    }
}
