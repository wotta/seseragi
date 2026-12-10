using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Interop;
using Seseragi.Core;

namespace Seseragi;

public partial class StudioWindow : Window
{
    public StudioModel Studio { get; }

    public StudioWindow(StudioModel studio)
    {
        Studio = studio;
        InitializeComponent();
        DataContext = studio;
        PreviewKeyDown += (_, e) =>
        {
            if (e.Key == Key.Enter && Keyboard.Modifiers == ModifierKeys.Control)
            {
                Studio.AddToLibrary();
                e.Handled = true;
            }
        };
    }

    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);
        ApplyTitleBarTheme();
    }

    /// <summary>A dark title bar when apps are dark, like Windows' own windows.</summary>
    public void ApplyTitleBarTheme()
    {
        var handle = new WindowInteropHelper(this).Handle;
        if (handle == IntPtr.Zero) return;
        var dark = Theme.AppsAreDark ? 1 : 0;
        DwmSetWindowAttribute(handle, 20, ref dark, sizeof(int));
    }

    void Presets_Click(object sender, RoutedEventArgs e)
    {
        var menu = new ContextMenu();
        foreach (var preset in SoundscapePreset.All) menu.Items.Add(Item(preset.Name, () => Studio.Apply(preset)));
        menu.Items.Add(new Separator());
        menu.Items.Add(Item("Start Empty", Studio.Clear));
        Open(menu, (UIElement)sender);
    }

    void Key_Click(object sender, RoutedEventArgs e)
    {
        var menu = new ContextMenu { MaxHeight = 420 };
        for (var index = 0; index < Soundscape.KeyNames.Count; index++)
        {
            var key = index;
            menu.Items.Add(Item(Soundscape.KeyNames[index], () => Studio.Key = key, isChecked: Studio.Key == index));
        }
        Open(menu, (UIElement)sender);
    }

    void Shuffle_Click(object sender, RoutedEventArgs e) => Studio.Shuffle();
    void Preview_Click(object sender, RoutedEventArgs e) => Studio.TogglePreview();
    void Add_Click(object sender, RoutedEventArgs e) => Studio.AddToLibrary();
    void TryAgain_Click(object sender, RoutedEventArgs e) => Studio.DownloadRecordings();

    static MenuItem Item(string title, Action action, bool isChecked = false)
    {
        var item = new MenuItem { Header = title, IsChecked = isChecked };
        item.Click += (_, _) => action();
        return item;
    }

    static void Open(ContextMenu menu, UIElement anchor)
    {
        menu.PlacementTarget = anchor;
        menu.Placement = PlacementMode.Bottom;
        menu.IsOpen = true;
    }

    [DllImport("dwmapi.dll")]
    static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);
}
