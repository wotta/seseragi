import AppKit
import SwiftUI

/// A small floating panel at the top of the screen you're on, above full-screen apps too.
/// It never takes keyboard focus, so it doesn't swallow what you're typing elsewhere.
@MainActor
final class LockCountdownPanel {
    private var panel: NSPanel?

    func show(_ content: some View) {
        close()
        let hostingView = FirstClickHostingView(rootView: content)
        let size = hostingView.fittingSize
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.contentView = hostingView
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false

        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main {
            let area = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: area.midX - size.width / 2, y: area.maxY - size.height - 12))
        }
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func close() {
        panel?.orderOut(nil)
        panel = nil
    }
}

/// The panel never becomes key, so without this the first click on a button would be swallowed.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct LockCountdownView: View {
    @Environment(FocusModel.self) private var focus

    private var secondsLeft: Int { focus.lockCountdown ?? 0 }

    private var progress: Double {
        let total = focus.settings.lockDelay.rawValue
        return total > 0 ? Double(secondsLeft) / Double(total) : 0
    }

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.12), lineWidth: 4)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 1), value: progress)
                Text("\(secondsLeft)")
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.default, value: secondsLeft)
            }
            .frame(width: 48, height: 48)

            VStack(alignment: .leading, spacing: 2) {
                Text("Time for a break")
                    .font(.headline)
                Text("Your Mac locks when the countdown ends.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .fixedSize()

            Spacer(minLength: 12)

            VStack(spacing: 6) {
                Button("Lock Now", action: focus.lockNow)
                    .buttonStyle(.borderedProminent)
                Button("Don't Lock", action: focus.cancelLock)
            }
            .controlSize(.small)
            .fixedSize()
        }
        .padding(16)
        .frame(width: 400)
        .background(.regularMaterial, in: .rect(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.primary.opacity(0.08)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Locking in \(secondsLeft) seconds")
    }
}
