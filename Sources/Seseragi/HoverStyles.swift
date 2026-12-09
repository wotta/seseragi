import AppKit
import SwiftUI

extension View {
    /// The pointing hand over something clickable that has no button chrome of its own.
    @ViewBuilder
    func pointingHandOnHover(_ isActive: Bool = true) -> some View {
        if #available(macOS 15, *) {
            pointerStyle(isActive ? .link : nil)
        } else {
            modifier(LegacyPointingHand(isActive: isActive))
        }
    }
}

/// macOS 14 has no `pointerStyle`: set the cursor by hand.
private struct LegacyPointingHand: ViewModifier {
    let isActive: Bool
    @State private var isHovering = false

    func body(content: Content) -> some View {
        content
            .onContinuousHover { phase in
                switch phase {
                case .active:
                    isHovering = true
                    if isActive { NSCursor.pointingHand.set() }
                case .ended:
                    isHovering = false
                    NSCursor.arrow.set()
                }
            }
            .onDisappear {
                // A row removed from under the pointer never gets its hover-ended.
                if isHovering { NSCursor.arrow.set() }
            }
    }
}

/// Borderless buttons: a soft highlight and the pointing hand under the pointer, since nothing
/// else tells you they're clickable.
struct HoverButtonStyle: ButtonStyle {
    var shape = AnyShape(RoundedRectangle(cornerRadius: 6))
    /// Background opacity when not hovered: 0 for bare icons, a little for round buttons.
    var resting: Double = 0
    var padding: CGFloat = 4

    func makeBody(configuration: Configuration) -> some View {
        HoverButton(configuration: configuration, style: self)
    }

    private struct HoverButton: View {
        let configuration: Configuration
        let style: HoverButtonStyle
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .padding(style.padding)
                .background(style.shape.fill(Color.primary.opacity(fill)))
                .contentShape(style.shape)
                .opacity(isEnabled ? 1 : 0.4)
                .onHover { isHovering = $0 }
                .pointingHandOnHover(isEnabled)
                .animation(.easeOut(duration: 0.12), value: isHovering)
        }

        private var fill: Double {
            guard isEnabled else { return style.resting }
            if configuration.isPressed { return style.resting + 0.14 }
            return isHovering ? style.resting + 0.07 : style.resting
        }
    }
}

extension ButtonStyle where Self == HoverButtonStyle {
    /// For small icon buttons such as ⚙, × and +.
    static var hoverIcon: HoverButtonStyle { HoverButtonStyle() }

    /// For the round timer controls, which show a faint circle even at rest.
    static var hoverCircle: HoverButtonStyle {
        HoverButtonStyle(shape: AnyShape(Circle()), resting: 0.08, padding: 0)
    }
}
