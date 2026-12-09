import Foundation

/// Dragging a row through a list of equal-height rows: where it lands, and how far each row is
/// drawn from its place meanwhile. The dragged row follows the pointer; the rows it passes slide
/// one place up or down to open a gap where it would land.
public struct RowReorder: Equatable, Sendable {
    /// Index of the dragged row.
    public let from: Int
    public let count: Int
    /// Row height plus spacing.
    public let pitch: Double
    /// How far the pointer has moved down since the drag started (negative: up).
    public var translation: Double

    public init(from: Int, count: Int, pitch: Double, translation: Double = 0) {
        self.from = from
        self.count = count
        self.pitch = pitch
        self.translation = translation
    }

    /// The index the dragged row takes when dropped now.
    public var target: Int {
        guard count > 0, pitch > 0 else { return from }
        return min(max(from + Int((translation / pitch).rounded()), 0), count - 1)
    }

    /// Vertical offset to draw the row at `index` with.
    public func offset(ofRowAt index: Int) -> Double {
        if index == from { return translation }
        let to = target
        if from < to, index > from, index <= to { return -pitch }
        if to < from, index >= to, index < from { return pitch }
        return 0
    }
}
