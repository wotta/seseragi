using System.Windows;
using System.Windows.Media;
using Microsoft.Win32;

namespace Seseragi;

/// <summary>Light or dark like Windows' app setting, tinted with the Windows accent color. Re-applied when either changes.</summary>
static class Theme
{
    const string Personalize = @"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize";

    public static bool AppsAreDark => ReadDword(Personalize, "AppsUseLightTheme") == 0;
    public static bool TaskbarIsDark => ReadDword(Personalize, "SystemUsesLightTheme") != 1;

    public static Color AccentColor
    {
        get
        {
            // ABGR, as DWM stores it.
            if (ReadDword(@"Software\Microsoft\Windows\DWM", "AccentColor") is { } abgr)
            {
                return Color.FromRgb((byte)(abgr & 0xFF), (byte)((abgr >> 8) & 0xFF), (byte)((abgr >> 16) & 0xFF));
            }
            return Color.FromRgb(0x00, 0x67, 0xC0);
        }
    }

    public static void Apply(ResourceDictionary resources)
    {
        var dark = AppsAreDark;
        var accent = AccentColor;
        // Windows lightens the accent on dark surfaces and darkens it on light ones, for contrast.
        var shownAccent = dark ? Mix(accent, Colors.White, 0.35) : Mix(accent, Colors.Black, 0.1);
        var foreground = dark ? Color.FromRgb(0xF3, 0xF3, 0xF3) : Color.FromRgb(0x1B, 0x1B, 0x1B);

        Brush(resources, "Background", dark ? Color.FromRgb(0x2B, 0x2B, 0x2B) : Color.FromRgb(0xF9, 0xF9, 0xF9));
        Brush(resources, "Foreground", foreground);
        Brush(resources, "SecondaryForeground", WithAlpha(foreground, 0.62));
        Brush(resources, "TertiaryForeground", WithAlpha(foreground, 0.38));
        Brush(resources, "Accent", shownAccent);
        Brush(resources, "OnAccent", dark ? Color.FromRgb(0x10, 0x10, 0x10) : Colors.White);
        Brush(resources, "AccentSoft", WithAlpha(shownAccent, dark ? 0.24 : 0.16));
        Brush(resources, "Hover", WithAlpha(foreground, 0.06));
        Brush(resources, "Pressed", WithAlpha(foreground, 0.1));
        Brush(resources, "Card", WithAlpha(foreground, 0.05));
        Brush(resources, "Divider", WithAlpha(foreground, 0.1));
        Brush(resources, "Field", dark ? Color.FromRgb(0x1F, 0x1F, 0x1F) : Colors.White);
        Brush(resources, "FieldBorder", WithAlpha(foreground, 0.16));
        Brush(resources, "Warning", Color.FromRgb(0xF7, 0x9A, 0x1E));
        Brush(resources, "WarningSoft", WithAlpha(Color.FromRgb(0xF7, 0x9A, 0x1E), 0.14));
        Brush(resources, "Green", dark ? Color.FromRgb(0x6C, 0xCB, 0x5F) : Color.FromRgb(0x0F, 0x7B, 0x0F));
        Brush(resources, "Menu", dark ? Color.FromRgb(0x2C, 0x2C, 0x2C) : Color.FromRgb(0xF9, 0xF9, 0xF9));
        Brush(resources, "Border", dark ? Color.FromRgb(0x45, 0x45, 0x45) : Color.FromRgb(0xD6, 0xD6, 0xD6));
        resources["ShadowColor"] = dark ? Colors.Black : Color.FromArgb(0x60, 0, 0, 0);
    }

    static void Brush(ResourceDictionary resources, string key, Color color)
    {
        var brush = new SolidColorBrush(color);
        brush.Freeze();
        resources[key] = brush;
    }

    static Color WithAlpha(Color color, double alpha) => Color.FromArgb((byte)(alpha * 255), color.R, color.G, color.B);

    static Color Mix(Color a, Color b, double amount) => Color.FromRgb(
        (byte)(a.R + (b.R - a.R) * amount), (byte)(a.G + (b.G - a.G) * amount), (byte)(a.B + (b.B - a.B) * amount));

    static int? ReadDword(string key, string name)
    {
        using var opened = Registry.CurrentUser.OpenSubKey(key);
        return opened?.GetValue(name) is int value ? value : null;
    }
}
