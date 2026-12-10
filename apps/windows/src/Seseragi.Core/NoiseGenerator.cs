namespace Seseragi.Core;

public enum NoiseColor
{
    Brown, Pink, White,
}

public static class NoiseColors
{
    public static string Title(this NoiseColor color) => $"{color} Noise";
}

/// <summary>
/// Renders stereo noise to a 16-bit WAV file. 40 seconds with independent channels is long enough
/// that the repetition can't be heard, and the player crossfades the loop seam.
/// </summary>
public static class NoiseGenerator
{
    public const double Duration = 40;
    internal const int SampleRate = 44_100;
    const int Channels = 2;

    public static void Write(NoiseColor color, string path, ulong? seed = null)
    {
        var frames = (int)(Duration * SampleRate);
        var random = new SplitMix64(seed ?? (ulong)Random.Shared.NextInt64());
        var channels = new float[Channels][];
        for (var channel = 0; channel < Channels; channel++)
        {
            channels[channel] = new float[frames];
            Render(color, channels[channel], ref random);
        }

        Wav.WriteStereo16(path, channels[0], channels[1], SampleRate);
    }

    internal static void Render(NoiseColor color, float[] samples, ref SplitMix64 random)
    {
        switch (color)
        {
            case NoiseColor.White:
                for (var i = 0; i < samples.Length; i++) samples[i] = random.NextSigned() * 0.2f;
                break;
            case NoiseColor.Pink:
                // Paul Kellet's refined pink noise filter.
                float b0 = 0, b1 = 0, b2 = 0, b3 = 0, b4 = 0, b5 = 0, b6 = 0;
                for (var i = 0; i < samples.Length; i++)
                {
                    var white = random.NextSigned();
                    b0 = 0.99886f * b0 + white * 0.0555179f;
                    b1 = 0.99332f * b1 + white * 0.0750759f;
                    b2 = 0.96900f * b2 + white * 0.1538520f;
                    b3 = 0.86650f * b3 + white * 0.3104856f;
                    b4 = 0.55000f * b4 + white * 0.5329522f;
                    b5 = -0.7616f * b5 - white * 0.0168980f;
                    var pink = b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362f;
                    b6 = white * 0.115926f;
                    samples[i] = Math.Clamp(pink * 0.1f, -1f, 1f);
                }
                break;
            case NoiseColor.Brown:
                // Leaky integrator: integrated white noise that can't drift off.
                float last = 0;
                for (var i = 0; i < samples.Length; i++)
                {
                    last = (last + 0.02f * random.NextSigned()) / 1.02f;
                    samples[i] = Math.Clamp(last * 3.5f, -1f, 1f);
                }
                break;
        }
    }
}

internal struct SplitMix64(ulong seed)
{
    ulong state = seed;

    public ulong Next()
    {
        unchecked
        {
            state += 0x9E3779B97F4A7C15;
            var z = state;
            z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
            z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
            return z ^ (z >> 31);
        }
    }

    /// <summary>Uniform in -1…1.</summary>
    public float NextSigned() => (float)(Next() >> 40) / (1 << 24) * 2 - 1;

    /// <summary>Uniform in 0..&lt;1.</summary>
    public float Unit() => (float)(Next() >> 40) / (1 << 24);

    /// <summary>Uniform in <paramref name="low"/>…<paramref name="high"/>.</summary>
    public float Uniform(float low, float high) => low + (high - low) * Unit();

    /// <summary>Uniform in <paramref name="low"/>..&lt;<paramref name="high"/>.</summary>
    public int Int(int low, int high) => low + (int)(Next() % (ulong)Math.Max(high - low, 1));

    public bool Chance(float probability) => Unit() < probability;

    /// <summary>How many events at <paramref name="perSecond"/> fit in <paramref name="seconds"/>, rounded at random so low rates still average out right.</summary>
    public int EventCount(float perSecond, float seconds, int minimum = 0)
    {
        var expected = Math.Max(perSecond * seconds, 0);
        var whole = (int)expected;
        return Math.Max(minimum, whole + (Chance(expected - whole) ? 1 : 0));
    }
}
