namespace Seseragi.Core;

public sealed class StereoBuffer(int count)
{
    public float[] Left { get; } = new float[count];
    public float[] Right { get; } = new float[count];
    public int Count => Left.Length;
}

/// <summary>
/// Makes a <see cref="Soundscape"/> into audio. Every render is exactly periodic: the last sample
/// runs straight into the first, so the result loops without a seam and without a crossfade.
/// A port of the Mac app's renderer, kept line for line close to it.
/// </summary>
public static partial class SoundscapeRenderer
{
    public const int SampleRate = 44_100;
    const float Rate = SampleRate;

    /// <summary>
    /// Length of a saved sound. Long enough that the scattered events don't sound like a loop,
    /// short enough to stay under <see cref="LoopMath.MaximumInMemoryDuration"/> and be looped from memory.
    /// </summary>
    public const double LoopDuration = 90;

    /// <summary>The whole mix, <paramref name="frames"/> long and periodic.</summary>
    public static StereoBuffer Render(Soundscape scape, int frames, SampleLibrary? library = null)
    {
        library ??= SampleLibrary.Shared;
        var parts = scape.ActiveLayers
            .Select(layer => (RenderLayer(layer, scape, frames, library), Gain(scape[layer].Volume)))
            .ToList();
        return Mix(parts, frames);
    }

    /// <summary>
    /// One layer at full volume (the volume is applied by <see cref="Mix"/>, so moving that slider needs
    /// no new render). Depends only on the layer's density and tone, the seed and, for instruments, the key.
    /// Real recordings when <paramref name="library"/> has them; the synthesizer otherwise.
    /// </summary>
    public static StereoBuffer RenderLayer(SoundscapeLayer layer, Soundscape scape, int frames, SampleLibrary? library)
    {
        var settings = scape[layer];
        var canvas = new LayerCanvas(frames);
        var random = new SplitMix64(unchecked(scape.Seed + layer.SeedSalt()));
        var d = (float)Math.Clamp(settings.Density, 0, 1);
        var t = (float)Math.Clamp(settings.Tone, 0, 1);
        var key = ((scape.Key % 12) + 12) % 12;
        if (library is not null && library.Has(layer))
        {
            RenderSampled(layer, canvas, ref random, d, t, key, library);
            return canvas.Folded(SampledTrim(layer));
        }
        switch (layer)
        {
            case SoundscapeLayer.Rain: Rain(canvas, ref random, d, t); break;
            case SoundscapeLayer.Thunder: Thunder(canvas, ref random, d, t); break;
            case SoundscapeLayer.Wind: Wind(canvas, ref random, d, t); break;
            case SoundscapeLayer.Ocean: Ocean(canvas, ref random, d, t); break;
            case SoundscapeLayer.Stream: Stream(canvas, ref random, d, t); break;
            case SoundscapeLayer.Fire: Fire(canvas, ref random, d, t); break;
            case SoundscapeLayer.Leaves: Leaves(canvas, ref random, d, t); break;
            case SoundscapeLayer.Birds: Birds(canvas, ref random, d, t); break;
            case SoundscapeLayer.Crickets: Crickets(canvas, ref random, d, t); break;
            case SoundscapeLayer.WindChimes: WindChimes(canvas, ref random, d, t, key); break;
            case SoundscapeLayer.Bells: Bells(canvas, ref random, d, t, key); break;
            case SoundscapeLayer.SingingBowl: SingingBowl(canvas, ref random, d, t, key); break;
            case SoundscapeLayer.Guitar: Guitar(canvas, ref random, d, t, key); break;
            case SoundscapeLayer.Drums: Drums(canvas, ref random, d, t); break;
            case SoundscapeLayer.City: City(canvas, ref random, d, t); break;
        }
        return canvas.Folded(Trim(layer));
    }

    /// <summary>
    /// Evens the layers out, so the same slider position sounds about as loud on each
    /// (measured at the default settings; sparse layers such as thunder are allowed to be quieter).
    /// </summary>
    static float Trim(SoundscapeLayer layer) => layer switch
    {
        SoundscapeLayer.Thunder => 1.3f,
        SoundscapeLayer.Ocean or SoundscapeLayer.Fire => 0.6f,
        SoundscapeLayer.Stream => 1.3f,
        SoundscapeLayer.Birds or SoundscapeLayer.Crickets => 2.5f,
        SoundscapeLayer.Bells => 0.7f,
        SoundscapeLayer.Guitar => 1.6f,
        SoundscapeLayer.Drums => 0.55f,
        SoundscapeLayer.City => 0.85f,
        _ => 1,
    };

    /// <summary>Slider position to gain: squared, so the lower half of the slider is usable.</summary>
    public static float Gain(double volume) => (float)(volume * volume * 1.5);

    /// <summary>Sums the layers and keeps the peaks in range with a soft limiter.</summary>
    public static StereoBuffer Mix(IReadOnlyList<(StereoBuffer Buffer, float Gain)> parts, int frames)
    {
        var output = new StereoBuffer(frames);
        foreach (var (buffer, gain) in parts)
        {
            if (gain <= 0 || buffer.Count != frames) continue;
            for (var i = 0; i < frames; i++)
            {
                output.Left[i] += buffer.Left[i] * gain;
                output.Right[i] += buffer.Right[i] * gain;
            }
        }
        for (var i = 0; i < frames; i++)
        {
            output.Left[i] = SoftClip(output.Left[i]);
            output.Right[i] = SoftClip(output.Right[i]);
        }
        return output;
    }

    static float SoftClip(float x)
    {
        const float threshold = 0.75f;
        var magnitude = MathF.Abs(x);
        if (magnitude <= threshold) return x;
        var over = (magnitude - threshold) / (1 - threshold);
        return MathF.CopySign(threshold + (1 - threshold) * MathF.Tanh(over), x);
    }

    // MARK: Writing

    /// <summary>
    /// Writes a 16-bit WAV of <paramref name="duration"/> seconds that loops perfectly through the
    /// player. That one crossfades the last second into the first and drops it, so the file carries
    /// the periodic render with its first second split over both ends: sin² + cos² puts it back.
    /// </summary>
    public static void WriteLoop(Soundscape scape, string path, double duration = LoopDuration, SampleLibrary? library = null)
    {
        var total = (int)(duration * SampleRate);
        var fadeFrames = (int)(LoopMath.CrossfadeDuration((double)total / SampleRate) * SampleRate);
        var fade = Math.Min(fadeFrames, total / 4);
        var period = total - fade;
        var loop = Render(scape, period, library);

        var left = new float[total];
        var right = new float[total];
        foreach (var (source, output) in new[] { (loop.Left, left), (loop.Right, right) })
        {
            Array.Copy(source, fade, output, fade, period - fade);
            for (var i = 0; i < fade; i++)
            {
                var angle = (i + 0.5f) / fade * (MathF.PI / 2);
                output[i] = source[i] * MathF.Sin(angle);
                output[period + i] = source[i] * MathF.Cos(angle);
            }
        }
        Wav.WriteStereo16(path, left, right, SampleRate);
    }
}

/// <summary>
/// Where a layer draws. Continuous textures (rain hiss, wind) go on the bed, which runs a little
/// past the end and is crossfaded back into the start. Events (a chime, a car) are added
/// circularly, so one that rings past the end simply continues at the start.
/// </summary>
sealed class LayerCanvas
{
    const float Rate = SoundscapeRenderer.SampleRate;

    public readonly int Period;
    public readonly int Tail;
    public readonly float[] BedL, BedR, EventL, EventR;

    public LayerCanvas(int period)
    {
        Period = period;
        Tail = Math.Min((int)(2 * Rate), period / 4);
        BedL = new float[period + Tail];
        BedR = new float[period + Tail];
        EventL = new float[period];
        EventR = new float[period];
    }

    public int BedCount => Period + Tail;
    public float Seconds => Period / Rate;

    public void Add(float[] mono, int onset, float gain, float pan)
    {
        var (l, r) = Dsp.PanGains(pan);
        AddWrapped(mono, gain * l, EventL, onset);
        AddWrapped(mono, gain * r, EventR, onset);
    }

    public void Add(float[] left, float[] right, int onset, float gain)
    {
        AddWrapped(left, gain, EventL, onset);
        AddWrapped(right, gain, EventR, onset);
    }

    static void AddWrapped(float[] source, float gain, float[] destination, int onset)
    {
        var n = destination.Length;
        if (n <= 0 || gain == 0) return;
        var length = Math.Min(source.Length, n);
        var start = ((onset % n) + n) % n;
        var offset = 0;
        while (offset < length)
        {
            var run = Math.Min(length - offset, n - start);
            for (var k = 0; k < run; k++) destination[start + k] += source[offset + k] * gain;
            offset += run;
            start = 0;
        }
    }

    /// <summary>The bed's overhang crossfaded into its start (equal power, the textures are noise-like and uncorrelated), plus the events.</summary>
    public StereoBuffer Folded(float gain = 1)
    {
        var output = new StereoBuffer(Period);
        for (var i = 0; i < Period; i++)
        {
            output.Left[i] = (BedL[i] + EventL[i]) * gain;
            output.Right[i] = (BedR[i] + EventR[i]) * gain;
        }
        for (var i = 0; i < Tail; i++)
        {
            var angle = (i + 0.5f) / Tail * (MathF.PI / 2);
            var fadeIn = MathF.Sin(angle);
            var fadeOut = MathF.Cos(angle);
            output.Left[i] = (BedL[i] * fadeIn + BedL[Period + i] * fadeOut + EventL[i]) * gain;
            output.Right[i] = (BedR[i] * fadeIn + BedR[Period + i] * fadeOut + EventR[i]) * gain;
        }
        return output;
    }
}

/// <summary>The building blocks the layers are made of.</summary>
static class Dsp
{
    public const float Rate = SoundscapeRenderer.SampleRate;

    /// <summary>Equal-power pan, unity at the centre.</summary>
    public static (float L, float R) PanGains(float pan)
    {
        var angle = (Math.Clamp(pan, -1, 1) + 1) * MathF.PI / 4;
        return (MathF.Cos(angle) * 1.414f, MathF.Sin(angle) * 1.414f);
    }

    /// <summary>
    /// Adds <c>amplitude · e^(-t/decay) · sin(2πft)</c> to <paramref name="buffer"/> with a two-multiply
    /// recurrence instead of a sine per sample. Partials above the audible band are skipped, not aliased.
    /// </summary>
    public static void AddDecayingSine(float[] buffer, float frequency, float amplitude, float decay, int start = 0)
    {
        if (frequency <= 0 || frequency >= Rate * 0.45f || amplitude <= 0 || decay <= 0) return;
        var w = 2 * Math.PI * frequency / Rate;
        var r = Math.Exp(-1 / ((double)decay * Rate));
        // Stop once it has decayed below -80 dB.
        var audible = (int)(decay * (double)Rate * Math.Log(amplitude / 1e-4));
        var end = Math.Min(buffer.Length, start + Math.Max(audible, 0));
        if (end <= start) return;
        var c1 = 2 * r * Math.Cos(w);
        var c2 = r * r;
        // y[n] = A·rⁿ·sin(wn) obeys y[n] = c1·y[n-1] - c2·y[n-2], starting from y[0] = 0.
        var y2 = 0.0;
        var y1 = amplitude * r * Math.Sin(w);
        if (start + 1 < end) buffer[start + 1] += (float)y1;
        for (var n = start + 2; n < end; n++)
        {
            var y = c1 * y1 - c2 * y2;
            buffer[n] += (float)y;
            y2 = y1;
            y1 = y;
        }
    }

    /// <summary>Frequency of a major-pentatonic degree; degrees past 4 climb into the next octave.</summary>
    public static float Pentatonic(int key, int octave, int degree)
    {
        int[] steps = [0, 2, 4, 7, 9];
        var wrapped = ((degree % 5) + 5) % 5;
        var octaveShift = (degree - wrapped) / 5;
        var midi = 12 * (octave + octaveShift + 1) + key + steps[wrapped];
        return 440 * MathF.Pow(2, (midi - 69) / 12f);
    }

    /// <summary>Short linear fade at the end of an event buffer, so a truncated tail never clicks.</summary>
    public static void FadeOutEnd(float[] buffer, float seconds = 0.05f)
    {
        var count = Math.Min(buffer.Length, (int)(seconds * Rate));
        if (count <= 0) return;
        var start = buffer.Length - count;
        for (var i = 0; i < count; i++) buffer[start + i] *= 1 - (float)i / count;
    }

    public static void Filter(float[] samples, ref Biquad filter)
    {
        for (var k = 0; k < samples.Length; k++) samples[k] = filter.Process(samples[k]);
    }
}

/// <summary>RBJ cookbook biquad.</summary>
struct Biquad
{
    public enum Kind { Lowpass, Highpass, Bandpass }

    readonly Kind kind;
    float b0, b1, b2, a1, a2;
    float z1, z2;

    public Biquad(Kind kind, float frequency, float q = 0.7071f)
    {
        this.kind = kind;
        b0 = 1;
        Set(frequency, q);
    }

    public void Set(float frequency, float q = 0.7071f)
    {
        var f = Math.Clamp(frequency, 10, Dsp.Rate * 0.45f);
        var w = 2 * MathF.PI * f / Dsp.Rate;
        var cw = MathF.Cos(w);
        var alpha = MathF.Sin(w) / (2 * Math.Max(q, 0.05f));
        var a0 = 1 + alpha;
        switch (kind)
        {
            case Kind.Lowpass:
                b0 = (1 - cw) / 2 / a0;
                b1 = (1 - cw) / a0;
                b2 = b0;
                break;
            case Kind.Highpass:
                b0 = (1 + cw) / 2 / a0;
                b1 = -(1 + cw) / a0;
                b2 = b0;
                break;
            case Kind.Bandpass:
                b0 = alpha / a0;
                b1 = 0;
                b2 = -alpha / a0;
                break;
        }
        a1 = -2 * cw / a0;
        a2 = (1 - alpha) / a0;
    }

    public float Process(float x)
    {
        var y = b0 * x + z1;
        z1 = b1 * x - a1 * y + z2;
        z2 = b2 * x - a2 * y;
        return y;
    }
}

/// <summary>One-pole lowpass, for gentle darkening.</summary>
struct Smoother(float cutoff)
{
    readonly float a = 1 - MathF.Exp(-2 * MathF.PI * cutoff / Dsp.Rate);
    float y;

    public float Process(float x)
    {
        y += a * (x - y);
        return y;
    }
}

/// <summary>Paul Kellet's refined pink noise filter, roughly ±1.</summary>
struct PinkNoise
{
    float b0, b1, b2, b3, b4, b5, b6;

    public float Next(ref SplitMix64 random)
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
        return pink * 0.2f;
    }
}

/// <summary>Leaky integrated white noise, roughly ±1.</summary>
struct BrownNoise
{
    float last;

    public float Next(ref SplitMix64 random)
    {
        last = (last + 0.02f * random.NextSigned()) / 1.02f;
        return last * 3.5f;
    }
}

/// <summary>A slow random wander in 0…1: a new target every <c>step</c> samples, eased in with a cosine.</summary>
struct Wander
{
    readonly int step;
    int position;
    float from, to;

    public Wander(float seconds, ref SplitMix64 random)
    {
        step = Math.Max((int)(seconds * Dsp.Rate), 1);
        position = random.Int(0, step);
        from = random.Unit();
        to = random.Unit();
    }

    public float Next(ref SplitMix64 random)
    {
        if (position >= step)
        {
            position = 0;
            from = to;
            to = random.Unit();
        }
        var x = (float)position / step;
        position++;
        return from + (to - from) * (0.5f - 0.5f * MathF.Cos(MathF.PI * x));
    }
}
