using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Drawing.Text;
using System.IO;
using System.Runtime.InteropServices;

namespace Seseragi;

/// <summary>
/// Draws the logo (a small stream in an open ring, see <c>Support/Logo/icon.svg</c>) with GDI+: the full-color
/// app icon, and the one-color tray icon in its states.
/// </summary>
static class IconRenderer
{
    /// <summary>The logo's currents in the SVG's 1024-unit space: start, height, half-wave length, swing.</summary>
    static readonly (float X, float Y, float HalfWave, float Swing)[] Currents =
    [
        (356, 418, 104, 17), (320, 512, 128, 20), (372, 606, 104, 17),
    ];

    const int HalfWaves = 3;
    const float RingRadius = 262;
    /// <summary>The ring's opening, in degrees (0 = right, clockwise, as in the SVG).</summary>
    const float GapFrom = -72, GapTo = -28;

    static readonly Color Charcoal = ColorTranslator.FromHtml("#403c3e");
    static readonly Color Blush = ColorTranslator.FromHtml("#FAF1F7");
    static readonly Color Sky = ColorTranslator.FromHtml("#E0F5FF");
    static readonly Color Magenta = ColorTranslator.FromHtml("#E11486");

    public static Bitmap AppIcon(int size)
    {
        var bitmap = new Bitmap(size, size, PixelFormat.Format32bppArgb);
        using var g = Prepare(bitmap);
        // The SVG's tile runs from 100 to 924; it fills the whole icon here.
        var scale = size / 824f;
        g.ScaleTransform(scale, scale);
        g.TranslateTransform(-100, -100);
        using (var tile = RoundedRect(new RectangleF(100, 100, 824, 824), 185))
        using (var fill = new SolidBrush(Charcoal))
        {
            g.FillPath(fill, tile);
        }
        using (var ring = new Pen(Blush, 36) { StartCap = LineCap.Round, EndCap = LineCap.Round })
        {
            g.DrawArc(ring, 512 - RingRadius, 512 - RingRadius, RingRadius * 2, RingRadius * 2, GapTo, 360 - (GapTo - GapFrom));
        }
        var colors = new[] { Sky, Magenta, Sky };
        for (var i = 0; i < Currents.Length; i++)
        {
            using var pen = new Pen(colors[i], 40) { StartCap = LineCap.Round, EndCap = LineCap.Round };
            using var path = Current(Currents[i]);
            g.DrawPath(pen, path);
        }
        return bitmap;
    }

    public enum TrayState
    {
        Idle, Playing, Importing, Paused,
    }

    /// <summary>
    /// The tray icon: the logo in one color, filled while a sound plays; a download arrow while importing;
    /// pause bars while the timer is paused; or the minutes left while it runs.
    /// </summary>
    public static Bitmap TrayIcon(int size, Color color, TrayState state, int? minutesLeft)
    {
        var bitmap = new Bitmap(size, size, PixelFormat.Format32bppArgb);
        using var g = Prepare(bitmap);
        var unit = size / 16f;

        if (state == TrayState.Importing)
        {
            using var pen = new Pen(color, 1.5f * unit) { StartCap = LineCap.Round, EndCap = LineCap.Round, LineJoin = LineJoin.Round };
            g.DrawEllipse(pen, 1 * unit, 1 * unit, 14 * unit, 14 * unit);
            g.DrawLine(pen, 8 * unit, 4.5f * unit, 8 * unit, 11 * unit);
            g.DrawLines(pen, new[] { new PointF(5 * unit, 8.5f * unit), new PointF(8 * unit, 11.5f * unit), new PointF(11 * unit, 8.5f * unit) });
            return bitmap;
        }
        if (state == TrayState.Paused)
        {
            using var brush = new SolidBrush(color);
            using var pen = new Pen(color, 1.5f * unit);
            g.DrawEllipse(pen, 1 * unit, 1 * unit, 14 * unit, 14 * unit);
            g.FillRectangle(brush, 5.5f * unit, 4.5f * unit, 1.8f * unit, 7 * unit);
            g.FillRectangle(brush, 8.7f * unit, 4.5f * unit, 1.8f * unit, 7 * unit);
            return bitmap;
        }
        if (minutesLeft is { } minutes)
        {
            var text = Math.Clamp(minutes, 0, 999).ToString();
            var fontSize = (text.Length >= 3 ? 7.5f : 10f) * unit;
            using var font = new Font("Segoe UI", fontSize, FontStyle.Bold, GraphicsUnit.Pixel);
            using var brush = new SolidBrush(color);
            using var format = new StringFormat { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center };
            g.TextRenderingHint = TextRenderingHint.AntiAliasGridFit;
            g.DrawString(text, font, brush, new RectangleF(-2, 0, size + 4, size + unit), format);
            return bitmap;
        }

        // Map the SVG's ring (radius 262 around 512) onto the square, leaving room for the line.
        var lineWidth = 1.5f * unit;
        var scale = (size / 2f - lineWidth / 2 - 0.2f) / RingRadius;
        void MapLogo(Graphics graphics)
        {
            graphics.TranslateTransform(size / 2f, size / 2f);
            graphics.ScaleTransform(scale, scale);
            graphics.TranslateTransform(-512, -512);
        }
        var width = lineWidth / scale;

        if (state == TrayState.Playing)
        {
            // A solid disc with the stream cut out, like a filled symbol. GDI+ can't anti-alias a
            // transparent cut, so the stream is drawn as a mask and taken out of the disc's alpha.
            MapLogo(g);
            using (var brush = new SolidBrush(color))
            {
                var r = RingRadius + width / 2;
                g.FillEllipse(brush, 512 - r, 512 - r, r * 2, r * 2);
            }
            using var mask = new Bitmap(size, size, PixelFormat.Format32bppArgb);
            using (var m = Prepare(mask))
            {
                MapLogo(m);
                using var pen = new Pen(Color.White, width) { StartCap = LineCap.Round, EndCap = LineCap.Round };
                foreach (var current in Currents)
                {
                    using var path = Current(current);
                    m.DrawPath(pen, path);
                }
            }
            g.Flush();
            Subtract(bitmap, mask);
            return bitmap;
        }

        MapLogo(g);
        using (var pen = new Pen(color, width) { StartCap = LineCap.Round, EndCap = LineCap.Round })
        {
            g.DrawArc(pen, 512 - RingRadius, 512 - RingRadius, RingRadius * 2, RingRadius * 2, GapTo, 360 - (GapTo - GapFrom));
            foreach (var current in Currents)
            {
                using var path = Current(current);
                g.DrawPath(pen, path);
            }
        }
        return bitmap;
    }

    /// <summary>Multiplies each pixel's alpha by what the mask leaves uncovered.</summary>
    static void Subtract(Bitmap target, Bitmap mask)
    {
        var area = new Rectangle(0, 0, target.Width, target.Height);
        var t = target.LockBits(area, ImageLockMode.ReadWrite, PixelFormat.Format32bppArgb);
        var m = mask.LockBits(area, ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        try
        {
            var pixels = new byte[t.Stride * t.Height];
            var cut = new byte[m.Stride * m.Height];
            Marshal.Copy(t.Scan0, pixels, 0, pixels.Length);
            Marshal.Copy(m.Scan0, cut, 0, cut.Length);
            for (var i = 3; i < pixels.Length; i += 4) pixels[i] = (byte)(pixels[i] * (255 - cut[i]) / 255);
            Marshal.Copy(pixels, 0, t.Scan0, pixels.Length);
        }
        finally
        {
            target.UnlockBits(t);
            mask.UnlockBits(m);
        }
    }

    /// <summary>Writes a multi-size .ico (PNG entries, as Windows Vista and later read them).</summary>
    public static void WriteIco(string path, params int[] sizes)
    {
        var images = sizes.Select(size =>
        {
            using var bitmap = AppIcon(size);
            using var stream = new MemoryStream();
            bitmap.Save(stream, ImageFormat.Png);
            return (Size: size, Png: stream.ToArray());
        }).ToList();

        using var file = File.Create(path);
        using var writer = new BinaryWriter(file);
        writer.Write((short)0);
        writer.Write((short)1);
        writer.Write((short)images.Count);
        var offset = 6 + 16 * images.Count;
        foreach (var (size, png) in images)
        {
            writer.Write((byte)(size >= 256 ? 0 : size));
            writer.Write((byte)(size >= 256 ? 0 : size));
            writer.Write((byte)0);
            writer.Write((byte)0);
            writer.Write((short)1);
            writer.Write((short)32);
            writer.Write(png.Length);
            writer.Write(offset);
            offset += png.Length;
        }
        foreach (var (_, png) in images) writer.Write(png);
    }

    public static Icon ToIcon(Bitmap bitmap)
    {
        var handle = bitmap.GetHicon();
        try
        {
            using var temporary = Icon.FromHandle(handle);
            return (Icon)temporary.Clone();
        }
        finally
        {
            DestroyIcon(handle);
        }
    }

    [DllImport("user32.dll")]
    static extern bool DestroyIcon(IntPtr handle);

    static Graphics Prepare(Bitmap bitmap)
    {
        var g = Graphics.FromImage(bitmap);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.PixelOffsetMode = PixelOffsetMode.HighQuality;
        g.Clear(Color.Transparent);
        return g;
    }

    /// <summary>One current as cubic Béziers (GDI+ has no quadratic curves): each half wave swings up, then down.</summary>
    static GraphicsPath Current((float X, float Y, float HalfWave, float Swing) current)
    {
        var path = new GraphicsPath();
        var x = current.X;
        for (var wave = 0; wave < HalfWaves; wave++)
        {
            var direction = wave % 2 == 0 ? -1 : 1;
            var start = new PointF(x, current.Y);
            var control = new PointF(x + current.HalfWave / 2, current.Y + direction * current.Swing * 2);
            var end = new PointF(x + current.HalfWave, current.Y);
            path.AddBezier(start, Lerp(start, control, 2f / 3), Lerp(end, control, 2f / 3), end);
            x += current.HalfWave;
        }
        return path;
    }

    static PointF Lerp(PointF a, PointF b, float t) => new(a.X + (b.X - a.X) * t, a.Y + (b.Y - a.Y) * t);

    static GraphicsPath RoundedRect(RectangleF rect, float radius)
    {
        var d = radius * 2;
        var path = new GraphicsPath();
        path.AddArc(rect.Left, rect.Top, d, d, 180, 90);
        path.AddArc(rect.Right - d, rect.Top, d, d, 270, 90);
        path.AddArc(rect.Right - d, rect.Bottom - d, d, d, 0, 90);
        path.AddArc(rect.Left, rect.Bottom - d, d, d, 90, 90);
        path.CloseFigure();
        return path;
    }
}
