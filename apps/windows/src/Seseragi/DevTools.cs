#if DEBUG
using System.IO;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Seseragi.Audio;
using Seseragi.Core;

namespace Seseragi;

/// <summary>
/// Debug builds only. <c>--render &lt;folder&gt;</c> draws the real popup offscreen to PNGs and
/// <c>--self-test &lt;file&gt;</c> runs the audio pipeline without any output device. Point
/// <c>SESERAGI_DATA_DIR</c> at a scratch folder so neither touches your own library.
/// </summary>
static class DevTools
{
    public static async Task RenderAsync(string folder, AppModel model, FocusModel focus)
    {
        Directory.CreateDirectory(folder);
        // Let the first-run noise seeding finish.
        for (var i = 0; i < 100 && model.Rows.Count < 3; i++) await Task.Delay(100);

        var popup = new PopupWindow(model, focus) { Left = -10000, Top = -10000, ShowActivated = false };
        popup.Show();
        await Shot(popup, Path.Combine(folder, "sounds.png"));

        model.Select(model.Rows[0]);
        await Task.Delay(800);
        model.ErrorMessage = "Couldn't add “rain.webm”. A .webm file can't be played. Install ffmpeg (winget install Gyan.FFmpeg) so Seseragi can convert it.";
        await Shot(popup, Path.Combine(folder, "playing.png"));
        await model.Player.StopAsync(0.05);
        model.ErrorMessage = null;

        focus.AddTask("Write the release notes");
        focus.AddTask("Review the Windows port");
        focus.AddTask("Answer the forum thread");
        focus.Toggle(focus.Tasks[2]);
        focus.Pane = Pane.Focus;
        await Shot(popup, Path.Combine(folder, "focus.png"));

        focus.StartFocus();
        await Shot(popup, Path.Combine(folder, "focusing.png"));
        focus.Stop();

        foreach (var size in new[] { 16, 24, 32 })
        {
            foreach (var state in Enum.GetValues<IconRenderer.TrayState>())
            {
                using var bitmap = IconRenderer.TrayIcon(size, System.Drawing.Color.White, state, null);
                bitmap.Save(Path.Combine(folder, $"tray-{state}-{size}.png"));
            }
            using var timer = IconRenderer.TrayIcon(size, System.Drawing.Color.White, IconRenderer.TrayState.Idle, 24);
            timer.Save(Path.Combine(folder, $"tray-timer-{size}.png"));
        }
        using (var icon = IconRenderer.AppIcon(256)) icon.Save(Path.Combine(folder, "app-icon.png"));

        var countdown = new LockCountdownWindow(focus) { Left = -10000, Top = -10000 };
        countdown.Show();
        await Shot(countdown, Path.Combine(folder, "lock.png"));
        countdown.Close();
        popup.Close();
    }

    static async Task Shot(Window window, string path)
    {
        await Task.Delay(300);
        window.UpdateLayout();
        var element = (FrameworkElement)window.Content;
        var dpi = VisualTreeHelper.GetDpi(window);
        var bitmap = new RenderTargetBitmap(
            (int)Math.Ceiling(element.ActualWidth * dpi.DpiScaleX), (int)Math.Ceiling(element.ActualHeight * dpi.DpiScaleY),
            96 * dpi.DpiScaleX, 96 * dpi.DpiScaleY, PixelFormats.Pbgra32);
        var visual = new DrawingVisual();
        using (var context = visual.RenderOpen())
        {
            context.DrawRectangle((Brush)window.FindResource("Background"), null, new Rect(0, 0, element.ActualWidth, element.ActualHeight));
            context.DrawRectangle(new VisualBrush(element), null, new Rect(0, 0, element.ActualWidth, element.ActualHeight));
        }
        bitmap.Render(visual);
        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(bitmap));
        await using var file = File.Create(path);
        encoder.Save(file);
    }

    public static async Task<string> SelfTestAsync(string root)
    {
        var log = new List<string>();
        void Check(bool condition, string what)
        {
            log.Add($"{(condition ? "ok  " : "FAIL")} {what}");
            if (!condition) throw new Exception(what);
        }

        try
        {
            var store = new SoundStore(root);
            store.Prepare();
            var importer = new Importer(store, new ExternalTools(store.ToolsDirectory), new MediaFoundationProbe());
            var noise = await importer.GenerateNoiseAsync(NoiseColor.Pink, Guid.NewGuid());
            var path = Path.Combine(store.SoundsDirectory, noise.FileName);
            var probe = new MediaFoundationProbe().PlayableDuration(path);
            Check(probe is > 39.9 and < 40.1, $"Media Foundation reads the generated WAV ({probe:0.00} s)");

            var decoded = DecodedLoop.Decode(path);
            Check(decoded.Format.Channels == 2 && decoded.Format.SampleRate == 44_100, "decodes to 44.1 kHz stereo float");
            Check(Math.Abs(decoded.Frames / 44_100.0 - 39) < 0.01, $"the seam crossfade drops one second ({decoded.Frames / 44_100.0:0.000} s kept)");

            var loop = new MemoryLoop(decoded, startSeconds: 38.5);
            var fader = new FadeProvider(loop) { Volume = 0.5f };
            fader.SetGain(1);
            var buffer = new float[44_100 * 2];
            Check(fader.Read(buffer, 0, buffer.Length) == buffer.Length, "a memory loop always fills the buffer");
            Check(Math.Abs(loop.Position - 0.5) < 0.001, $"it wraps past the end ({loop.Position:0.000} s after one second from 38.5)");
            Check(buffer.Any(s => s != 0) && buffer.All(s => Math.Abs(s) <= 0.5f), "volume scales the samples");

            fader.SetGain(0);
            var fade = fader.FadeTo(1, 0.1);
            fader.Read(buffer, 0, buffer.Length);
            Check(fade.IsCompleted, "a fade completes as samples go through");

            using var stream = new StreamLoop(path, startSeconds: 39.5);
            var streamed = new float[44_100 * 2];
            Check(stream.Read(streamed, 0, streamed.Length) == streamed.Length, "a streamed loop fills the buffer across the end");
            Check(Math.Abs(stream.Position - 0.5) < 0.01, $"and starts over ({stream.Position:0.000} s)");

            // The real output, silent: the position only moves when the device pulls samples.
            var player = new LoopPlayer(System.Windows.Threading.Dispatcher.CurrentDispatcher) { Volume = 0 };
            await player.PlayAsync(path, position: 10);
            await Task.Delay(1500);
            var played = player.Position ?? 0;
            Check(player.State == PlayerState.Playing && played > 10.8 && played < 12.5,
                $"WASAPI plays it on the default device ({played:0.00} s after 1.5 s from 10; output error: {player.LastOutputError?.ToString() ?? "none"})");
            await player.PauseAsync();
            await Task.Delay(400);
            var paused = player.Position ?? 0;
            await Task.Delay(500);
            Check(Math.Abs((player.Position ?? 0) - paused) < 0.01, "pausing stops the clock");
            await player.ResumeAsync();
            await Task.Delay(500);
            Check((player.Position ?? 0) > paused + 0.2, "and resuming starts it again");
            await player.StopAsync(0.05);
            Check(player.State == PlayerState.Idle && player.Position is null, "stop goes back to idle");
            player.Dispose();

            File.WriteAllBytes(Path.Combine(root, "junk.m4a"), [1, 2, 3, 4]);
            Check(new MediaFoundationProbe().PlayableDuration(Path.Combine(root, "junk.m4a")) is null, "a broken file isn't playable");
            log.Add("PASSED");
        }
        catch (Exception error)
        {
            log.Add($"FAILED: {error}");
        }
        return string.Join(Environment.NewLine, log);
    }
}
#endif
