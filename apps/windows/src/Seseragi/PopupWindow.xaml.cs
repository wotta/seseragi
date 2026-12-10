using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Shapes;
using System.Windows.Threading;
using Microsoft.Win32;
using Seseragi.Core;

namespace Seseragi;

/// <summary>The popup above the tray icon: now playing, the library or the focus timer, and the footer.</summary>
public partial class PopupWindow : Window
{
    const string Repository = "https://github.com/wotta/seseragi";

    public AppModel Sounds { get; }
    public FocusModel Timer { get; }
    public StudioModel Studio { get; }
    public event Action? QuitRequested;

    readonly DispatcherTimer statusTimer;
    /// <summary>When the popup last hid itself because something else was clicked: the tray icon, often.</summary>
    DateTime hiddenAt;
    /// <summary>While a file dialog is open the popup loses focus but must stay.</summary>
    bool keepOpen;
    CookieBrowser? pickedBrowser;
    /// <summary>Set once the constructor has filled in the controls, so doing that doesn't count as a change.</summary>
    bool ready;

    public PopupWindow(AppModel sounds, FocusModel focus, StudioModel studio)
    {
        Sounds = sounds;
        Timer = focus;
        Studio = studio;
        InitializeComponent();
        DataContext = this;

        statusTimer = new DispatcherTimer(TimeSpan.FromSeconds(1), DispatcherPriority.Normal, (_, _) => Sounds.RefreshStatus(), Dispatcher);
        Deactivated += (_, _) =>
        {
            if (keepOpen) return;
            hiddenAt = DateTime.UtcNow;
            Hide();
        };
        IsVisibleChanged += (_, _) =>
        {
            if (IsVisible) statusTimer.Start();
            else statusTimer.Stop();
        };
        PreviewKeyDown += (_, e) =>
        {
            if (e.Key == Key.Escape && Keyboard.FocusedElement is not TextBox { IsReadOnly: false }) Hide();
        };
        // Rows, prompts and banners change the height: keep the edge next to the taskbar where it is.
        SizeChanged += (_, _) =>
        {
            if (IsVisible && Left > -5000) Place();
        };
        Drop += OnDrop;
        DragOver += (_, e) =>
        {
            e.Effects = e.Data.GetDataPresent(DataFormats.FileDrop) || e.Data.GetDataPresent(DataFormats.UnicodeText)
                ? DragDropEffects.Copy : DragDropEffects.None;
            e.Handled = true;
        };

        focus.PropertyChanged += OnFocusChanged;
        focus.TimerChanged += RedrawSessionDots;
        focus.Tasks.CollectionChanged += (_, _) => TaskField_TextChanged(this, null!);
        sounds.LinksNeedingSignIn.CollectionChanged += (_, _) => RefreshSignInPrompt();
        sounds.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName is nameof(AppModel.CookieProblem) or nameof(AppModel.CookieSource)) RefreshSignInPrompt();
        };

        WireNumberField(FocusMinutesField, 1, 180, () => Timer.Settings.FocusMinutes, v => Timer.Settings.FocusMinutes = v);
        WireNumberField(ShortBreakField, 1, 60, () => Timer.Settings.ShortBreakMinutes, v => Timer.Settings.ShortBreakMinutes = v);
        WireNumberField(LongBreakField, 1, 120, () => Timer.Settings.LongBreakMinutes, v => Timer.Settings.LongBreakMinutes = v);
        WireNumberField(SessionsField, 1, 12, () => Timer.Settings.SessionsPerRound, v => Timer.Settings.SessionsPerRound = v);
        PauseSoundsBox.IsChecked = Timer.Settings.PausesSoundDuringBreaks;
        RefreshSettingsButtons();
        ShowPane(focus.Pane);
        RedrawSessionDots();
        TaskField_TextChanged(this, null!);
        RefreshSignInPrompt();
        ready = true;
    }

    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);
        var handle = new WindowInteropHelper(this).Handle;
        // Rounded corners on Windows 11; ignored on Windows 10.
        var round = 2;
        DwmSetWindowAttribute(handle, 33, ref round, sizeof(int));
    }

    // MARK: Showing

    public void Toggle(System.Drawing.Point cursor)
    {
        if (IsVisible)
        {
            Hide();
            return;
        }
        // Clicking the tray icon first takes the focus away, which hides the popup; that click means "close".
        if (DateTime.UtcNow - hiddenAt < TimeSpan.FromMilliseconds(400)) return;
        ShowNearTray(cursor);
    }

    /// <summary>Opens next to the notification area, on whichever edge of the screen the taskbar is.</summary>
    public void ShowNearTray(System.Drawing.Point cursor)
    {
        anchor = cursor;
        if (!IsVisible)
        {
            // Off-screen first, so the size is known before it's placed.
            Left = -10000;
            Top = -10000;
            Show();
        }
        Place();
        Activate();
        Sounds.RefreshStatus();
    }

    /// <summary>Where the tray icon was clicked. The popup stays pinned to that edge as it grows and shrinks.</summary>
    System.Drawing.Point? anchor;

    void Place()
    {
        if (anchor is not { } cursor) return;
        var screen = System.Windows.Forms.Screen.FromPoint(cursor);
        var work = screen.WorkingArea;
        var bounds = screen.Bounds;
        UpdateLayout();
        var dpi = VisualTreeHelper.GetDpi(this);
        var width = (int)Math.Ceiling(ActualWidth * dpi.DpiScaleX);
        var height = (int)Math.Ceiling(ActualHeight * dpi.DpiScaleY);
        const int gap = 12;

        int x, y;
        if (work.Bottom < bounds.Bottom)
        {
            // Taskbar at the bottom (the usual): above it, near the pointer, inside the screen.
            x = Math.Clamp(cursor.X - width / 2, work.Left + gap, work.Right - width - gap);
            y = work.Bottom - height - gap;
        }
        else if (work.Top > bounds.Top)
        {
            x = Math.Clamp(cursor.X - width / 2, work.Left + gap, work.Right - width - gap);
            y = work.Top + gap;
        }
        else if (work.Left > bounds.Left)
        {
            x = work.Left + gap;
            y = Math.Clamp(cursor.Y - height / 2, work.Top + gap, work.Bottom - height - gap);
        }
        else
        {
            x = work.Right - width - gap;
            y = Math.Clamp(cursor.Y - height / 2, work.Top + gap, work.Bottom - height - gap);
        }
        SetWindowPos(new WindowInteropHelper(this).Handle, IntPtr.Zero, x, y, 0, 0, 0x0001 /* NOSIZE */ | 0x0004 /* NOZORDER */ | 0x0010 /* NOACTIVATE */);
    }

    // MARK: Panes

    void ShowPane(Pane pane)
    {
        SoundsTab.IsChecked = pane == Pane.Sounds;
        FocusTab.IsChecked = pane == Pane.Focus;
        SoundsPane.Visibility = pane == Pane.Sounds ? Visibility.Visible : Visibility.Collapsed;
        FocusPane.Visibility = pane == Pane.Focus ? Visibility.Visible : Visibility.Collapsed;
    }

    void Pane_Checked(object sender, RoutedEventArgs e)
    {
        if (Timer is null) return; // During InitializeComponent.
        Timer.Pane = sender == FocusTab ? Pane.Focus : Pane.Sounds;
    }

    void OnFocusChanged(object? sender, PropertyChangedEventArgs e)
    {
        switch (e.PropertyName)
        {
            case nameof(FocusModel.Pane):
                ShowPane(Timer.Pane);
                break;
            case nameof(FocusModel.IsBreak):
                PhaseTitle.Foreground = (Brush)FindResource(Timer.IsBreak ? "Green" : "Accent");
                break;
            case nameof(FocusModel.CanStartFocus):
                PrimaryButton.ToolTip = Timer.CanStartFocus
                    ? $"Focus for {Timer.Settings.FocusMinutes} minutes"
                    : "Add something to the checklist first";
                ToolTipService.SetShowOnDisabled(PrimaryButton, true);
                break;
        }
    }

    // MARK: Now playing

    void Play_Click(object sender, RoutedEventArgs e) => Sounds.TogglePlayback();

    void SleepTimer_Click(object sender, RoutedEventArgs e)
    {
        var menu = new ContextMenu();
        menu.Items.Add(SectionHeader("Stop playing after"));
        foreach (var (minutes, label) in new[] { (15, "15 minutes"), (30, "30 minutes"), (45, "45 minutes"), (60, "1 hour"), (90, "1½ hours"), (120, "2 hours") })
        {
            menu.Items.Add(Item(label, () => Sounds.SetSleepTimer(minutes)));
        }
        if (Sounds.SleepDeadline is not null)
        {
            menu.Items.Add(new Separator());
            menu.Items.Add(Item("Turn Off Timer", () => Sounds.SetSleepTimer(null)));
        }
        Open(menu, (UIElement)sender);
    }

    // MARK: Library

    void SoundRow_Click(object sender, MouseButtonEventArgs e)
    {
        if (e.OriginalSource is DependencyObject source && FindAncestor<Button>(source) is not null) return;
        if (((FrameworkElement)sender).DataContext is SoundRow { IsRenaming: false } row) Sounds.Select(row);
    }

    void SoundMore_Click(object sender, RoutedEventArgs e)
    {
        if (((FrameworkElement)sender).DataContext is SoundRow row) Open(SoundMenu(row), (UIElement)sender);
    }

    void SoundRow_ContextMenuOpening(object sender, ContextMenuEventArgs e)
    {
        var element = (FrameworkElement)sender;
        if (element.DataContext is not SoundRow row) return;
        element.ContextMenu = SoundMenu(row);
    }

    ContextMenu SoundMenu(SoundRow row)
    {
        var menu = new ContextMenu();
        if (row.HasRecipe) menu.Items.Add(Item("Open in Sound Studio…", () => OpenStudio(row.Sound)));
        menu.Items.Add(Item("Rename…", () => Sounds.BeginRename(row)));
        menu.Items.Add(Item("Show in File Explorer", () => Sounds.ShowInExplorer(row)));
        if (row.HasSource) menu.Items.Add(Item("Open Original Link", () => Sounds.OpenSource(row)));
        menu.Items.Add(new Separator());
        menu.Items.Add(Item("Remove", () => Sounds.Remove(row)));
        return menu;
    }

    void RenameField_IsVisibleChanged(object sender, DependencyPropertyChangedEventArgs e)
    {
        if (sender is not TextBox { IsVisible: true } field || field.DataContext is not SoundRow row) return;
        field.Text = row.Title;
        Dispatcher.BeginInvoke(() =>
        {
            field.Focus();
            field.SelectAll();
        }, DispatcherPriority.Input);
    }

    void RenameField_KeyDown(object sender, KeyEventArgs e)
    {
        if (sender is not TextBox field || field.DataContext is not SoundRow row) return;
        if (e.Key == Key.Enter)
        {
            Sounds.Rename(row, field.Text);
            e.Handled = true;
        }
        else if (e.Key == Key.Escape)
        {
            row.IsRenaming = false;
            e.Handled = true;
        }
    }

    void RenameField_LostFocus(object sender, KeyboardFocusChangedEventArgs e)
    {
        if (sender is TextBox field && field.DataContext is SoundRow { IsRenaming: true } row) Sounds.Rename(row, field.Text);
    }

    void CancelJob_Click(object sender, RoutedEventArgs e)
    {
        if (((FrameworkElement)sender).DataContext is ImportJob job) Sounds.CancelImport(job);
    }

    // MARK: Adding

    void LinkField_KeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key != Key.Enter) return;
        Sounds.SubmitLink();
        e.Handled = true;
    }

    void SubmitLink_Click(object sender, RoutedEventArgs e) => Sounds.SubmitLink();

    void Add_Click(object sender, RoutedEventArgs e)
    {
        var menu = new ContextMenu();
        menu.Items.Add(Item("Create a Sound…", () => OpenStudio(null)));
        menu.Items.Add(Item("Choose Audio Files…", ChooseFiles));
        menu.Items.Add(new Separator());
        menu.Items.Add(SectionHeader("Built-in Noise"));
        foreach (var color in Enum.GetValues<NoiseColor>())
        {
            menu.Items.Add(Item(color.Title(), () => Sounds.AddNoise(color)));
        }
        menu.Items.Add(new Separator());

        var signIn = new MenuItem { Header = "YouTube Sign-In" };
        signIn.Items.Add(SectionHeader("Use login from"));
        signIn.Items.Add(Item("Off", () => Sounds.UseCookies(null), isChecked: Sounds.CookieSource is null));
        foreach (var browser in Sounds.InstalledCookieBrowsers)
        {
            signIn.Items.Add(Item(browser.Title(), () => Sounds.UseCookies(CookieSource.FromBrowser(browser)),
                isChecked: Sounds.CookieSource?.Browser == browser));
        }
        if (Sounds.CookieSource?.File is not null)
        {
            signIn.Items.Add(Item("cookies.txt File", () => { }, isChecked: true));
        }
        signIn.Items.Add(new Separator());
        signIn.Items.Add(Item("Choose cookies.txt File…", () => ChooseCookiesFile(retrying: false)));
        menu.Items.Add(signIn);
        Open(menu, (UIElement)sender);
    }

    void ChooseFiles()
    {
        var dialog = new OpenFileDialog { Title = "Add Sounds", Multiselect = true, Filter = AppModel.AudioFileFilter };
        if (RunDialog(dialog)) Sounds.AddFiles(dialog.FileNames);
    }

    void ChooseCookiesFile(bool retrying)
    {
        var dialog = new OpenFileDialog
        {
            Title = "Choose a cookies.txt File (export your YouTube cookies in Netscape format with a browser extension)",
            Filter = "Cookies (*.txt)|*.txt|All files|*.*",
        };
        if (RunDialog(dialog)) Sounds.UseCookiesFile(dialog.FileName, retrying);
    }

    bool RunDialog(OpenFileDialog dialog)
    {
        keepOpen = true;
        try { return dialog.ShowDialog(this) == true; }
        finally
        {
            keepOpen = false;
            Activate();
        }
    }

    void OnDrop(object sender, DragEventArgs e)
    {
        var files = e.Data.GetData(DataFormats.FileDrop) as string[] ?? [];
        var text = e.Data.GetData(DataFormats.UnicodeText) as string;
        var links = text?.Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries) ?? [];
        Sounds.AddDropped(files, links);
    }

    void DismissYtDlp_Click(object sender, RoutedEventArgs e) => Sounds.DismissYtDlpPrompt();
    void InstallYtDlp_Click(object sender, RoutedEventArgs e) => Sounds.InstallYtDlp();
    void DismissError_Click(object sender, RoutedEventArgs e) => Sounds.ErrorMessage = null;

    // MARK: Sign-in prompt

    void RefreshSignInPrompt()
    {
        var links = Sounds.LinksNeedingSignIn;
        // Show what's parked here: a submitted link otherwise seems to vanish from the field.
        WaitingLinks.Text = links.Count switch
        {
            0 => "",
            1 => LinkKind.ShortDescription(links[0]),
            _ => $"{LinkKind.ShortDescription(links[0])} + {links.Count - 1} more",
        };
        if (pickedBrowser is null || !Sounds.InstalledCookieBrowsers.Contains(pickedBrowser.Value))
        {
            pickedBrowser = Sounds.CookieSource?.Browser ?? Sounds.InstalledCookieBrowsers.FirstOrDefault();
            if (Sounds.InstalledCookieBrowsers.Count == 0) pickedBrowser = null;
        }
        BrowserPicker.Visibility = Sounds.InstalledCookieBrowsers.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        BrowserButton.Content = DropDownLabel(pickedBrowser?.Title() ?? "");
        var hint = pickedBrowser?.PermissionHint();
        BrowserHint.Text = hint ?? "";
        BrowserHint.Visibility = hint is null ? Visibility.Collapsed : Visibility.Visible;
        RetryButton.IsEnabled = pickedBrowser is not null;

        string explanation;
        if (Sounds.CookieProblem == CookieProblem.Unreadable)
        {
            explanation = $"Couldn't read cookies from {Sounds.CookieSource?.Title ?? "the browser"}: {Sounds.CookieProblemDetail}";
        }
        else if (Sounds.CookieSource is { } source)
        {
            explanation = $"Still blocked using {source.Title}. Check that you're signed in to YouTube there, or try another browser.";
        }
        else
        {
            explanation = "Seseragi can borrow your YouTube login from a browser you're signed in to. The cookies stay on this PC and only go to YouTube.";
        }
        SignInExplanation.Text = explanation;
    }

    void Browser_Click(object sender, RoutedEventArgs e)
    {
        var menu = new ContextMenu();
        foreach (var browser in Sounds.InstalledCookieBrowsers)
        {
            menu.Items.Add(Item(browser.Title(), () =>
            {
                pickedBrowser = browser;
                RefreshSignInPrompt();
            }, isChecked: browser == pickedBrowser));
        }
        Open(menu, (UIElement)sender);
    }

    void RetrySignIn_Click(object sender, RoutedEventArgs e)
    {
        if (pickedBrowser is { } browser) Sounds.RetrySignIn(CookieSource.FromBrowser(browser));
    }

    void DismissSignIn_Click(object sender, RoutedEventArgs e) => Sounds.DismissSignInPrompt();
    void CookiesFileRetry_Click(object sender, RoutedEventArgs e) => ChooseCookiesFile(retrying: true);

    // MARK: Focus timer

    void StartFocus_Click(object sender, RoutedEventArgs e) => Timer.StartFocus();
    void TogglePause_Click(object sender, RoutedEventArgs e) => Timer.TogglePause();
    void Skip_Click(object sender, RoutedEventArgs e) => Timer.SkipToBreak();
    void Stop_Click(object sender, RoutedEventArgs e) => Timer.Stop();
    void CancelLock_Click(object sender, RoutedEventArgs e) => Timer.CancelLock();
    void LockNow_Click(object sender, RoutedEventArgs e) => Timer.LockNow();

    void Settings_Click(object sender, RoutedEventArgs e)
    {
        var showing = SettingsPanel.Visibility != Visibility.Visible;
        SettingsPanel.Visibility = showing ? Visibility.Visible : Visibility.Collapsed;
        // Filled gear while open, like the Mac app.
        SettingsGlyph.Text = showing ? "" : "";
        SettingsGlyph.Foreground = (Brush)FindResource(showing ? "Accent" : "SecondaryForeground");
    }

    void RedrawSessionDots()
    {
        var total = Timer.Settings.SessionsPerRound;
        var done = Timer.CompletedSessions;
        if (SessionDots.Children.Count == total && SessionDots.Tag is int shown && shown == done) return;
        SessionDots.Children.Clear();
        for (var i = 0; i < total; i++)
        {
            var dot = new Ellipse { Width = 6, Height = 6, Margin = new Thickness(0, 0, 4, 0) };
            dot.SetResourceReference(Shape.FillProperty, i < done ? "Accent" : "Divider");
            SessionDots.Children.Add(dot);
        }
        SessionDots.Tag = done;
        SessionDots.ToolTip = $"{done} of {total} sessions before the long break";
    }

    static readonly (int Seconds, string Label)[] LockDelays = [(0, "Off"), (5, "After 5 s countdown"), (10, "After 10 s countdown")];

    void LockDelay_Click(object sender, RoutedEventArgs e)
    {
        var menu = new ContextMenu();
        foreach (var (seconds, label) in LockDelays)
        {
            menu.Items.Add(Item(label, () =>
            {
                Timer.Settings.LockDelaySeconds = seconds;
                SettingsChanged();
            }, isChecked: Timer.Settings.LockDelaySeconds == seconds));
        }
        Open(menu, (UIElement)sender);
    }

    void Chime_Click(object sender, RoutedEventArgs e)
    {
        var menu = new ContextMenu { MaxHeight = 360 };
        foreach (var chime in FocusModel.Chimes)
        {
            menu.Items.Add(Item(chime, () =>
            {
                Timer.Settings.Chime = chime;
                SettingsChanged();
                Timer.PlayChime();
            }, isChecked: Timer.Settings.Chime == chime));
        }
        Open(menu, (UIElement)sender);
    }

    void PauseSounds_Changed(object sender, RoutedEventArgs e)
    {
        if (!ready) return;
        Timer.Settings.PausesSoundDuringBreaks = PauseSoundsBox.IsChecked == true;
        SettingsChanged();
    }

    void SettingsChanged()
    {
        Timer.SettingsChanged();
        RefreshSettingsButtons();
        RedrawSessionDots();
    }

    void RefreshSettingsButtons()
    {
        LockDelayButton.Content = DropDownLabel(LockDelays.FirstOrDefault(d => d.Seconds == Timer.Settings.LockDelaySeconds).Label ?? "Off");
        ChimeButton.Content = DropDownLabel(Timer.Settings.Chime);
    }

    /// <summary>
    /// A small whole-number field. Valid numbers apply while you type, so closing the popup mid-edit keeps them.
    /// Enter or clicking away snaps an out-of-range number to the nearest allowed one, and puts back the old
    /// value after anything that isn't a number.
    /// </summary>
    void WireNumberField(TextBox field, int min, int max, Func<int> get, Action<int> set)
    {
        field.Text = get().ToString();
        field.ToolTip = $"{min}–{max}";
        field.TextChanged += (_, _) =>
        {
            if (int.TryParse(field.Text.Trim(), out var number) && number >= min && number <= max && number != get())
            {
                set(number);
                SettingsChanged();
            }
        };
        void Commit()
        {
            if (int.TryParse(field.Text.Trim(), out var number))
            {
                set(Math.Clamp(number, min, max));
                SettingsChanged();
            }
            field.Text = get().ToString();
        }
        field.LostKeyboardFocus += (_, _) => Commit();
        field.KeyDown += (_, e) =>
        {
            if (e.Key != Key.Enter) return;
            Commit();
            field.SelectAll();
            e.Handled = true;
        };
    }

    // MARK: Checklist

    void TaskField_KeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key != Key.Enter) return;
        AddTask_Click(sender, e);
        e.Handled = true;
    }

    void TaskField_TextChanged(object sender, TextChangedEventArgs e)
    {
        AddTaskButton.IsEnabled = !string.IsNullOrWhiteSpace(TaskField.Text);
        TaskField.Tag = Timer.Tasks.Count == 0 ? "What will you work on?" : "Add an item";
    }

    void AddTask_Click(object sender, RoutedEventArgs e)
    {
        Timer.AddTask(TaskField.Text);
        TaskField.Text = "";
        TaskField.Focus(); // Keep typing: lists are usually entered in one go.
    }

    void RemoveTask_Click(object sender, RoutedEventArgs e)
    {
        if (((FrameworkElement)sender).DataContext is TaskRow row) Timer.Remove(row);
    }

    void TaskRow_ContextMenuOpening(object sender, ContextMenuEventArgs e)
    {
        var element = (FrameworkElement)sender;
        if (element.DataContext is not TaskRow row) return;
        var menu = new ContextMenu();
        menu.Items.Add(Item(row.IsDone ? "Mark as Not Done" : "Mark as Done", () => Timer.Toggle(row)));
        menu.Items.Add(new Separator());
        var top = Item("Move to Top", () => Timer.MoveToTop(row));
        top.IsEnabled = Timer.Tasks.IndexOf(row) > 0;
        menu.Items.Add(top);
        menu.Items.Add(Item("Move to Bottom", () => Timer.MoveToBottom(row)));
        menu.Items.Add(new Separator());
        menu.Items.Add(Item("Remove", () => Timer.Remove(row)));
        element.ContextMenu = menu;
    }

    // Rows reorder with a plain drag inside the list: the dragged row follows the pointer, the rows it
    // passes slide out of its way, and a click without moving ticks the item off.
    const double RowPitch = 30;
    (TaskRow Row, int Index, Point Start, Border Element)? pressed;
    RowReorder? drag;

    void TaskRow_MouseDown(object sender, MouseButtonEventArgs e)
    {
        if (e.OriginalSource is DependencyObject source && FindAncestor<Button>(source) is not null) return;
        if (sender is not Border { DataContext: TaskRow row } element) return;
        pressed = (row, Timer.Tasks.IndexOf(row), e.GetPosition(Checklist), element);
        drag = null;
        element.CaptureMouse();
        e.Handled = true;
    }

    void TaskRow_MouseMove(object sender, MouseEventArgs e)
    {
        if (pressed is not { } press || e.LeftButton != MouseButtonState.Pressed) return;
        var translation = e.GetPosition(Checklist).Y - press.Start.Y;
        if (drag is null && Math.Abs(translation) < 4) return;
        drag = new RowReorder(press.Index, Timer.Tasks.Count, RowPitch, translation);
        LayOutDrag(drag.Value, press.Element);
    }

    void TaskRow_MouseUp(object sender, MouseButtonEventArgs e)
    {
        if (pressed is not { } press) return;
        var finished = drag;
        pressed = null;
        drag = null;
        press.Element.ReleaseMouseCapture();
        ResetDrag();
        if (finished is { } rows)
        {
            if (rows.Target != press.Index) Timer.Move(press.Row, rows.Target);
        }
        else
        {
            Timer.Toggle(press.Row);
        }
    }

    void TaskRow_LostCapture(object sender, MouseEventArgs e)
    {
        // Cancelled (the popup closing, say): undo the drag.
        if (pressed is null) return;
        pressed = null;
        drag = null;
        ResetDrag();
    }

    void LayOutDrag(RowReorder rows, Border dragged)
    {
        for (var i = 0; i < Timer.Tasks.Count; i++)
        {
            if (Checklist.ItemContainerGenerator.ContainerFromIndex(i) is not ContentPresenter container) continue;
            if (VisualTreeHelper.GetChildrenCount(container) == 0 || VisualTreeHelper.GetChild(container, 0) is not Border row) continue;
            if (row.RenderTransform is TranslateTransform transform) transform.Y = rows.OffsetOfRow(i);
            Panel.SetZIndex(container, row == dragged ? 1 : 0);
            if (row == dragged)
            {
                row.SetResourceReference(Border.BackgroundProperty, "Field");
                row.Effect = new System.Windows.Media.Effects.DropShadowEffect { BlurRadius = 8, ShadowDepth = 2, Opacity = 0.25 };
            }
        }
    }

    void ResetDrag()
    {
        for (var i = 0; i < Checklist.Items.Count; i++)
        {
            if (Checklist.ItemContainerGenerator.ContainerFromIndex(i) is not ContentPresenter container) continue;
            if (VisualTreeHelper.GetChildrenCount(container) == 0 || VisualTreeHelper.GetChild(container, 0) is not Border row) continue;
            if (row.RenderTransform is TranslateTransform transform) transform.Y = 0;
            row.ClearValue(Border.BackgroundProperty);
            row.Effect = null;
            Panel.SetZIndex(container, 0);
        }
    }

    // MARK: Footer

    /// <summary>The studio is a window of its own: the popup gets out of its way.</summary>
    void OpenStudio(Sound? remixing)
    {
        Hide();
        Studio.Show(remixing);
    }

    void RevealCache_Click(object sender, RoutedEventArgs e) => Sounds.RevealCache();
    void GitHub_Click(object sender, RoutedEventArgs e) => AppModel.Open(Repository);
    void Quit_Click(object sender, RoutedEventArgs e) => QuitRequested?.Invoke();

    // MARK: Helpers

    static MenuItem Item(string title, Action action, bool isChecked = false)
    {
        var item = new MenuItem { Header = title, IsChecked = isChecked };
        item.Click += (_, _) => action();
        return item;
    }

    static MenuItem SectionHeader(string title)
    {
        var item = new MenuItem { Header = title, IsEnabled = false, FontSize = 11 };
        return item;
    }

    static object DropDownLabel(string text)
    {
        var panel = new StackPanel { Orientation = Orientation.Horizontal };
        panel.Children.Add(new TextBlock { Text = text, FontSize = 12, VerticalAlignment = VerticalAlignment.Center });
        var chevron = new TextBlock { Text = "", FontSize = 9, Margin = new Thickness(8, 1, 0, 0), VerticalAlignment = VerticalAlignment.Center };
        chevron.SetResourceReference(TextBlock.FontFamilyProperty, "IconFont");
        panel.Children.Add(chevron);
        return panel;
    }

    static void Open(ContextMenu menu, UIElement anchor)
    {
        menu.PlacementTarget = anchor;
        menu.Placement = System.Windows.Controls.Primitives.PlacementMode.Bottom;
        menu.IsOpen = true;
    }

    static T? FindAncestor<T>(DependencyObject? element) where T : DependencyObject
    {
        while (element is not null)
        {
            if (element is T match) return match;
            element = element is Visual or System.Windows.Media.Media3D.Visual3D ? VisualTreeHelper.GetParent(element) : LogicalTreeHelper.GetParent(element);
        }
        return null;
    }

    [DllImport("dwmapi.dll")]
    static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);

    [DllImport("user32.dll", SetLastError = true)]
    static extern bool SetWindowPos(IntPtr hWnd, IntPtr insertAfter, int x, int y, int cx, int cy, uint flags);
}
