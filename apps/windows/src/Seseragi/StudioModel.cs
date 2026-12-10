using System.IO;
using System.Windows;
using Seseragi.Audio;
using Seseragi.Core;

namespace Seseragi;

/// <summary>One layer in the studio: a checkbox and three sliders.</summary>
public sealed class StudioLayer(SoundscapeLayer layer, Action changed) : Observable
{
    LayerSettings settings = new();

    public SoundscapeLayer Layer { get; } = layer;
    public string Title => Layer.Title();
    public string DensityLabel => Layer.DensityLabel();
    public string ToneLabel => Layer.ToneLabel();

    /// <summary>Segoe UI Emoji, drawn in one color like the rest of the icons.</summary>
    public string Symbol => Layer switch
    {
        SoundscapeLayer.Rain => "🌧",
        SoundscapeLayer.Thunder => "⚡",
        SoundscapeLayer.Wind => "💨",
        SoundscapeLayer.Ocean => "🌊",
        SoundscapeLayer.Stream => "💧",
        SoundscapeLayer.Fire => "🔥",
        SoundscapeLayer.Leaves => "🍂",
        SoundscapeLayer.Birds => "🐦",
        SoundscapeLayer.Crickets => "🦗",
        SoundscapeLayer.WindChimes => "🎐",
        SoundscapeLayer.Bells => "🔔",
        SoundscapeLayer.SingingBowl => "🥣",
        SoundscapeLayer.Guitar => "🎸",
        SoundscapeLayer.Drums => "🥁",
        SoundscapeLayer.City => "🏙",
        _ => "♪",
    };

    public LayerSettings Settings
    {
        get => settings;
        set
        {
            if (settings == value) return;
            settings = value;
            Raise(nameof(IsOn), nameof(Volume), nameof(Density), nameof(Tone), nameof(Settings));
        }
    }

    public bool IsOn { get => settings.IsOn; set => Change(settings with { IsOn = value }); }
    public double Volume { get => settings.Volume; set => Change(settings with { Volume = value }); }
    public double Density { get => settings.Density; set => Change(settings with { Density = value }); }
    public double Tone { get => settings.Tone; set => Change(settings with { Tone = value }); }

    void Change(LayerSettings value)
    {
        if (settings == value) return;
        Settings = value;
        changed();
    }
}

/// <summary>A heading and its layers; the instruments also have the key.</summary>
public sealed record StudioGroup(string Title, IReadOnlyList<StudioLayer> Layers, bool HasKey);

public enum RecordingsState
{
    Ready, Downloading, Failed,
}

/// <summary>The Sound Studio: mix layers, hear them live, add the result to the library. Lives on the UI thread.</summary>
public sealed class StudioModel : Observable
{
    readonly AppModel sounds;
    readonly Dictionary<SoundscapeLayer, StudioLayer> layers;
    int key;
    uint seed;
    string title = "";
    string? lastAdded;
    RecordingsState recordings;
    long received, total = SoundPack.Size;
    string recordingsError = "";
    Task? download;
    /// <summary>Set when the preview paused the library's sound, so closing the studio brings it back.</summary>
    bool pausedLibrarySound;
    StudioWindow? window;

    public SoundscapePreview Preview { get; } = new();
    public IReadOnlyList<StudioGroup> Groups { get; }

    public StudioModel(AppModel sounds)
    {
        this.sounds = sounds;
        layers = SoundscapeLayers.All.ToDictionary(layer => layer, layer => new StudioLayer(layer, LayersChanged));
        Groups = Enum.GetValues<SoundscapeGroup>()
            .Select(group => new StudioGroup(group.ToString(), group.Layers().Select(layer => layers[layer]).ToList(), group == SoundscapeGroup.Instruments))
            .ToList();
        Load(SoundscapePreset.All[0].Soundscape, newSeed: true);
        recordings = SampleLibrary.Shared is null ? RecordingsState.Downloading : RecordingsState.Ready;
        Preview.PropertyChanged += (_, _) => Raise(nameof(IsPreviewing), nameof(PreviewLabel), nameof(PreviewGlyph), nameof(Status), nameof(CanPreview));
    }

    // MARK: Bindable state

    public Soundscape Soundscape
    {
        get
        {
            var scape = new Soundscape(seed) { Key = key };
            foreach (var (layer, row) in layers) scape[layer] = row.Settings;
            return scape;
        }
    }

    public string Title
    {
        get => title;
        set { if (Set(ref title, value)) Raise(nameof(EffectiveTitle)); }
    }

    public string SuggestedTitle => Soundscape.SuggestedTitle;
    public string EffectiveTitle => Title.Trim().Length > 0 ? Title.Trim() : SuggestedTitle;

    public int Key
    {
        get => key;
        set
        {
            if (!Set(ref key, value)) return;
            Raise(nameof(KeyName));
            Preview.Update(Soundscape);
        }
    }

    public string KeyName => Soundscape.KeyNames[key];

    public bool CanAdd => Soundscape.ActiveLayers.Count > 0 && Recordings != RecordingsState.Downloading;
    public bool CanPreview => Soundscape.ActiveLayers.Count > 0 || Preview.IsPlaying;
    public bool IsPreviewing => Preview.IsPlaying;
    public string PreviewLabel => Preview.IsPlaying ? "Stop" : "Preview";
    public string PreviewGlyph => Preview.IsPlaying ? "\uE71A" : "\uE768";

    public RecordingsState Recordings
    {
        get => recordings;
        private set
        {
            if (Set(ref recordings, value)) Raise(nameof(IsDownloading), nameof(HasFailed), nameof(CanAdd), nameof(Status), nameof(DownloadText), nameof(FailureText));
        }
    }

    public bool IsDownloading => Recordings == RecordingsState.Downloading;
    public bool HasFailed => Recordings == RecordingsState.Failed;
    public double DownloadProgress => total > 0 ? (double)received / total : 0;

    public string DownloadText =>
        $"Downloading the recordings ({AppModel.FormatBytes(received)} of {AppModel.FormatBytes(total)}). Until then, every layer is synthesized.";

    public string FailureText => $"Couldn't download the recordings, so every layer is synthesized. {recordingsError}";

    public string Status
    {
        get
        {
            if (lastAdded is { } added) return $"Added “{added}” to your sounds.";
            if (IsDownloading) return "Add to Library waits for the recordings.";
            if (Soundscape.ActiveLayers.Count == 0) return "Switch on a few layers, or pick a preset.";
            return Preview.IsPlaying
                ? "Previewing a 30-second sketch. Saved sounds loop for 90 seconds."
                : "Real recordings, freshly arranged: no two mixes are the same.";
        }
    }

    // MARK: Editing

    void LayersChanged()
    {
        lastAdded = null;
        Raise(nameof(SuggestedTitle), nameof(EffectiveTitle), nameof(CanAdd), nameof(CanPreview), nameof(Status));
        Preview.Update(Soundscape);
    }

    void Load(Soundscape scape, bool newSeed)
    {
        foreach (var (layer, row) in layers) row.Settings = scape[layer];
        key = scape.Key;
        seed = newSeed ? Soundscape.RandomSeed() : scape.Seed;
        lastAdded = null;
        Raise(nameof(Key), nameof(KeyName), nameof(SuggestedTitle), nameof(EffectiveTitle), nameof(CanAdd), nameof(CanPreview), nameof(Status));
        Preview.Update(Soundscape);
    }

    public void Apply(SoundscapePreset preset)
    {
        Load(preset.Soundscape, newSeed: true);
        Title = "";
    }

    /// <summary>Same settings, everything lands somewhere else.</summary>
    public void Shuffle()
    {
        seed = Soundscape.RandomSeed();
        lastAdded = null;
        Raise(nameof(Status));
        Preview.Update(Soundscape);
    }

    public void Clear()
    {
        var empty = Soundscape;
        foreach (var layer in SoundscapeLayers.All) empty[layer] = empty[layer] with { IsOn = false };
        Load(empty, newSeed: false);
        Title = "";
    }

    public void AddToLibrary()
    {
        if (!CanAdd) return;
        var name = EffectiveTitle;
        sounds.AddSoundscape(Soundscape, name);
        lastAdded = name;
        Raise(nameof(Status));
    }

    // MARK: Preview

    public void TogglePreview()
    {
        if (Preview.IsPlaying)
        {
            StopPreview();
            return;
        }
        if (Soundscape.ActiveLayers.Count == 0) return;
        if (sounds.IsPlaying)
        {
            sounds.TogglePlayback();
            pausedLibrarySound = true;
        }
        Preview.Volume = (float)sounds.Volume;
        Preview.Play(Soundscape);
    }

    public void StopPreview()
    {
        Preview.Stop();
        if (pausedLibrarySound)
        {
            pausedLibrarySound = false;
            if (sounds.Player.State == PlayerState.Paused) sounds.TogglePlayback();
        }
    }

    // MARK: Recordings

    /// <summary>Fetches the recordings unless they're here or already on their way.</summary>
    public void DownloadRecordings()
    {
        if (SampleLibrary.Shared is not null)
        {
            Recordings = RecordingsState.Ready;
            return;
        }
        if (download is not null) return;
        received = 0;
        Recordings = RecordingsState.Downloading;
        Raise(nameof(DownloadProgress), nameof(DownloadText));
        download = Download();
    }

    async Task Download()
    {
        var dispatcher = Application.Current.Dispatcher;
        var lastRedraw = DateTime.MinValue;
        try
        {
            await SoundPack.InstallAsync(SoundStore.Standard(), (got, size) =>
            {
                var now = DateTime.UtcNow;
                if (got < size && now - lastRedraw < TimeSpan.FromMilliseconds(120)) return;
                lastRedraw = now;
                dispatcher.BeginInvoke(() =>
                {
                    if (!IsDownloading) return;
                    received = got;
                    total = size;
                    Raise(nameof(DownloadProgress), nameof(DownloadText));
                });
            });
            Recordings = SampleLibrary.Shared is null ? RecordingsState.Failed : RecordingsState.Ready;
            if (Recordings == RecordingsState.Failed) recordingsError = "The recordings couldn't be read.";
            // What's playing was sketched with the synthesizer: hear the real thing.
            Preview.Refresh(Soundscape);
        }
        catch (Exception error)
        {
            recordingsError = error.Message;
            Recordings = RecordingsState.Failed;
        }
        Raise(nameof(FailureText));
        download = null;
    }

    // MARK: Window

    /// <summary>Opens the studio, optionally with a saved sound's recipe to start from.</summary>
    public void Show(Sound? remixing = null)
    {
        if (remixing?.Recipe is { } recipe)
        {
            Load(recipe, newSeed: false);
            Title = remixing.Title;
        }
        if (window is null)
        {
            window = new StudioWindow(this);
            window.Closed += (_, _) =>
            {
                StopPreview();
                window = null;
            };
            window.Show();
        }
        if (window.WindowState == WindowState.Minimized) window.WindowState = WindowState.Normal;
        window.Activate();
        DownloadRecordings();
    }

    public void Close() => window?.Close();

    internal StudioWindow? Window => window;
}
