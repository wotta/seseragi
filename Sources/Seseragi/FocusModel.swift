import AppKit
import Observation
import SeseragiKit
import SwiftUI

/// The pomodoro timer and its checklist. Both are saved on every change, so you can walk away
/// (lock screen, sleep, quit) and resume with whatever you hadn't ticked off yet. The checklist
/// lives in a file that `seseragi todo` edits too; the app reloads it when told to.
@MainActor
@Observable
final class FocusModel {
    enum Pane: Hashable {
        case sounds, focus
    }

    private enum DefaultsKey {
        static let pomodoro = "pomodoro"
        static let settings = "pomodoroSettings"
        /// Where builds before `seseragi todo` kept the checklist.
        static let legacyTasks = "focusTasks"
    }

    private static let screenUnlocked = Notification.Name("com.apple.screenIsUnlocked")

    /// A phase that ended longer ago than this ended while the Mac slept or Seseragi wasn't
    /// running. Catch up quietly then: no chime, and certainly no lock right as you come back.
    private static let liveWindow: TimeInterval = 30

    /// The system alert sounds, for the chime picker.
    static let chimes: [String] = {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: URL(filePath: "/System/Library/Sounds"),
            includingPropertiesForKeys: nil
        )) ?? []
        let names = files.map { $0.deletingPathExtension().lastPathComponent }.sorted()
        return names.isEmpty ? ["Glass"] : names
    }()

    private(set) var pomodoro: Pomodoro
    private(set) var tasks: [FocusTask]
    var settings: PomodoroSettings {
        didSet { Self.save(settings, as: DefaultsKey.settings) }
    }
    /// Seconds left before the screen locks, while that countdown runs.
    private(set) var lockCountdown: Int?
    /// Which half of the popover shows. Breaks switch it to the timer, so that's what you find when you're back.
    var pane: Pane
    /// Moves on once a second while a phase runs. The countdowns read the time through this.
    private(set) var now = FocusModel.currentTime()
    /// Where the timer reads the time. Only the demo recorder swaps it, to run the timer on frame time.
    static var currentTime: () -> Date = { .now }

    @ObservationIgnored private let sounds: AppModel
    @ObservationIgnored private let taskStore: FocusTaskStore
    @ObservationIgnored private let lockPanel = LockCountdownPanel()
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var lockTask: Task<Void, Never>?
    @ObservationIgnored private var appBeforeLock: NSRunningApplication?
    @ObservationIgnored private var observers: [DistributedObserver] = []

    init(sounds: AppModel) {
        self.sounds = sounds
        let taskStore = (try? FocusTaskStore.standard())
            ?? FocusTaskStore(url: URL.temporaryDirectory.appending(path: "Seseragi/focus-tasks.json"))
        let tasks = Self.loadTasks(from: taskStore)
        let pomodoro: Pomodoro = Self.load(DefaultsKey.pomodoro) ?? Pomodoro()
        self.taskStore = taskStore
        self.pomodoro = pomodoro
        self.tasks = tasks
        settings = Self.load(DefaultsKey.settings) ?? PomodoroSettings()
        pane = pomodoro.state != .idle || tasks.contains { !$0.isDone } ? .focus : .sounds
        observers = [
            DistributedObserver(FocusTaskStore.didChangeNotification) { [weak self] in self?.reloadTasks() },
            DistributedObserver(Self.screenUnlocked) { [weak self] in self?.screenUnlocked() },
        ]
        startTicking()
    }

    var openTaskCount: Int { tasks.count(where: { !$0.isDone }) }

    /// Focus needs something to work on.
    var canStartFocus: Bool { openTaskCount > 0 }

    var remaining: TimeInterval? { pomodoro.remaining(at: now) }

    /// Shown next to the menu bar icon while a phase runs or is paused.
    var menuBarTime: String? { remaining.map(Self.clock) }

    /// Replaces the app's menu bar icon during breaks and while the timer is paused.
    var menuBarSymbol: String? {
        switch pomodoro.state {
        case .paused: "pause.circle"
        case .running(let phase, _) where phase.isBreak: "cup.and.saucer"
        default: nil
        }
    }

    /// "4:59", rounded up: it shows 0:01 for the last second, never 0:00 while time is left.
    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.up))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    // MARK: Checklist

    func addTask(_ title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        editTasks { $0.append(FocusTask(title: title)) }
    }

    func toggle(_ task: FocusTask) {
        editTasks { tasks in
            if let index = tasks.firstIndex(where: { $0.id == task.id }) {
                tasks[index].isDone.toggle()
            }
        }
    }

    func remove(_ task: FocusTask) {
        editTasks { tasks in tasks.removeAll { $0.id == task.id } }
    }

    func move(_ task: FocusTask, to index: Int) {
        editTasks { $0.moveTask(id: task.id, to: index) }
    }

    func moveToTop(_ task: FocusTask) {
        editTasks { $0.moveTask(id: task.id, to: 0) }
    }

    func moveToBottom(_ task: FocusTask) {
        editTasks { $0.moveTask(id: task.id, to: .max) }
    }

    /// Every edit is made to the file, under its lock, so edits from `seseragi todo` aren't lost.
    private func editTasks(_ change: (inout [FocusTask]) -> Void) {
        do {
            tasks = try taskStore.update { tasks in
                change(&tasks)
                return tasks
            }
        } catch {
            sounds.errorMessage = "Couldn't save the checklist. \(error.localizedDescription)"
        }
    }

    private func reloadTasks() {
        do {
            tasks = try taskStore.load()
        } catch {
            sounds.errorMessage = "Couldn't read the checklist. \(error.localizedDescription)"
        }
    }

    /// Reads the checklist, first moving it out of UserDefaults, where earlier builds kept it.
    private static func loadTasks(from store: FocusTaskStore) -> [FocusTask] {
        if !store.exists, let legacy: [FocusTask] = load(DefaultsKey.legacyTasks) {
            try? store.update { $0 = legacy }
            if store.exists {
                UserDefaults.standard.removeObject(forKey: DefaultsKey.legacyTasks)
            }
        }
        return (try? store.load()) ?? []
    }

    // MARK: Timer

    /// Starts focus with what's left on the list. Ticked-off items go now: they belonged to earlier sessions.
    func startFocus() {
        guard canStartFocus else { return }
        editTasks { $0.removeAll(where: \.isDone) }
        cancelLock()
        pomodoro.startFocus(at: Self.currentTime(), settings: settings)
        savePomodoro()
        sounds.endBreak(resumingPlayback: true)
        startTicking()
    }

    func togglePause() {
        switch pomodoro.state {
        case .running:
            pomodoro.pause(at: Self.currentTime())
            ticker?.cancel()
        case .paused:
            pomodoro.resume(at: Self.currentTime())
            startTicking()
        case .idle, .breakOver:
            return
        }
        savePomodoro()
    }

    /// Done early: take the break now.
    func skipToBreak() {
        now = Self.currentTime()
        let events = pomodoro.skipToBreak(at: now, settings: settings)
        savePomodoro()
        handle(events)
        startTicking()
    }

    func stop() {
        pomodoro.stop()
        savePomodoro()
        cancelLock()
        ticker?.cancel()
        sounds.endBreak(resumingPlayback: false)
    }

    func playChime() {
        NSSound(named: settings.chime)?.play()
    }

    // MARK: Locking

    func lockNow() {
        cancelLock()
        let front = NSWorkspace.shared.frontmostApplication
        appBeforeLock = front == .current ? nil : front
        ScreenLock.lock()
    }

    /// Locking makes Finder the front app (seen in the logs on macOS 26), and unlocking leaves you
    /// there. Switch back to the app you were working in.
    private func screenUnlocked() {
        guard let app = appBeforeLock else { return }
        appBeforeLock = nil
        Task {
            // Let the system finish restoring its own choice first, or it wins.
            try? await Task.sleep(for: .milliseconds(400))
            guard !app.isTerminated, !app.isActive, let url = app.bundleURL else { return }
            // Through Launch Services: a background app can't simply activate another one.
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        }
    }

    func cancelLock() {
        lockTask?.cancel()
        lockTask = nil
        lockCountdown = nil
        lockPanel.close()
    }

    private func startLockCountdown() {
        let seconds = settings.lockDelay.rawValue
        guard seconds > 0 else { return }
        cancelLock()
        lockCountdown = seconds
        // A floating panel, because the popover is most likely closed while you work.
        lockPanel.show(LockCountdownView().environment(self))
        lockTask = Task { [weak self] in
            for left in stride(from: seconds - 1, through: 0, by: -1) {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                self?.lockCountdown = left
            }
            self?.lockNow()
        }
    }

    // MARK: Ticking

    private func startTicking() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while let delay = self?.tick() {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
            }
        }
    }

    /// Catches the round up with the clock. Returns when to tick next, or nil when nothing counts down.
    private func tick() -> TimeInterval? {
        now = Self.currentTime()
        let events = pomodoro.advance(to: now, settings: settings)
        if !events.isEmpty {
            savePomodoro()
            handle(events)
        }
        guard case .running(_, let end) = pomodoro.state else { return nil }
        // Wake just after the shown second changes, so the countdown never skips or lingers on a number.
        let left = end.timeIntervalSince(now)
        let fraction = left - left.rounded(.down)
        return (fraction < 0.01 ? 1 : fraction) + 0.01
    }

    private func handle(_ events: [Pomodoro.Event]) {
        guard let latest = events.last else { return }
        pane = .focus
        if settings.pausesSoundDuringBreaks, events.contains(where: \.startsBreak) {
            sounds.pauseForBreak()
        }
        guard now.timeIntervalSince(latest.date) < Self.liveWindow else { return }
        playChime()
        if latest.startsBreak {
            startLockCountdown()
        } else {
            cancelLock()
        }
    }

    // MARK: Persistence

    private func savePomodoro() {
        Self.save(pomodoro, as: DefaultsKey.pomodoro)
    }

    private static func load<Value: Decodable>(_ key: String) -> Value? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    private static func save(_ value: some Encodable, as key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }
}

/// Listens for a notification posted by another process: `seseragi todo`, or the system's
/// screen unlock. Delivered immediately, so it also arrives while Seseragi is in the background.
@MainActor
private final class DistributedObserver: NSObject {
    private let action: () -> Void

    init(_ name: Notification.Name, action: @escaping () -> Void) {
        self.action = action
        super.init()
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(receive), name: name, object: nil, suspensionBehavior: .deliverImmediately
        )
    }

    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
    }

    @objc private func receive(_ notification: Notification) {
        action()
    }
}
