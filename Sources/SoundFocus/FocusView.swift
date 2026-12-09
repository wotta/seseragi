import SoundFocusKit
import SwiftUI

/// The pomodoro timer above its checklist.
struct FocusView: View {
    @Environment(FocusModel.self) private var focus
    @State private var showsSettings = false

    var body: some View {
        VStack(spacing: 0) {
            TimerHeader(showsSettings: $showsSettings)
                .padding(14)
            if showsSettings {
                FocusSettingsView()
                    .padding([.horizontal, .bottom], 14)
                    .transition(.opacity)
            }
            if let seconds = focus.lockCountdown {
                LockBanner(seconds: seconds)
                    .padding([.horizontal, .bottom], 12)
            }
            Divider()
            ChecklistView()
            AddTaskField()
                .padding(12)
        }
    }
}

// MARK: - Timer

private struct TimerHeader: View {
    @Binding var showsSettings: Bool
    @Environment(FocusModel.self) private var focus

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(focus.pomodoro.phase?.isBreak == true ? Color.green : Color.accentColor)
                SessionDots()
                Spacer(minLength: 0)
                Button {
                    withAnimation(.snappy(duration: 0.2)) { showsSettings.toggle() }
                } label: {
                    Image(systemName: showsSettings ? "gearshape.fill" : "gearshape")
                }
                .buttonStyle(.hoverIcon)
                .foregroundStyle(.secondary)
                .padding(-4) // The highlight may spill over; the icon stays aligned with the controls below.
                .help("Timer settings")
            }

            HStack(spacing: 8) {
                Text(time)
                    .font(.system(size: 40, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(focus.remaining == nil ? .secondary : .primary)
                Spacer(minLength: 0)
                TimerControls()
            }

            Text(hint)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var title: String {
        switch focus.pomodoro.state {
        case .idle: "Focus"
        case .running(.focus, _): "Focusing"
        case .running(.shortBreak, _): "Short break"
        case .running(.longBreak, _): "Long break"
        case .paused: "Paused"
        case .breakOver: "Welcome back"
        }
    }

    /// The countdown, or the length of the next focus session when nothing runs.
    private var time: String {
        FocusModel.clock(focus.remaining ?? focus.settings.duration(of: .focus))
    }

    private var hint: String {
        let open = focus.openTaskCount
        let items = open == 1 ? "1 item" : "\(open) items"
        switch focus.pomodoro.state {
        case .idle:
            return open == 0 ? "Add what you'll work on below, then start." : "\(items) on the list."
        case .running(.focus, _), .paused(.focus, _):
            return open == 0 ? "All done. Add more, or take your break early." : "\(items) to go."
        case .running, .paused:
            return "Step away for a bit. The list waits for you."
        case .breakOver:
            return open == 0 ? "Everything's ticked off. Add what's next." : "Pick up where you left off: \(items) to go."
        }
    }
}

private struct SessionDots: View {
    @Environment(FocusModel.self) private var focus

    var body: some View {
        let total = focus.settings.sessionsPerRound
        let done = min(focus.pomodoro.completedSessions, total)
        HStack(spacing: 4) {
            ForEach(0..<total, id: \.self) { index in
                Circle()
                    .fill(index < done ? Color.accentColor : Color.primary.opacity(0.15))
                    .frame(width: 6, height: 6)
            }
        }
        .help("\(done) of \(total) sessions before the long break")
        .accessibilityElement()
        .accessibilityLabel("\(done) of \(total) sessions done")
    }
}

private struct TimerControls: View {
    @Environment(FocusModel.self) private var focus

    var body: some View {
        HStack(spacing: 6) {
            switch focus.pomodoro.state {
            case .idle:
                primary("Start Focus")
            case .running(.focus, _):
                RoundButton(symbol: "pause.fill", help: "Pause", action: focus.togglePause)
                RoundButton(symbol: "forward.end.fill", help: "Done early: take the break now", action: focus.skipToBreak)
                stopButton
            case .paused:
                RoundButton(symbol: "play.fill", help: "Resume", action: focus.togglePause)
                stopButton
            case .running:
                primary("Back to Focus")
                stopButton
            case .breakOver:
                primary("Resume Focus")
                stopButton
            }
        }
    }

    private func primary(_ title: String) -> some View {
        Button(title, action: focus.startFocus)
            .buttonStyle(.borderedProminent)
            .disabled(!focus.canStartFocus)
            .help(focus.canStartFocus
                ? "Focus for \(focus.settings.focusMinutes) minutes"
                : "Add something to the checklist first")
    }

    private var stopButton: some View {
        RoundButton(symbol: "stop.fill", help: "End this round", action: focus.stop)
    }
}

private struct RoundButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 30, height: 30)
        }
        .buttonStyle(.hoverCircle)
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct LockBanner: View {
    let seconds: Int
    @Environment(FocusModel.self) private var focus

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.fill")
                .foregroundStyle(Color.accentColor)
            Text("Locking in \(seconds) s")
                .monospacedDigit()
            Spacer(minLength: 0)
            Button("Don't Lock", action: focus.cancelLock)
            Button("Lock Now", action: focus.lockNow)
                .buttonStyle(.borderedProminent)
        }
        .font(.caption)
        .controlSize(.small)
        .padding(10)
        .background(Color.accentColor.opacity(0.12), in: .rect(cornerRadius: 10))
    }
}

// MARK: - Settings

private struct FocusSettingsView: View {
    @Environment(FocusModel.self) private var focus

    var body: some View {
        @Bindable var focus = focus
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                numberRow("Focus", value: $focus.settings.focusMinutes, in: 1...180, unit: "min")
                numberRow("Short break", value: $focus.settings.shortBreakMinutes, in: 1...60, unit: "min")
                numberRow("Long break", value: $focus.settings.longBreakMinutes, in: 1...120, unit: "min")
                numberRow("Long break after", value: $focus.settings.sessionsPerRound, in: 1...12, unit: "sessions")
                GridRow {
                    Text("Lock at break")
                    Picker("Lock at break", selection: $focus.settings.lockDelay) {
                        Text("Off").tag(PomodoroSettings.LockDelay.off)
                        Text("After 5 s countdown").tag(PomodoroSettings.LockDelay.fiveSeconds)
                        Text("After 10 s countdown").tag(PomodoroSettings.LockDelay.tenSeconds)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                GridRow {
                    Text("Chime")
                    Picker("Chime", selection: $focus.settings.chime) {
                        ForEach(FocusModel.chimes, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            Toggle("Pause sounds during breaks", isOn: $focus.settings.pausesSoundDuringBreaks)
                .toggleStyle(.checkbox)
            if focus.pomodoro.phase != nil {
                Text("New lengths apply from the next session.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .controlSize(.small)
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 10))
        .onChange(of: focus.settings.chime) { focus.playChime() }
    }

    private func numberRow(_ label: String, value: Binding<Int>, in range: ClosedRange<Int>, unit: String) -> some View {
        GridRow {
            Text(label)
            HStack(spacing: 6) {
                NumberField(label: label, value: value, range: range)
                Text(unit)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// A small whole-number field. Valid numbers apply while you type, so closing the popover mid-edit
/// keeps them. Return or clicking away snaps an out-of-range number to the nearest allowed one and
/// puts back the old value after anything that isn't a number.
private struct NumberField: View {
    let label: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(label, text: $text)
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .frame(width: 44)
            .focused($isFocused)
            .onSubmit(commit)
            .onAppear { text = String(value) }
            .onChange(of: text) {
                if let number = Int(text.trimmingCharacters(in: .whitespaces)), range.contains(number) {
                    value = number
                }
            }
            .onChange(of: isFocused) { _, focused in
                if !focused { commit() }
            }
            .help("\(range.lowerBound)–\(range.upperBound)")
    }

    private func commit() {
        if let number = Int(text.trimmingCharacters(in: .whitespaces)) {
            value = min(max(number, range.lowerBound), range.upperBound)
        }
        text = String(value)
    }
}

// MARK: - Checklist

private struct ChecklistView: View {
    @Environment(FocusModel.self) private var focus

    private static let rowHeight: CGFloat = 28
    private static let rowSpacing: CGFloat = 2
    private static let maxHeight: CGFloat = 220

    var body: some View {
        if !focus.tasks.isEmpty {
            ScrollView {
                LazyVStack(spacing: Self.rowSpacing) {
                    ForEach(focus.tasks) { TaskRow(task: $0) }
                }
                .padding(6)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: listHeight)
        }
    }

    private var listHeight: CGFloat {
        let rows = CGFloat(focus.tasks.count)
        return min(rows * (Self.rowHeight + Self.rowSpacing) + 12, Self.maxHeight)
    }
}

private struct TaskRow: View {
    let task: FocusTask
    @Environment(FocusModel.self) private var focus
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 15))
                .foregroundStyle(task.isDone ? Color.accentColor : Color.secondary)
                .contentTransition(.symbolEffect(.replace))
            Text(task.title)
                .strikethrough(task.isDone)
                .foregroundStyle(task.isDone ? .secondary : .primary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            if isHovering {
                Button {
                    focus.remove(task)
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.hoverIcon)
                .foregroundStyle(.secondary)
                .help("Remove")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(isHovering ? Color.primary.opacity(0.06) : .clear, in: .rect(cornerRadius: 6))
        .contentShape(.rect)
        .onTapGesture { focus.toggle(task) }
        .onHover { isHovering = $0 }
        .pointingHandOnHover()
        .contextMenu {
            Button(task.isDone ? "Mark as Not Done" : "Mark as Done") { focus.toggle(task) }
            Divider()
            Button("Remove", role: .destructive) { focus.remove(task) }
        }
        .help(task.title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(task.title)
        .accessibilityValue(task.isDone ? "Done" : "Not done")
        .accessibilityAddTraits(.isToggle)
        .accessibilityAction { focus.toggle(task) }
    }
}

private struct AddTaskField: View {
    @Environment(FocusModel.self) private var focus
    @State private var text = ""
    @FocusState private var isFocused: Bool

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        HStack(spacing: 6) {
            TextField(focus.tasks.isEmpty ? "What will you work on?" : "Add an item", text: $text)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit(add)
            Button(action: add) {
                Image(systemName: "plus.circle.fill")
            }
            .buttonStyle(.hoverIcon)
            .foregroundStyle(Color.accentColor)
            .disabled(isEmpty)
            .help("Add to the checklist")
        }
    }

    private func add() {
        focus.addTask(text)
        text = ""
        isFocused = true // Keep typing: lists are usually entered in one go.
    }
}
