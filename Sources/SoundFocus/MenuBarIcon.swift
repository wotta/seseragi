import AppKit

/// The logo mark (a waveform in a ring, see `Support/Logo/icon.svg`) drawn as a menu bar template
/// image, so macOS tints it for light and dark menu bars like any other menu bar icon.
enum MenuBarIcon {
    static let idle = make(filled: false)
    /// While a sound plays: a solid disc with the waveform cut out, like the `.fill` SF Symbols.
    static let playing = make(filled: true)

    /// The logo's bars as (offset from the centre, height), in the SVG's 1024-unit space.
    private static let bars: [(x: CGFloat, height: CGFloat)] = [
        (-164, 150), (-82, 280), (0, 370), (82, 240), (164, 140),
    ]

    private static func make(filled: Bool) -> NSImage {
        let size: CGFloat = 18
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let ringWidth: CGFloat = 1.4
            let radius = size / 2 - ringWidth / 2 - 0.3
            // The SVG's ring has radius 258; scale its bars by the same factor.
            let scale = (radius - ringWidth / 2) / 258 * 1.04
            let barWidth: CGFloat = 1.7

            let ring = NSBezierPath(ovalIn: CGRect(x: center.x - radius, y: center.y - radius,
                                                   width: radius * 2, height: radius * 2))
            NSColor.black.set()
            if filled {
                ring.fill()
                NSGraphicsContext.current?.compositingOperation = .destinationOut
            } else {
                ring.lineWidth = ringWidth
                ring.stroke()
            }
            for bar in bars {
                let height = bar.height * scale
                let barRect = CGRect(x: center.x + bar.x * scale - barWidth / 2, y: center.y - height / 2,
                                     width: barWidth, height: height)
                NSBezierPath(roundedRect: barRect, xRadius: barWidth / 2, yRadius: barWidth / 2).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "SoundFocus"
        return image
    }
}
