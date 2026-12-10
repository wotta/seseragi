using System.Text.Json;
using System.Text.Json.Serialization;

namespace Seseragi.Core;

/// <summary>
/// One thing you can switch on in the Sound Studio: built from the downloaded recordings, or
/// synthesized when those aren't there. The order is the order in the studio.
/// </summary>
public enum SoundscapeLayer
{
    Rain, Thunder, Wind, Ocean, Stream, Fire, Leaves, Birds, Crickets,
    WindChimes, Bells, SingingBowl, Guitar, Drums,
    City,
}

public enum SoundscapeGroup
{
    Nature, Instruments, Places,
}

public static class SoundscapeLayers
{
    public static readonly IReadOnlyList<SoundscapeLayer> All = Enum.GetValues<SoundscapeLayer>();

    /// <summary>The name in library.json and sounds.json: camelCase, like the Mac app's.</summary>
    public static string RawValue(this SoundscapeLayer layer)
    {
        var name = layer.ToString();
        return char.ToLowerInvariant(name[0]) + name[1..];
    }

    public static SoundscapeLayer? FromRawValue(string raw) =>
        All.Cast<SoundscapeLayer?>().FirstOrDefault(layer => layer!.Value.RawValue() == raw);

    public static SoundscapeGroup Group(this SoundscapeLayer layer) => layer switch
    {
        SoundscapeLayer.WindChimes or SoundscapeLayer.Bells or SoundscapeLayer.SingingBowl or SoundscapeLayer.Guitar or SoundscapeLayer.Drums
            => SoundscapeGroup.Instruments,
        SoundscapeLayer.City => SoundscapeGroup.Places,
        _ => SoundscapeGroup.Nature,
    };

    public static IEnumerable<SoundscapeLayer> Layers(this SoundscapeGroup group) => All.Where(layer => layer.Group() == group);

    public static string Title(this SoundscapeLayer layer) => layer switch
    {
        SoundscapeLayer.Rain => "Rain",
        SoundscapeLayer.Thunder => "Thunder",
        SoundscapeLayer.Wind => "Wind",
        SoundscapeLayer.Ocean => "Ocean Waves",
        SoundscapeLayer.Stream => "Stream",
        SoundscapeLayer.Fire => "Campfire",
        SoundscapeLayer.Leaves => "Falling Leaves",
        SoundscapeLayer.Birds => "Birds",
        SoundscapeLayer.Crickets => "Crickets",
        SoundscapeLayer.WindChimes => "Wind Chimes",
        SoundscapeLayer.Bells => "Temple Bells",
        SoundscapeLayer.SingingBowl => "Singing Bowl",
        SoundscapeLayer.Guitar => "Guitar",
        SoundscapeLayer.Drums => "Hand Drums",
        SoundscapeLayer.City => "City",
        _ => layer.ToString(),
    };

    /// <summary>What the second slider changes.</summary>
    public static string DensityLabel(this SoundscapeLayer layer) => layer switch
    {
        SoundscapeLayer.Rain => "Intensity",
        SoundscapeLayer.Thunder => "Storms",
        SoundscapeLayer.Wind => "Gusts",
        SoundscapeLayer.Ocean => "Waves",
        SoundscapeLayer.Stream => "Flow",
        SoundscapeLayer.Fire => "Crackle",
        SoundscapeLayer.Leaves => "Amount",
        SoundscapeLayer.Birds => "Activity",
        SoundscapeLayer.Crickets => "Crickets",
        SoundscapeLayer.WindChimes => "Breeze",
        SoundscapeLayer.Bells or SoundscapeLayer.SingingBowl => "Strikes",
        SoundscapeLayer.Guitar => "Notes",
        SoundscapeLayer.Drums => "Tempo",
        SoundscapeLayer.City => "Traffic",
        _ => "Density",
    };

    /// <summary>What the third slider changes.</summary>
    public static string ToneLabel(this SoundscapeLayer layer) => layer switch
    {
        SoundscapeLayer.Thunder or SoundscapeLayer.City => "Closeness",
        SoundscapeLayer.Rain or SoundscapeLayer.Ocean or SoundscapeLayer.Fire or SoundscapeLayer.Leaves or SoundscapeLayer.Guitar => "Brightness",
        _ => "Pitch",
    };

    /// <summary>Plays notes, so the key matters.</summary>
    public static bool IsTonal(this SoundscapeLayer layer) =>
        layer is SoundscapeLayer.WindChimes or SoundscapeLayer.Bells or SoundscapeLayer.SingingBowl or SoundscapeLayer.Guitar;

    /// <summary>Keeps each layer's randomness its own: changing one layer never reshuffles another.</summary>
    internal static ulong SeedSalt(this SoundscapeLayer layer) => unchecked((ulong)((int)layer + 1) * 0x9E3779B97F4A7C15);
}

public readonly record struct LayerSettings(bool IsOn = false, double Volume = 0.7, double Density = 0.5, double Tone = 0.5)
{
    public LayerSettings() : this(false) { }
}

/// <summary>
/// The recipe for a generated sound: which layers, how they're set, the key, and the seed that
/// fixes where every drop, chime and bird lands. Stored with the sound in library.json, in the
/// same shape as the Mac app's.
/// </summary>
[JsonConverter(typeof(SoundscapeJsonConverter))]
public sealed class Soundscape : IEquatable<Soundscape>
{
    readonly Dictionary<SoundscapeLayer, LayerSettings> layers = [];

    /// <summary>Semitones above C for the instruments, which play a major pentatonic scale.</summary>
    public int Key { get; set; }
    public uint Seed { get; set; }

    public Soundscape(uint? seed = null)
    {
        Seed = seed ?? RandomSeed();
    }

    public static uint RandomSeed() => (uint)Random.Shared.NextInt64(0, (long)uint.MaxValue + 1);

    public LayerSettings this[SoundscapeLayer layer]
    {
        get => layers.TryGetValue(layer, out var settings) ? settings : new LayerSettings();
        set => layers[layer] = value;
    }

    public IReadOnlyDictionary<SoundscapeLayer, LayerSettings> Layers => layers;

    /// <summary>Switched on and audible, in a fixed order.</summary>
    public IReadOnlyList<SoundscapeLayer> ActiveLayers =>
        SoundscapeLayers.All.Where(layer => this[layer].IsOn && this[layer].Volume > 0).ToList();

    public static readonly IReadOnlyList<string> KeyNames = ["C", "C♯", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B"];

    /// <summary>"Rain, Wind &amp; Wind Chimes", loudest first.</summary>
    public string SuggestedTitle
    {
        get
        {
            var names = ActiveLayers
                .OrderByDescending(layer => this[layer].Volume) // Stable: ties keep the studio's order.
                .Take(3)
                .Select(layer => layer.Title())
                .ToList();
            return names.Count switch
            {
                0 => "New Sound",
                1 => names[0],
                _ => string.Join(", ", names.Take(names.Count - 1)) + " & " + names[^1],
            };
        }
    }

    public Soundscape Clone()
    {
        var copy = new Soundscape(Seed) { Key = Key };
        foreach (var (layer, settings) in layers) copy.layers[layer] = settings;
        return copy;
    }

    public bool Equals(Soundscape? other) =>
        other is not null && Key == other.Key && Seed == other.Seed && SoundscapeLayers.All.All(layer => this[layer] == other[layer]);

    public override bool Equals(object? obj) => Equals(obj as Soundscape);

    public override int GetHashCode() => HashCode.Combine(Key, Seed, ActiveLayers.Count);
}

/// <summary>
/// <c>{"layers":{"rain":{"isOn":true,…}},"key":0,"seed":1}</c>. A layer from a newer version is
/// skipped instead of failing the whole library.json the recipe sits in.
/// </summary>
sealed class SoundscapeJsonConverter : JsonConverter<Soundscape>
{
    sealed class Raw
    {
        [JsonPropertyName("layers")] public Dictionary<string, RawLayer>? Layers { get; set; }
        [JsonPropertyName("key")] public int Key { get; set; }
        [JsonPropertyName("seed")] public uint Seed { get; set; }
    }

    sealed class RawLayer
    {
        [JsonPropertyName("isOn")] public bool IsOn { get; set; }
        [JsonPropertyName("volume")] public double Volume { get; set; } = 0.7;
        [JsonPropertyName("density")] public double Density { get; set; } = 0.5;
        [JsonPropertyName("tone")] public double Tone { get; set; } = 0.5;
    }

    static readonly JsonSerializerOptions Plain = new() { PropertyNameCaseInsensitive = true };

    public override Soundscape Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        var raw = JsonSerializer.Deserialize<Raw>(ref reader, Plain) ?? new Raw();
        var scape = new Soundscape(raw.Seed) { Key = raw.Key };
        foreach (var (name, layer) in raw.Layers ?? [])
        {
            if (SoundscapeLayers.FromRawValue(name) is { } known)
            {
                scape[known] = new LayerSettings(layer.IsOn, layer.Volume, layer.Density, layer.Tone);
            }
        }
        return scape;
    }

    public override void Write(Utf8JsonWriter writer, Soundscape value, JsonSerializerOptions options)
    {
        writer.WriteStartObject();
        writer.WriteStartObject("layers");
        foreach (var (layer, settings) in value.Layers.OrderBy(pair => pair.Key))
        {
            writer.WriteStartObject(layer.RawValue());
            writer.WriteBoolean("isOn", settings.IsOn);
            writer.WriteNumber("volume", settings.Volume);
            writer.WriteNumber("density", settings.Density);
            writer.WriteNumber("tone", settings.Tone);
            writer.WriteEndObject();
        }
        writer.WriteEndObject();
        writer.WriteNumber("key", value.Key);
        writer.WriteNumber("seed", value.Seed);
        writer.WriteEndObject();
    }
}

public sealed record SoundscapePreset(string Name, Soundscape Soundscape)
{
    static SoundscapePreset Make(string name, int key, params (SoundscapeLayer Layer, double Volume, double Density, double Tone)[] layers)
    {
        var scape = new Soundscape(1) { Key = key };
        foreach (var (layer, volume, density, tone) in layers) scape[layer] = new LayerSettings(true, volume, density, tone);
        return new SoundscapePreset(name, scape);
    }

    public static readonly IReadOnlyList<SoundscapePreset> All =
    [
        Make("Forest Rain", 0,
            (SoundscapeLayer.Rain, 0.8, 0.5, 0.45), (SoundscapeLayer.Leaves, 0.45, 0.3, 0.5), (SoundscapeLayer.Birds, 0.35, 0.2, 0.5), (SoundscapeLayer.Thunder, 0.55, 0.1, 0.25)),
        Make("Thunderstorm", 0,
            (SoundscapeLayer.Rain, 0.85, 0.85, 0.55), (SoundscapeLayer.Thunder, 0.9, 0.55, 0.65), (SoundscapeLayer.Wind, 0.55, 0.6, 0.4)),
        Make("Temple Garden", 2,
            (SoundscapeLayer.SingingBowl, 0.6, 0.3, 0.4), (SoundscapeLayer.Bells, 0.4, 0.15, 0.3), (SoundscapeLayer.Stream, 0.55, 0.4, 0.5), (SoundscapeLayer.Birds, 0.3, 0.2, 0.6)),
        Make("Porch at Dusk", 7,
            (SoundscapeLayer.WindChimes, 0.55, 0.35, 0.6), (SoundscapeLayer.Wind, 0.4, 0.3, 0.5), (SoundscapeLayer.Crickets, 0.5, 0.5, 0.5), (SoundscapeLayer.Leaves, 0.3, 0.2, 0.5)),
        Make("Campfire", 4,
            (SoundscapeLayer.Fire, 0.8, 0.5, 0.5), (SoundscapeLayer.Crickets, 0.4, 0.35, 0.45), (SoundscapeLayer.Guitar, 0.5, 0.3, 0.45), (SoundscapeLayer.Wind, 0.25, 0.2, 0.3)),
        Make("Seaside", 0,
            (SoundscapeLayer.Ocean, 0.85, 0.4, 0.5), (SoundscapeLayer.Wind, 0.4, 0.45, 0.6), (SoundscapeLayer.WindChimes, 0.25, 0.15, 0.4)),
        Make("City Rain", 0,
            (SoundscapeLayer.City, 0.65, 0.5, 0.4), (SoundscapeLayer.Rain, 0.7, 0.6, 0.6), (SoundscapeLayer.Thunder, 0.35, 0.1, 0.2)),
        Make("Lazy Afternoon", 9,
            (SoundscapeLayer.Drums, 0.5, 0.3, 0.4), (SoundscapeLayer.Guitar, 0.55, 0.4, 0.55), (SoundscapeLayer.Birds, 0.3, 0.3, 0.5), (SoundscapeLayer.Wind, 0.25, 0.3, 0.4)),
    ];
}
