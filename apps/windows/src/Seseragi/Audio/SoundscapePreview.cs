using NAudio.CoreAudioApi;
using NAudio.Wave;
using NAudio.Wave.SampleProviders;
using Seseragi.Core;

namespace Seseragi.Audio;

/// <summary>
/// Plays a short loop of a <see cref="Soundscape"/> while you shape it. Every change re-renders only
/// the layers it touched (volume changes none: they're remixed from cache) and crossfades into the
/// new mix at the same point in the loop, so sliders feel live. Use it from the UI thread.
/// </summary>
public sealed class SoundscapePreview : Observable, IDisposable
{
    /// <summary>Shorter than a saved sound, so a change is heard right away.</summary>
    public const double Duration = 30;
    const int Frames = (int)(Duration * SoundscapeRenderer.SampleRate);

    readonly record struct LayerKey(SoundscapeLayer Layer, double Density, double Tone, int Key, uint Seed)
    {
        public static LayerKey Of(SoundscapeLayer layer, Soundscape scape) =>
            new(layer, scape[layer].Density, scape[layer].Tone, layer.IsTonal() ? scape.Key : 0, scape.Seed);
    }

    readonly Dictionary<LayerKey, StereoBuffer> cache = [];
    readonly PreviewMixer mixer = new();
    WasapiOut? output;
    CancellationTokenSource? renderCancellation;
    /// <summary>Bumped by play and stop, so work for an older session drops out.</summary>
    int session;
    bool isPlaying, isRendering;

    public bool IsPlaying { get => isPlaying; private set => Set(ref isPlaying, value); }
    public bool IsRendering { get => isRendering; private set => Set(ref isRendering, value); }

    public float Volume
    {
        get => mixer.Volume;
        set => mixer.Volume = value;
    }

    public void Play(Soundscape scape)
    {
        session++;
        IsPlaying = true;
        Render(scape.Clone(), TimeSpan.Zero);
    }

    /// <summary>Call on every change; renders shortly after the last one, so a dragged slider doesn't queue up a render per pixel.</summary>
    public void Update(Soundscape scape)
    {
        if (!IsPlaying) return;
        Render(scape.Clone(), TimeSpan.FromMilliseconds(120));
    }

    /// <summary>Forgets every rendered layer (the recordings changed) and, while playing, renders again.</summary>
    public void Refresh(Soundscape scape)
    {
        cache.Clear();
        if (IsPlaying) Play(scape);
    }

    public async void Stop()
    {
        if (!IsPlaying) return;
        var ending = ++session;
        IsPlaying = false;
        IsRendering = false;
        renderCancellation?.Cancel();
        cache.Clear();
        await mixer.FadeOut(0.3);
        if (ending != session) return;
        StopOutput();
        mixer.Clear();
    }

    // MARK: Rendering

    async void Render(Soundscape scape, TimeSpan delay)
    {
        renderCancellation?.Cancel();
        var cancellation = renderCancellation = new CancellationTokenSource();
        var token = cancellation.Token;
        var current = session;
        try
        {
            if (delay > TimeSpan.Zero) await Task.Delay(delay, token);
            if (token.IsCancellationRequested || current != session) return;
            IsRendering = true;

            var wanted = scape.ActiveLayers.Select(layer => LayerKey.Of(layer, scape)).ToList();
            var missing = wanted.Where(key => !cache.ContainsKey(key)).ToList();
            var library = SampleLibrary.Shared;
            var rendered = await Task.WhenAll(missing.Select(key =>
                Task.Run(() => (key, SoundscapeRenderer.RenderLayer(key.Layer, scape, Frames, library)), token)));
            if (token.IsCancellationRequested || current != session) return;
            foreach (var (key, buffer) in rendered) cache[key] = buffer;
            // Keep what each layer's current settings would need, also for layers switched off,
            // so switching one back on is instant.
            var keep = SoundscapeLayers.All.Select(layer => LayerKey.Of(layer, scape)).ToHashSet();
            foreach (var stale in cache.Keys.Where(key => !keep.Contains(key)).ToList()) cache.Remove(stale);

            var parts = wanted.Where(cache.ContainsKey)
                .Select(key => (cache[key], SoundscapeRenderer.Gain(scape[key.Layer].Volume)))
                .ToList();
            var mixed = await Task.Run(() => Interleave(SoundscapeRenderer.Mix(parts, Frames)), token);
            if (token.IsCancellationRequested || current != session) return;

            if (output is null) StartOutput();
            mixer.CrossfadeTo(mixed);
        }
        catch (OperationCanceledException)
        {
        }
        catch (Exception)
        {
            // No output device, say: there's nothing to preview on.
            if (current == session) Stop();
        }
        finally
        {
            if (current == session && renderCancellation == cancellation) IsRendering = false;
        }
    }

    static float[] Interleave(StereoBuffer buffer)
    {
        var samples = new float[buffer.Count * 2];
        for (var i = 0; i < buffer.Count; i++)
        {
            samples[i * 2] = buffer.Left[i];
            samples[i * 2 + 1] = buffer.Right[i];
        }
        return samples;
    }

    // MARK: Output

    void StartOutput()
    {
        var device = new WasapiOut(AudioClientShareMode.Shared, useEventSync: true, latency: 100);
        device.Init(new SampleToWaveProvider(mixer));
        device.PlaybackStopped += (_, e) =>
        {
            // New headphones or speakers: start again on whatever is the default now.
            if (e.Exception is null) return;
            System.Windows.Application.Current?.Dispatcher.BeginInvoke(() =>
            {
                if (!IsPlaying || output != device) return;
                StopOutput();
                try { StartOutput(); } catch (Exception) { Stop(); }
            });
        };
        output = device;
        device.Play();
    }

    void StopOutput()
    {
        var old = output;
        output = null;
        try { old?.Dispose(); } catch (Exception) { }
    }

    public void Dispose() => StopOutput();

    /// <summary>
    /// The loop being heard and, during a crossfade, the one taking over: both the same length and
    /// at the same position, so a change lands exactly where you are in the loop.
    /// </summary>
    sealed class PreviewMixer : ISampleProvider
    {
        readonly object gate = new();
        float[]? current, incoming;
        long position;
        long fadeFrames, fadeDone;
        /// <summary>The whole preview, for its fade in and out.</summary>
        float master = 1, masterFrom = 1, masterTo = 1;
        long masterFrames, masterDone;
        TaskCompletionSource? masterFinished;

        public WaveFormat WaveFormat { get; } = WaveFormat.CreateIeeeFloatWaveFormat(SoundscapeRenderer.SampleRate, 2);
        public float Volume { get; set; } = 0.6f;

        public void CrossfadeTo(float[] samples)
        {
            lock (gate)
            {
                if (current is null)
                {
                    // Nothing playing yet: fade in from silence.
                    current = samples;
                    incoming = null;
                    position = 0;
                    StartMasterFade(0, 1, 0.6);
                    return;
                }
                if (incoming is not null) current = incoming; // A crossfade under way: let the newest win.
                incoming = samples;
                fadeFrames = (long)(0.3 * SoundscapeRenderer.SampleRate);
                fadeDone = 0;
                if (masterTo < 1) StartMasterFade(master, 1, 0.3);
            }
        }

        public Task FadeOut(double seconds)
        {
            lock (gate)
            {
                StartMasterFade(master, 0, seconds);
                var finished = masterFinished!.Task;
                // The output may have stopped, and then Read isn't called: don't wait forever.
                return Task.WhenAny(finished, Task.Delay(TimeSpan.FromSeconds(seconds + 0.25)));
            }
        }

        public void Clear()
        {
            lock (gate)
            {
                current = incoming = null;
                position = 0;
            }
        }

        void StartMasterFade(float from, float to, double seconds)
        {
            masterFinished?.TrySetResult();
            master = masterFrom = from;
            masterTo = to;
            masterFrames = Math.Max(1, (long)(seconds * SoundscapeRenderer.SampleRate));
            masterDone = 0;
            masterFinished = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        }

        public int Read(float[] buffer, int offset, int count)
        {
            lock (gate)
            {
                var volume = Volume;
                for (var frame = 0; frame < count / 2; frame++)
                {
                    float left = 0, right = 0;
                    if (current is { } playing)
                    {
                        var frames = playing.Length / 2;
                        if (position >= frames) position = 0;
                        var index = (int)position * 2;
                        left = playing[index];
                        right = playing[index + 1];
                        if (incoming is { } next)
                        {
                            fadeDone++;
                            // Equal power, so the sum doesn't dip halfway through.
                            var angle = Math.Min(1f, (float)fadeDone / fadeFrames) * MathF.PI / 2;
                            var (rise, fall) = (MathF.Sin(angle), MathF.Cos(angle));
                            left = left * fall + next[index] * rise;
                            right = right * fall + next[index + 1] * rise;
                            if (fadeDone >= fadeFrames)
                            {
                                current = next;
                                incoming = null;
                            }
                        }
                        position++;
                    }
                    if (masterDone < masterFrames)
                    {
                        masterDone++;
                        var t = (float)masterDone / masterFrames;
                        master = masterFrom + (masterTo - masterFrom) * (t * t * (3 - 2 * t));
                        if (masterDone == masterFrames) masterFinished?.TrySetResult();
                    }
                    var gain = master * volume;
                    buffer[offset + frame * 2] = left * gain;
                    buffer[offset + frame * 2 + 1] = right * gain;
                }
            }
            return count;
        }
    }
}
