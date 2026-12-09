namespace Seseragi.Core;

/// <summary>
/// Dragging a row through a list of equal-height rows: where it lands, and how far each row is drawn
/// from its place meanwhile. The dragged row follows the pointer; the rows it passes slide one place up
/// or down to open a gap where it would land.
/// </summary>
public readonly record struct RowReorder(int From, int Count, double Pitch, double Translation = 0)
{
    /// <summary>The index the dragged row takes when dropped now.</summary>
    public int Target => Count <= 0 || Pitch <= 0
        ? From
        : Math.Clamp(From + (int)Math.Round(Translation / Pitch, MidpointRounding.AwayFromZero), 0, Count - 1);

    /// <summary>Vertical offset to draw the row at <paramref name="index"/> with.</summary>
    public double OffsetOfRow(int index)
    {
        if (index == From) return Translation;
        var to = Target;
        if (From < to && index > From && index <= to) return -Pitch;
        if (to < From && index >= to && index < From) return Pitch;
        return 0;
    }
}
