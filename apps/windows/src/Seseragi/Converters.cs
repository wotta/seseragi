using System.Globalization;
using System.Windows;
using System.Windows.Data;

namespace Seseragi;

/// <summary>true → Visible; with "invert" as the parameter, true → Collapsed. Non-bool values count as "has a value".</summary>
public sealed class VisibleWhen : IValueConverter
{
    public object Convert(object? value, Type targetType, object? parameter, CultureInfo culture)
    {
        var shown = value switch
        {
            bool flag => flag,
            int count => count > 0,
            string text => text.Length > 0,
            null => false,
            _ => true,
        };
        if (parameter as string == "invert") shown = !shown;
        return shown ? Visibility.Visible : Visibility.Collapsed;
    }

    public object ConvertBack(object? value, Type targetType, object? parameter, CultureInfo culture) => throw new NotSupportedException();
}

/// <summary>For a "dimmed unless" binding: true → 1, false → the parameter (or 0.5).</summary>
public sealed class OpacityWhen : IValueConverter
{
    public object Convert(object? value, Type targetType, object? parameter, CultureInfo culture) =>
        value is true ? 1.0 : double.Parse(parameter as string ?? "0.5", CultureInfo.InvariantCulture);

    public object ConvertBack(object? value, Type targetType, object? parameter, CultureInfo culture) => throw new NotSupportedException();
}

/// <summary>Like <see cref="VisibleWhen"/>, as a bool: for IsEnabled. "invert" flips it.</summary>
public sealed class Truthy : IValueConverter
{
    public object Convert(object? value, Type targetType, object? parameter, CultureInfo culture)
    {
        var truthy = value switch
        {
            bool flag => flag,
            int count => count > 0,
            string text => !string.IsNullOrWhiteSpace(text),
            null => false,
            _ => true,
        };
        return parameter as string == "invert" ? !truthy : truthy;
    }

    public object ConvertBack(object? value, Type targetType, object? parameter, CultureInfo culture) => throw new NotSupportedException();
}
