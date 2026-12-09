using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;

namespace Seseragi;

/// <summary>
/// A small floating window at the top of the screen you're on, above everything. It never takes the
/// keyboard focus, so it doesn't swallow what you're typing elsewhere.
/// </summary>
public partial class LockCountdownWindow : Window
{
    readonly FocusModel focus;

    public LockCountdownWindow(FocusModel focus)
    {
        this.focus = focus;
        InitializeComponent();
        focus.PropertyChanged += OnFocusChanged;
        Closed += (_, _) => focus.PropertyChanged -= OnFocusChanged;
        Redraw();
    }

    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);
        var handle = new WindowInteropHelper(this).Handle;
        const int GWL_EXSTYLE = -20, WS_EX_NOACTIVATE = 0x08000000, WS_EX_TOOLWINDOW = 0x80;
        SetWindowLong(handle, GWL_EXSTYLE, GetWindowLong(handle, GWL_EXSTYLE) | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW);
        var round = 2;
        DwmSetWindowAttribute(handle, 33, ref round, sizeof(int));

        UpdateLayout();
        var screen = System.Windows.Forms.Screen.FromPoint(System.Windows.Forms.Cursor.Position).WorkingArea;
        var dpi = VisualTreeHelper.GetDpi(this);
        var width = (int)(ActualWidth * dpi.DpiScaleX);
        SetWindowPos(handle, IntPtr.Zero, screen.Left + (screen.Width - width) / 2, screen.Top + 12, 0, 0, 0x0001 | 0x0004 | 0x0010);
    }

    void OnFocusChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName is nameof(FocusModel.LockCountdown)) Redraw();
    }

    void Redraw()
    {
        var left = focus.LockCountdown ?? 0;
        Seconds.Text = left.ToString();
        Ring.Data = Arc(focus.LockProgress);
    }

    /// <summary>The countdown ring: a clockwise arc from twelve o'clock covering <paramref name="fraction"/> of the circle.</summary>
    static Geometry Arc(double fraction)
    {
        const double size = 48, radius = 22;
        var center = new Point(size / 2, size / 2);
        if (fraction <= 0) return Geometry.Empty;
        if (fraction >= 1) return new EllipseGeometry(center, radius, radius);
        var angle = fraction * 2 * Math.PI;
        var start = new Point(center.X, center.Y - radius);
        var end = new Point(center.X + radius * Math.Sin(angle), center.Y - radius * Math.Cos(angle));
        var figure = new PathFigure { StartPoint = start, IsClosed = false };
        figure.Segments.Add(new ArcSegment(end, new Size(radius, radius), 0, fraction > 0.5, SweepDirection.Clockwise, true));
        return new PathGeometry([figure]);
    }

    void LockNow_Click(object sender, RoutedEventArgs e) => focus.LockNow();
    void Cancel_Click(object sender, RoutedEventArgs e) => focus.CancelLock();

    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr hWnd, int index);
    [DllImport("user32.dll")] static extern int SetWindowLong(IntPtr hWnd, int index, int value);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr hWnd, IntPtr insertAfter, int x, int y, int cx, int cy, uint flags);
    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);
}
