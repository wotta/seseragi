using System.Windows.Threading;
using NAudio.CoreAudioApi;
using NAudio.CoreAudioApi.Interfaces;
using NAudio.Wave;
using NAudio.Wave.SampleProviders;
using Seseragi.Core;

namespace Seseragi.Audio;

public enum PlayerState
{
    Idle, Playing, Paused,
}

/// <summary>
/// Gapless looping on WASAPI, with short fades so nothing ever clicks. Follows the default output
/// device: plug in headphones and the sound moves along, from where it was. Use it from the UI thread.
/// </summary>
public sealed class LoopPlayer : IDisposable
{
    readonly Dispatcher dispatcher;
    readonly MMDeviceEnumerator devices = new();
    readonly DeviceWatcher watcher;
    WasapiOut? output;
    LoopSource? source;
    FadeProvider? fader;
    DecodedLoop? cachedLoop;
    /// <summary>Bumped by every public transition, so a superseded one stops after its next await.</summary>
    int transition;
    DispatcherTimer? rebuildTimer;
    float volume = 0.6f;

    public PlayerState State { get; private set; }
    /// <summary>Why the output last stopped on its own, for diagnostics.</summary>
    public Exception? LastOutputError { get; private set; }
    public string? CurrentPath { get; private set; }
    public event Action? StateChanged;
    /// <summary>The output kept failing (no usable device, say); playback stopped.</summary>
    public event Action<Exception>? OutputFailed;
    readonly Queue<DateTime> recentFailures = new();

    public LoopPlayer(Dispatcher dispatcher)
    {
        this.dispatcher = dispatcher;
        watcher = new DeviceWatcher(() => dispatcher.BeginInvoke(ScheduleRebuild));
        devices.RegisterEndpointNotificationCallback(watcher);
    }

    public float Volume
    {
        get => volume;
        set
        {
            volume = value;
            if (fader is not null) fader.Volume = value;
        }
    }

    /// <summary>Seconds into the current sound, or null when idle.</summary>
    public double? Position => State == PlayerState.Idle ? null : source?.Position;

    // MARK: Transport

    /// <summary>Starts <paramref name="path"/> at <paramref name="position"/> seconds in (wrapped into the sound's length).</summary>
    public async Task PlayAsync(string path, double position = 0)
    {
        var current = ++transition;
        if (State == PlayerState.Playing && fader is not null)
        {
            await fader.FadeTo(0, 0.25);
            if (current != transition) return;
        }
        TearDown();

        LoopSource next;
        try
        {
            next = await LoadAsync(path, position);
        }
        catch
        {
            if (current == transition) SetState(PlayerState.Idle, null);
            throw;
        }
        if (current != transition)
        {
            next.Dispose();
            return;
        }

        source = next;
        fader = new FadeProvider(next) { Volume = volume };
        fader.SetGain(0);
        StartOutput();
        SetState(PlayerState.Playing, path);
        await fader.FadeTo(1, 0.6);
    }

    public async Task PauseAsync()
    {
        if (State != PlayerState.Playing || fader is null) return;
        var current = ++transition;
        SetState(PlayerState.Paused, CurrentPath);
        await fader.FadeTo(0, 0.35);
        if (current != transition) return;
        output?.Pause();
    }

    public async Task ResumeAsync()
    {
        if (State != PlayerState.Paused || fader is null) return;
        ++transition;
        if (output is null) StartOutput();
        else output.Play();
        SetState(PlayerState.Playing, CurrentPath);
        await fader.FadeTo(1, 0.5);
    }

    public async Task StopAsync(double fadeSeconds = 0.35)
    {
        var current = ++transition;
        var wasPlaying = State == PlayerState.Playing;
        SetState(PlayerState.Idle, null);
        if (wasPlaying && fader is not null)
        {
            await fader.FadeTo(0, fadeSeconds);
            if (current != transition) return;
        }
        TearDown();
    }

    /// <summary>Decodes a short loop ahead of time so the first press of play is instant.</summary>
    public void Preload(string path) => _ = Task.Run(async () =>
    {
        try { (await LoadAsync(path, 0)).Dispose(); } catch (Exception) { }
    });

    public void Forget(string path)
    {
        if (cachedLoop?.Path == path) cachedLoop = null;
    }

    // MARK: Engine

    async Task<LoopSource> LoadAsync(string path, double position)
    {
        if (cachedLoop is { } cached && cached.Path == path) return new MemoryLoop(cached, position);
        var duration = await Task.Run(() =>
        {
            using var reader = new AudioFileReader(path);
            return reader.TotalTime.TotalSeconds;
        });
        if (duration <= 0) throw new SeseragiException(SeseragiErrorKind.CannotDecode);
        if (duration <= LoopMath.MaximumInMemoryDuration)
        {
            var decoded = await Task.Run(() => DecodedLoop.Decode(path));
            cachedLoop = decoded;
            return new MemoryLoop(decoded, position);
        }
        return await Task.Run(() => new StreamLoop(path, position));
    }

    /// <summary>A fresh output always binds to the current default device.</summary>
    void StartOutput()
    {
        if (fader is null) return;
        var device = new WasapiOut(AudioClientShareMode.Shared, useEventSync: true, latency: 120);
        device.Init(new SampleToWaveProvider(fader));
        device.PlaybackStopped += (_, e) =>
        {
            // A device that disappears (headphones unplugged) stops the output with an error.
            if (e.Exception is null) return;
            LastOutputError = e.Exception;
            dispatcher.BeginInvoke(() => OutputStopped(e.Exception));
        };
        output = device;
        device.Play();
    }

    void TearDown()
    {
        var old = output;
        output = null;
        old?.Dispose();
        source?.Dispose();
        source = null;
        fader = null;
    }

    /// <summary>Switching to headphones and back fires several notifications; act once things settle.</summary>
    void ScheduleRebuild()
    {
        rebuildTimer?.Stop();
        rebuildTimer = new DispatcherTimer(TimeSpan.FromMilliseconds(300), DispatcherPriority.Normal, (_, _) =>
        {
            rebuildTimer?.Stop();
            RebuildOutput();
        }, dispatcher);
        rebuildTimer.Start();
    }

    /// <summary>A device that went away is worth a retry; one that fails again and again isn't.</summary>
    void OutputStopped(Exception error)
    {
        var now = DateTime.UtcNow;
        recentFailures.Enqueue(now);
        while (recentFailures.Count > 0 && now - recentFailures.Peek() > TimeSpan.FromSeconds(5)) recentFailures.Dequeue();
        if (recentFailures.Count < 3)
        {
            ScheduleRebuild();
            return;
        }
        recentFailures.Clear();
        ++transition;
        TearDown();
        SetState(PlayerState.Idle, null);
        OutputFailed?.Invoke(error);
    }

    void RebuildOutput()
    {
        if (fader is null) return;
        var old = output;
        output = null;
        try { old?.Dispose(); } catch (Exception) { }
        if (State == PlayerState.Playing)
        {
            try { StartOutput(); } catch (Exception) { ScheduleRebuild(); }
        }
        // Paused: ResumeAsync starts a fresh output on whatever is the default by then.
    }

    void SetState(PlayerState state, string? path)
    {
        State = state;
        CurrentPath = path;
        StateChanged?.Invoke();
    }

    public void Dispose()
    {
        devices.UnregisterEndpointNotificationCallback(watcher);
        TearDown();
        devices.Dispose();
    }

    sealed class DeviceWatcher(Action onDefaultChanged) : IMMNotificationClient
    {
        public void OnDefaultDeviceChanged(DataFlow flow, Role role, string defaultDeviceId)
        {
            if (flow == DataFlow.Render && role == Role.Multimedia) onDefaultChanged();
        }

        public void OnDeviceStateChanged(string deviceId, DeviceState newState) { }
        public void OnDeviceAdded(string pwstrDeviceId) { }
        public void OnDeviceRemoved(string deviceId) { }
        public void OnPropertyValueChanged(string pwstrDeviceId, PropertyKey key) { }
    }
}

/// <summary>Whether Media Foundation (or NAudio's own WAV/MP3/AIFF readers) can play a file.</summary>
public sealed class MediaFoundationProbe : IAudioProbe
{
    public double? PlayableDuration(string path)
    {
        try
        {
            using var reader = new AudioFileReader(path);
            var probe = new float[4096];
            if (reader.Read(probe, 0, probe.Length) <= 0) return null;
            var seconds = reader.TotalTime.TotalSeconds;
            return seconds > 0 ? seconds : null;
        }
        catch (Exception)
        {
            return null;
        }
    }
}
