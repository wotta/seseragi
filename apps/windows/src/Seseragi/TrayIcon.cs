using System.Windows.Forms;
using Seseragi.Audio;
using Seseragi.Core;

namespace Seseragi;

/// <summary>The icon in the notification area. Left click opens the popup; right click has the essentials.</summary>
sealed class TrayIcon : IDisposable
{
    readonly NotifyIcon icon;
    readonly AppModel model;
    readonly FocusModel focus;
    readonly ToolStripMenuItem playItem;
    string? lastKey;

    public event Action<System.Drawing.Point>? Clicked;
    public event Action? QuitRequested;
    public event Action? OpenRequested;

    public TrayIcon(AppModel model, FocusModel focus)
    {
        this.model = model;
        this.focus = focus;
        playItem = new ToolStripMenuItem("Play", null, (_, _) => model.TogglePlayback());
        var menu = new ContextMenuStrip();
        menu.Items.Add(new ToolStripMenuItem("Open Seseragi", null, (_, _) => OpenRequested?.Invoke()) { Font = new System.Drawing.Font(menu.Font, System.Drawing.FontStyle.Bold) });
        menu.Items.Add(playItem);
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add(new ToolStripMenuItem("Quit Seseragi", null, (_, _) => QuitRequested?.Invoke()));
        menu.Opening += (_, _) =>
        {
            playItem.Text = model.IsPlaying ? "Pause" : "Play";
            playItem.Enabled = model.HasSounds;
        };

        icon = new NotifyIcon { ContextMenuStrip = menu, Visible = true, Text = "Seseragi" };
        icon.MouseUp += (_, e) =>
        {
            if (e.Button == MouseButtons.Left) Clicked?.Invoke(Cursor.Position);
        };

        model.Player.StateChanged += () => Refresh();
        model.Jobs.CollectionChanged += (_, _) => Refresh();
        focus.TimerChanged += () => Refresh();
        Refresh();
    }

    public void Refresh(bool force = false)
    {
        var state = model.IsImporting ? IconRenderer.TrayState.Importing
            : focus.StateKind == PomodoroStateKind.Paused ? IconRenderer.TrayState.Paused
            : model.IsPlaying ? IconRenderer.TrayState.Playing
            : IconRenderer.TrayState.Idle;
        // While the timer runs, the minutes left: rounded up, like the clock in the popup.
        int? minutes = state is IconRenderer.TrayState.Playing or IconRenderer.TrayState.Idle
            && focus.StateKind == PomodoroStateKind.Running && focus.Remaining is { } left
            ? (int)Math.Ceiling(left / 60) : null;
        var dark = Theme.TaskbarIsDark;

        var tooltip = string.Join("\n", new[]
        {
            "Seseragi",
            model.IsImporting ? $"Adding {model.Jobs.Count} sound{(model.Jobs.Count == 1 ? "" : "s")}…" : null,
            model.IsPlaying ? $"Looping {model.NowPlayingTitle}" : null,
            focus.TrayStatus,
        }.Where(line => line is not null));
        // Tooltips are limited to 127 characters.
        icon.Text = tooltip.Length > 127 ? tooltip[..126] + "…" : tooltip;

        var key = $"{state}|{minutes}|{dark}";
        if (key == lastKey && !force) return;
        lastKey = key;
        var size = SystemInformation.SmallIconSize.Width;
        using var bitmap = IconRenderer.TrayIcon(size, dark ? System.Drawing.Color.White : System.Drawing.Color.Black, state, minutes);
        var old = icon.Icon;
        icon.Icon = IconRenderer.ToIcon(bitmap);
        old?.Dispose();
    }

    public void Dispose()
    {
        icon.Visible = false;
        icon.Icon?.Dispose();
        icon.Dispose();
    }
}
