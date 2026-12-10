using System.Collections.Concurrent;
using System.Numerics;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Seseragi.Core;

public enum SampleKind
{
    /// <summary>A continuous texture, stitched into a loop from random slices.</summary>
    Bed,
    /// <summary>A single event, scattered over the loop.</summary>
    Shot,
}

public sealed record SampleEntry(string File, string Layer, SampleKind Kind, IReadOnlyList<string> Tags);

/// <summary>Frames read from a recording at 44.1 kHz. A mono file has the same array on both sides.</summary>
public sealed record SampleSlice(float[] Left, float[] Right, bool IsMono);

/// <summary>Decodes the recordings (AAC in .m4a). The app answers with Media Foundation; Core can't decode AAC itself.</summary>
public interface ISampleDecoder
{
    /// <summary>Length in frames at 44.1 kHz, or 0 when the file can't be read.</summary>
    long Length(string path);

    /// <summary><paramref name="count"/> frames from <paramref name="start"/> (everything when null), or null when the file can't be read.</summary>
    SampleSlice? Read(string path, long start, int? count);
}

/// <summary>
/// The Sound Studio's recordings: downloaded on first use (<see cref="SoundPack"/>), or
/// <c>assets/sounds</c> in the repository once <c>fetch-sounds.py</c> has run. <c>sounds.json</c>
/// says what each file is.
/// </summary>
public sealed class SampleLibrary
{
    readonly ISampleDecoder decoder;
    readonly ConcurrentDictionary<string, long> lengths = new();
    // Shared between libraries, so a reload doesn't decode everything again. Keyed by full path.
    static readonly ConcurrentDictionary<string, float[]> Shots = new();
    static readonly ConcurrentDictionary<string, float> Pitches = new();

    public string Directory { get; }
    public IReadOnlyList<SampleEntry> Entries { get; }

    SampleLibrary(string directory, IReadOnlyList<SampleEntry> entries, ISampleDecoder decoder)
    {
        Directory = directory;
        Entries = entries;
        this.decoder = decoder;
    }

    /// <summary>Reads <c>sounds.json</c> in <paramref name="directory"/>; null without one. Only files that are actually there count, so a half-fetched folder still works.</summary>
    public static SampleLibrary? Load(string directory, ISampleDecoder decoder)
    {
        var manifest = Path.Combine(directory, "sounds.json");
        if (!File.Exists(manifest)) return null;
        try
        {
            var raw = JsonSerializer.Deserialize<Manifest>(File.ReadAllText(manifest), Json.Options);
            var entries = (raw?.Sounds ?? [])
                .Where(sound => sound.File is not null && File.Exists(Path.Combine(directory, sound.File)))
                .Select(sound => new SampleEntry(sound.File!, sound.Layer ?? "", sound.Kind, sound.Tags ?? []))
                .ToList();
            return new SampleLibrary(directory, entries, decoder);
        }
        catch (Exception error) when (error is JsonException or IOException)
        {
            return null;
        }
    }

    sealed class Manifest
    {
        [JsonPropertyName("sounds")] public List<RawEntry>? Sounds { get; set; }
    }

    sealed class RawEntry
    {
        [JsonPropertyName("file")] public string? File { get; set; }
        [JsonPropertyName("layer")] public string? Layer { get; set; }
        [JsonPropertyName("kind")] public SampleKind Kind { get; set; }
        [JsonPropertyName("tags")] public List<string>? Tags { get; set; }
    }

    // MARK: The one in use

    static readonly object Gate = new();
    static ISampleDecoder? configuredDecoder;
    static SampleLibrary? shared;
    static bool searched;

    /// <summary>The recordings to use, or null before they're downloaded (the studio then synthesizes). Null until <see cref="Configure"/> gives a decoder.</summary>
    public static SampleLibrary? Shared
    {
        get
        {
            lock (Gate)
            {
                if (!searched)
                {
                    shared = Find();
                    searched = true;
                }
                return shared;
            }
        }
    }

    /// <summary>The app calls this once at startup with the platform's decoder.</summary>
    public static void Configure(ISampleDecoder decoder)
    {
        lock (Gate)
        {
            configuredDecoder = decoder;
            searched = false;
        }
    }

    /// <summary>Looks again, after <see cref="SoundPack"/> put new recordings in place.</summary>
    public static void Reload()
    {
        lock (Gate) searched = false;
    }

    /// <summary>
    /// <c>%SESERAGI_SOUNDS_DIR%</c>, then the downloaded pack, then the repository's <c>assets/sounds</c>
    /// (for a build run from the repository) once <c>fetch-sounds.py</c> has filled it.
    /// </summary>
    static SampleLibrary? Find()
    {
        if (configuredDecoder is not { } decoder) return null;
        var candidates = new List<string>();
        if (Environment.GetEnvironmentVariable("SESERAGI_SOUNDS_DIR") is { Length: > 0 } overridden) candidates.Add(overridden);
        candidates.Add(SoundPack.Directory(SoundStore.Standard()));
        for (var folder = new DirectoryInfo(AppContext.BaseDirectory); folder is not null; folder = folder.Parent)
        {
            var assets = Path.Combine(folder.FullName, "assets", "sounds");
            if (File.Exists(Path.Combine(assets, "sounds.json")))
            {
                candidates.Add(assets);
                break;
            }
        }
        return candidates.Select(candidate => Load(candidate, decoder)).FirstOrDefault(library => library is { Entries.Count: > 0 });
    }

    // MARK: Looking things up

    public IReadOnlyList<SampleEntry> EntriesFor(SoundscapeLayer layer, SampleKind kind, string? tag = null)
    {
        var name = layer.RawValue();
        return Entries.Where(entry => entry.Layer == name && entry.Kind == kind && (tag is null || entry.Tags.Contains(tag))).ToList();
    }

    public bool Has(SoundscapeLayer layer)
    {
        var name = layer.RawValue();
        return Entries.Any(entry => entry.Layer == name);
    }

    public string PathOf(SampleEntry entry) => Path.Combine(Directory, entry.File);

    // MARK: Reading

    /// <summary>A one-shot, decoded to mono (the left side). Kept in memory: they're short and reused a lot. Don't change the array.</summary>
    public float[] Shot(SampleEntry entry) =>
        Shots.GetOrAdd(PathOf(entry), path => decoder.Read(path, 0, null)?.Left ?? []);

    /// <summary>Frames in a file, at 44.1 kHz.</summary>
    public long Length(SampleEntry entry) => lengths.GetOrAdd(PathOf(entry), decoder.Length);

    /// <summary><paramref name="count"/> frames from <paramref name="start"/>. Textures are read like this per render instead of being held in memory.</summary>
    public SampleSlice? Read(SampleEntry entry, long start, int count) => decoder.Read(PathOf(entry), start, count);

    internal float Pitch(SampleEntry entry, Func<float> estimate) => Pitches.GetOrAdd(PathOf(entry), _ => estimate());
}

public static class PitchEstimator
{
    /// <summary>
    /// The strongest pitch in a struck or plucked sound, in Hz: the peak of a harmonic sum over
    /// the spectrum of the ring just after the attack. Bells may come out an octave low (the
    /// hum); that's fine, the pitch is only used to snap to a scale.
    /// </summary>
    public static float? Estimate(float[] samples, float sampleRate = SoundscapeRenderer.SampleRate)
    {
        const int log2n = 15;
        const int n = 1 << log2n;
        if (samples.Length <= 2048) return null;

        var peak = 0;
        for (var i = 1; i < samples.Length; i++)
        {
            if (MathF.Abs(samples[i]) > MathF.Abs(samples[peak])) peak = i;
        }
        var afterAttack = peak + (int)(0.04f * sampleRate);
        var start = Math.Min(afterAttack, Math.Max(samples.Length - 2048, 0));
        var available = Math.Min(n, samples.Length - start);
        var frame = new Complex[n];
        for (var i = 0; i < available; i++)
        {
            // Hann, like vDSP's denormalized window.
            var window = 0.5 * (1 - Math.Cos(2 * Math.PI * i / available));
            frame[i] = samples[start + i] * window;
        }
        Fft(frame);

        var magnitudes = new float[n / 2];
        for (var k = 0; k < magnitudes.Length; k++) magnitudes[k] = (float)frame[k].Magnitude;

        var binWidth = sampleRate / n;
        var low = (int)(65 / binWidth);
        var high = Math.Min((int)(1500 / binWidth), magnitudes.Length / 3 - 1);
        if (high <= low) return null;
        var best = low;
        float bestScore = 0;
        for (var k = low; k <= high; k++)
        {
            var score = magnitudes[k] + 0.6f * magnitudes[2 * k] + 0.4f * magnitudes[3 * k];
            if (score > bestScore)
            {
                bestScore = score;
                best = k;
            }
        }
        if (bestScore <= 0) return null;
        // Parabolic interpolation between bins.
        float a = magnitudes[best - 1], b = magnitudes[best], c = magnitudes[best + 1];
        var denominator = a - 2 * b + c;
        var offset = denominator == 0 ? 0 : 0.5f * (a - c) / denominator;
        return (best + Math.Clamp(offset, -0.5f, 0.5f)) * binWidth;
    }

    /// <summary>In-place iterative radix-2 FFT. The length must be a power of two.</summary>
    static void Fft(Complex[] data)
    {
        var n = data.Length;
        for (int i = 1, j = 0; i < n; i++)
        {
            var bit = n >> 1;
            for (; (j & bit) != 0; bit >>= 1) j ^= bit;
            j ^= bit;
            if (i < j) (data[i], data[j]) = (data[j], data[i]);
        }
        for (var length = 2; length <= n; length <<= 1)
        {
            var angle = -2 * Math.PI / length;
            var step = new Complex(Math.Cos(angle), Math.Sin(angle));
            for (var i = 0; i < n; i += length)
            {
                var w = Complex.One;
                for (var k = 0; k < length / 2; k++)
                {
                    var even = data[i + k];
                    var odd = data[i + k + length / 2] * w;
                    data[i + k] = even + odd;
                    data[i + k + length / 2] = even - odd;
                    w *= step;
                }
            }
        }
    }
}
