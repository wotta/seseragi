using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Windows;
using Microsoft.Win32;
using Seseragi.Core;

namespace Seseragi;

public partial class App : Application
{
    Mutex? instance;
    EventWaitHandle? showSignal;
    AppModel? model;
    FocusModel? focus;
    StudioModel? studio;
    TrayIcon? tray;
    PopupWindow? popup;

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);

        // `Seseragi.exe --write-icon <path>` renders the app icon; the build uses it for the .exe.
        if (e.Args.Length == 2 && e.Args[0] == "--write-icon")
        {
            IconRenderer.WriteIco(e.Args[1], 16, 20, 24, 32, 40, 48, 64, 128, 256);
            Shutdown();
            return;
        }

        var store = SoundStore.Standard();
        store.Prepare();
        SampleLibrary.Configure(new Audio.MediaFoundationSampleDecoder());

#if DEBUG
        if (e.Args.Length == 2 && e.Args[0] == "--self-test")
        {
            var output = e.Args[1];
            Dispatcher.BeginInvoke(async () =>
            {
                File.WriteAllText(output, await DevTools.SelfTestAsync(store.Root));
                Shutdown();
            });
            return;
        }
        if (e.Args.Length == 2 && e.Args[0] == "--render")
        {
            var folder = e.Args[1];
            Theme.Apply(Resources);
            var demoModel = new AppModel(Dispatcher, store);
            var demoFocus = new FocusModel(Dispatcher, demoModel, new FocusTaskStore(Path.Combine(store.Root, "focus-tasks.json")));
            demoModel.Player.Volume = 0; // Rendering plays a sound for a moment; keep it silent.
            var demoStudio = new StudioModel(demoModel);
            Dispatcher.BeginInvoke(async () =>
            {
                try { await DevTools.RenderAsync(folder, demoModel, demoFocus, demoStudio); }
                catch (Exception error) { File.WriteAllText(Path.Combine(folder, "error.txt"), error.ToString()); }
                demoFocus.Dispose();
                demoModel.Player.Dispose();
                Shutdown();
            });
            return;
        }
#endif

        // Only one Seseragi per data folder: two would overwrite each other's library. Starting it
        // again (from the Start menu, say) opens the running one's popup instead.
        var name = "Seseragi-" + Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(store.Root.ToLowerInvariant())))[..16];
        instance = new Mutex(initiallyOwned: true, @"Local\" + name, out var isFirst);
        showSignal = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\" + name + "-show");
        if (!isFirst)
        {
            showSignal.Set();
            Shutdown();
            return;
        }

        Theme.Apply(Resources);
        model = new AppModel(Dispatcher, store);
        focus = new FocusModel(Dispatcher, model, new FocusTaskStore(Path.Combine(store.Root, "focus-tasks.json")));
        studio = new StudioModel(model);
        popup = new PopupWindow(model, focus, studio);
        tray = new TrayIcon(model, focus);
        tray.Clicked += point => popup.Toggle(point);
        tray.OpenRequested += () => popup.ShowNearTray(System.Windows.Forms.Cursor.Position);
        tray.QuitRequested += Quit;
        popup.QuitRequested += Quit;

        SystemEvents.UserPreferenceChanged += OnPreferenceChanged;
        var signal = showSignal;
        new Thread(() =>
        {
            while (signal.WaitOne())
            {
                Dispatcher.BeginInvoke(() => popup.ShowNearTray(System.Windows.Forms.Cursor.Position));
            }
        }) { IsBackground = true, Name = "Show signal" }.Start();

        // The first run opens the popup, so it's clear where Seseragi went.
        if (!File.Exists(Path.Combine(store.Root, "settings.json")) || e.Args.Contains("--show"))
        {
            model.SaveSettings();
            Dispatcher.BeginInvoke(() => popup.ShowNearTray(System.Windows.Forms.Cursor.Position));
        }
    }

    void OnPreferenceChanged(object sender, UserPreferenceChangedEventArgs e)
    {
        // Light/dark and the accent color arrive as General or Color changes.
        if (e.Category is UserPreferenceCategory.General or UserPreferenceCategory.Color or UserPreferenceCategory.VisualStyle)
        {
            Dispatcher.BeginInvoke(() =>
            {
                Theme.Apply(Resources);
                tray?.Refresh(force: true);
                foreach (var window in Windows.OfType<StudioWindow>()) window.ApplyTitleBarTheme();
            });
        }
    }

    async void Quit()
    {
        popup?.Hide();
        studio?.Close();
        if (model is not null) await model.Player.StopAsync(0.3);
        Shutdown();
    }

    protected override void OnExit(ExitEventArgs e)
    {
        SystemEvents.UserPreferenceChanged -= OnPreferenceChanged;
        tray?.Dispose();
        focus?.Dispose();
        studio?.Preview.Dispose();
        model?.Player.Dispose();
        instance?.Dispose();
        base.OnExit(e);
    }
}
