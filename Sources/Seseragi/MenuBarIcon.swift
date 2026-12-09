import AppKit

/// The logo mark (a small stream in an open ring, see `Support/Logo/icon.svg`) drawn as a menu bar
/// template image, so macOS tints it for light and dark menu bars like any other menu bar icon.
enum MenuBarIcon {
    static let idle = make(filled: false)
    /// While a sound plays: a solid disc with the stream cut out, like the `.fill` SF Symbols.
    static let playing = make(filled: true)

    /// The logo's currents in the SVG's 1024-unit space: start, height of the line, the length of
    /// each half wave, and how far it swings.
    private static let currents: [(x: CGFloat, y: CGFloat, halfWave: CGFloat, swing: CGFloat)] = [
        (356, 418, 104, 17), (320, 512, 128, 20), (372, 606, 104, 17),
    ]
    private static let halfWaves = 3
    /// The ring's opening, in degrees (0 = right, clockwise, as in the SVG).
    private static let gap: (from: CGFloat, to: CGFloat) = (-72, -28)

    private static func make(filled: Bool) -> NSImage {
        let size: CGFloat = 18
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            // Map the SVG's ring (radius 262 around 512, 1024 units) onto the 18 pt square.
            let lineWidth: CGFloat = 1.5
            let scale = (size / 2 - lineWidth / 2 - 0.2) / 262
            context.translateBy(x: size / 2, y: size / 2)
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -512, y: -512)
            context.setLineWidth(lineWidth / scale)
            context.setLineCap(.round)
            context.setStrokeColor(.black)
            context.setFillColor(.black)

            if filled {
                context.fillEllipse(in: CGRect(x: 512 - 262 - lineWidth / scale / 2, y: 512 - 262 - lineWidth / scale / 2,
                                               width: 524 + lineWidth / scale, height: 524 + lineWidth / scale))
                context.setBlendMode(.destinationOut)
            } else {
                context.addArc(center: CGPoint(x: 512, y: 512), radius: 262,
                               startAngle: gap.to * .pi / 180, endAngle: (gap.from + 360) * .pi / 180,
                               clockwise: false)
                context.strokePath()
            }

            for current in currents {
                var x = current.x
                context.move(to: CGPoint(x: x, y: current.y))
                for wave in 0..<halfWaves {
                    let direction: CGFloat = wave.isMultiple(of: 2) ? -1 : 1
                    context.addQuadCurve(
                        to: CGPoint(x: x + current.halfWave, y: current.y),
                        control: CGPoint(x: x + current.halfWave / 2, y: current.y + direction * current.swing * 2)
                    )
                    x += current.halfWave
                }
            }
            context.strokePath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Seseragi"
        return image
    }
}
