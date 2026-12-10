using static Seseragi.Core.Dsp;

namespace Seseragi.Core;

/// <summary>
/// The layers built from real recordings. Textures are stitched from random slices of a few
/// recordings, crossfaded, so a 90-second loop never plays the same stretch twice in a row;
/// events are scattered like the synthesized ones, each a little different in pitch, level and
/// place. Instruments are retuned to the key.
/// </summary>
public static partial class SoundscapeRenderer
{
    static void RenderSampled(SoundscapeLayer layer, LayerCanvas c, ref SplitMix64 random, float d, float t, int key, SampleLibrary library)
    {
        var light = library.EntriesFor(layer, SampleKind.Bed, "light");
        var heavy = library.EntriesFor(layer, SampleKind.Bed, "heavy");
        switch (layer)
        {
            case SoundscapeLayer.Rain or SoundscapeLayer.Ocean or SoundscapeLayer.Fire:
                AddBlendedBeds(c, light, heavy, d, 1, ref random, library);
                Brighten(c, t);
                break;
            case SoundscapeLayer.Wind:
                AddBlendedBeds(c, light, heavy, d, 0.8f + 0.45f * t, ref random, library);
                break;
            case SoundscapeLayer.Stream or SoundscapeLayer.Birds or SoundscapeLayer.Crickets or SoundscapeLayer.WindChimes:
                AddBlendedBeds(c, light, heavy, d, 0.85f + 0.3f * t, ref random, library);
                break;
            case SoundscapeLayer.Thunder:
                ThunderSamples(c, ref random, d, t, library);
                break;
            case SoundscapeLayer.Leaves:
                LeavesSamples(c, ref random, d, t, library);
                break;
            case SoundscapeLayer.Bells or SoundscapeLayer.SingingBowl:
                StruckSamples(layer, c, ref random, d, t, key, library);
                break;
            case SoundscapeLayer.Guitar:
                GuitarSamples(c, ref random, d, t, key, library);
                break;
            case SoundscapeLayer.Drums:
                DrumSamples(c, ref random, d, t, library);
                break;
            case SoundscapeLayer.City:
                CitySamples(c, ref random, d, t, library);
                break;
        }
    }

    /// <summary>Evens the recorded layers out at the default settings.</summary>
    static float SampledTrim(SoundscapeLayer layer) => layer switch
    {
        SoundscapeLayer.Rain or SoundscapeLayer.Wind => 1.1f,
        SoundscapeLayer.Birds or SoundscapeLayer.Crickets => 1.4f,
        SoundscapeLayer.Leaves => 0.8f,
        SoundscapeLayer.Thunder => 1.2f,
        SoundscapeLayer.Bells or SoundscapeLayer.SingingBowl => 0.55f,
        SoundscapeLayer.Guitar => 0.3f,
        SoundscapeLayer.Drums => 0.35f,
        _ => 1,
    };

    // MARK: Textures

    /// <summary>Light and heavy recordings mixed by density, equal power, so the middle isn't quieter.</summary>
    static void AddBlendedBeds(LayerCanvas c, IReadOnlyList<SampleEntry> light, IReadOnlyList<SampleEntry> heavy, float d, float speed,
                               ref SplitMix64 random, SampleLibrary library)
    {
        if (light.Count == 0 || heavy.Count == 0)
        {
            AddBed(c, [.. light, .. heavy], 0.6f + 0.5f * d, speed, ref random, library);
        }
        else
        {
            AddBed(c, light, MathF.Cos(d * MathF.PI / 2), speed, ref random, library);
            AddBed(c, heavy, MathF.Sin(d * MathF.PI / 2), speed, ref random, library);
        }
    }

    /// <summary>
    /// Fills the whole bed with 8–16 second slices of random recordings at random places,
    /// overlapping by 1.5 seconds with equal-power crossfades. Mono recordings get a different
    /// slice on each side, which makes them wide.
    /// </summary>
    static void AddBed(LayerCanvas c, IReadOnlyList<SampleEntry> pool, float gain, float speed, ref SplitMix64 random, SampleLibrary library)
    {
        if (pool.Count == 0 || gain <= 0.001f) return;
        var lengths = pool.Select(library.Length).ToList();
        var overlap = (int)(1.5f * Rate);
        var position = 0;
        var first = true;
        while (position < c.BedCount)
        {
            var index = random.Int(0, pool.Count);
            var entry = pool[index];
            var sourceLength = (int)Math.Min(lengths[index], int.MaxValue);
            var segment = (int)(random.Uniform(8, 16) * Rate);
            var sourceFrames = (int)(segment * speed) + 4;
            if (sourceFrames > sourceLength - 8)
            {
                sourceFrames = sourceLength - 8;
                segment = (int)((sourceFrames - 4) / speed);
            }
            if (segment <= overlap * 2) return;

            var start = random.Int(0, Math.Max(sourceLength - sourceFrames, 1));
            if (library.Read(entry, start, sourceFrames) is not { } slice) return;
            var sliceRight = slice.Right;
            if (slice.IsMono)
            {
                var other = random.Int(0, Math.Max(sourceLength - sourceFrames, 1));
                sliceRight = library.Read(entry, other, sourceFrames)?.Left ?? slice.Right;
            }
            var left = Resample(slice.Left, speed, segment);
            var right = Resample(sliceRight, speed, segment);

            for (var k = 0; k < segment && position + k < c.BedCount; k++)
            {
                float envelope = 1;
                if (k < overlap && !first)
                {
                    envelope = MathF.Sin((k + 0.5f) / overlap * MathF.PI / 2);
                }
                else if (k >= segment - overlap)
                {
                    envelope = MathF.Cos((k - (segment - overlap) + 0.5f) / overlap * MathF.PI / 2);
                }
                c.BedL[position + k] += left[k] * envelope * gain;
                c.BedR[position + k] += right[k] * envelope * gain;
            }
            first = false;
            position += segment - overlap;
        }
    }

    /// <summary>Below the middle, darker (a lowpass down to 1.2 kHz); above it, airier (the lows thinned out a little and the level nudged up).</summary>
    static void Brighten(LayerCanvas c, float t)
    {
        if (t < 0.48f)
        {
            var cutoff = 1200 * MathF.Pow(18000f / 1200, t / 0.48f);
            Biquad filterL = new(Biquad.Kind.Lowpass, cutoff), filterR = new(Biquad.Kind.Lowpass, cutoff);
            for (var i = 0; i < c.BedCount; i++)
            {
                c.BedL[i] = filterL.Process(c.BedL[i]);
                c.BedR[i] = filterR.Process(c.BedR[i]);
            }
        }
        else if (t > 0.52f)
        {
            var amount = (t - 0.52f) / 0.48f;
            Biquad filterL = new(Biquad.Kind.Highpass, 40 + 260 * amount), filterR = new(Biquad.Kind.Highpass, 40 + 260 * amount);
            var lift = 1 + 0.4f * amount;
            for (var i = 0; i < c.BedCount; i++)
            {
                c.BedL[i] = filterL.Process(c.BedL[i]) * lift;
                c.BedR[i] = filterR.Process(c.BedR[i]) * lift;
            }
        }
    }

    // MARK: Events

    static void ThunderSamples(LayerCanvas c, ref SplitMix64 random, float d, float t, SampleLibrary library)
    {
        var close = library.EntriesFor(SoundscapeLayer.Thunder, SampleKind.Shot, "close");
        var distant = library.EntriesFor(SoundscapeLayer.Thunder, SampleKind.Shot, "distant");
        List<SampleEntry> all = [.. close, .. distant];
        if (all.Count == 0) return;

        // From the odd rumble (1.5 a minute) to a proper storm (10 a minute). Spread over the loop
        // with some jitter instead of at random, so there's never a long silent stretch.
        var strikes = random.EventCount((1.5f + 8.5f * d) / 60, c.Seconds, minimum: 1 + (int)(d * 2));
        var slot = (float)c.Period / strikes;
        for (var index = 0; index < strikes; index++)
        {
            var isClose = random.Chance(0.15f + 0.7f * t);
            var wanted = isClose ? close : distant;
            var pool = wanted.Count == 0 ? all : wanted;
            var sound = Resample(library.Shot(pool[random.Int(0, pool.Count)]), random.Uniform(0.88f, 1.05f));
            if (!isClose)
            {
                var muffle = new Biquad(Biquad.Kind.Lowpass, 1500 + 3000 * t);
                Filter(sound, ref muffle);
            }
            FadeOutEnd(sound);
            var onset = (int)((index + random.Uniform(0.1f, 0.9f)) * slot);
            c.Add(sound, onset, (isClose ? 1.3f : 1.1f) * random.Uniform(0.7f, 1), random.Uniform(-0.5f, 0.5f));
        }

        // In a real storm the sky keeps grumbling between strikes: low, far-off rolls underneath.
        if (d > 0.35f && distant.Count > 0)
        {
            var rolls = random.EventCount((d - 0.35f) * 12 / 60, c.Seconds);
            for (var n = 0; n < rolls; n++)
            {
                var sound = Resample(library.Shot(distant[random.Int(0, distant.Count)]), random.Uniform(0.75f, 0.9f));
                var far = new Biquad(Biquad.Kind.Lowpass, 450);
                Filter(sound, ref far);
                FadeOutEnd(sound, 1);
                c.Add(sound, random.Int(0, c.Period), random.Uniform(0.35f, 0.6f), random.Uniform(-0.8f, 0.8f));
            }
        }
    }

    static void LeavesSamples(LayerCanvas c, ref SplitMix64 random, float d, float t, SampleLibrary library)
    {
        AddBed(c, library.EntriesFor(SoundscapeLayer.Leaves, SampleKind.Bed), 0.15f + 0.45f * d, 1, ref random, library);
        Brighten(c, t);

        var shots = library.EntriesFor(SoundscapeLayer.Leaves, SampleKind.Shot);
        if (shots.Count == 0) return;
        var count = random.EventCount(0.1f + 0.9f * d, c.Seconds, minimum: 1);
        for (var n = 0; n < count; n++)
        {
            var sound = Resample(library.Shot(shots[random.Int(0, shots.Count)]), random.Uniform(0.9f, 1.12f) * (0.92f + 0.16f * t));
            // Only part of each recording, so the same rustle doesn't come back whole.
            var length = Math.Min(sound.Length, (int)(random.Uniform(1.5f, 5) * Rate));
            sound = sound[..length];
            FadeOutEnd(sound, 0.4f);
            c.Add(sound, random.Int(0, c.Period), random.Uniform(0.3f, 0.8f), random.Uniform(-0.85f, 0.85f));
        }
    }

    /// <summary>Bells and bowls: each recording snapped to the nearest note of the scale, and the tone slider moving which note that is by up to half an octave either way.</summary>
    static void StruckSamples(SoundscapeLayer layer, LayerCanvas c, ref SplitMix64 random, float d, float t, int key, SampleLibrary library)
    {
        var shots = library.EntriesFor(layer, SampleKind.Shot);
        if (shots.Count == 0) return;
        var rateOfStrikes = layer == SoundscapeLayer.Bells ? 0.02f + 0.2f * d : 0.015f + 0.08f * d;
        var strikes = random.EventCount(rateOfStrikes, c.Seconds, minimum: 1);
        for (var n = 0; n < strikes; n++)
        {
            var entry = shots[random.Int(0, shots.Count)];
            var samples = library.Shot(entry);
            var midi = MidiNote(entry, samples, library);
            var target = NearestScaleNote(midi + (t - 0.5f) * 10, key);
            var sound = Resample(samples, MathF.Pow(2, (target - midi) / 12));
            FadeOutEnd(sound, 0.5f);
            c.Add(sound, random.Int(0, c.Period), random.Uniform(0.7f, 1), random.Uniform(-0.4f, 0.4f));
        }
    }

    static void GuitarSamples(LayerCanvas c, ref SplitMix64 random, float d, float t, int key, SampleLibrary library)
    {
        var shots = library.EntriesFor(SoundscapeLayer.Guitar, SampleKind.Shot);
        if (shots.Count == 0) return;
        var notes = shots.Select(entry => (Entry: entry, Midi: MidiNote(entry, library.Shot(entry), library))).ToList();
        int[] steps = [0, 2, 4, 7, 9];

        void Pluck(int degree, int octave, float time, float gain, float pan)
        {
            var wrapped = ((degree % 5) + 5) % 5;
            float target = 12 * (octave + 1 + (degree - wrapped) / 5) + key + steps[wrapped];
            var nearest = notes.MinBy(note => MathF.Abs(note.Midi - target));
            var sound = Resample(library.Shot(nearest.Entry), MathF.Pow(2, (target - nearest.Midi) / 12));
            if (t < 0.5f)
            {
                var soften = new Biquad(Biquad.Kind.Lowpass, 1500 * MathF.Pow(8, t / 0.5f));
                Filter(sound, ref soften);
            }
            FadeOutEnd(sound, 0.3f);
            c.Add(sound, (int)(time * Rate), gain, pan);
        }

        var time = random.Uniform(0, 2);
        while (time < c.Seconds)
        {
            if (random.Chance(0.7f))
            {
                var count = random.Int(3, 7);
                var degree = random.Int(0, 6);
                var direction = random.Chance(0.5f) ? 1 : -1;
                var spacing = random.Uniform(0.25f, 0.5f) * (1.3f - 0.5f * d);
                for (var n = 0; n < count; n++)
                {
                    Pluck(degree, 3, time, random.Uniform(0.75f, 1), -0.3f + 0.06f * degree);
                    time += spacing * random.Uniform(0.9f, 1.1f);
                    degree = Math.Clamp(degree + direction * (random.Chance(0.25f) ? 2 : 1), 0, 10);
                }
            }
            else
            {
                var root = random.Int(0, 3);
                int[] strings = [root, root + 3, root + 5, root + 7];
                for (var s = 0; s < strings.Length; s++)
                {
                    Pluck(strings[s], 2, time + 0.03f * s, 0.7f, -0.2f + 0.13f * s);
                }
                time += 1.5f;
            }
            time += random.Uniform(0.5f, 1.5f) * (4.5f - 4 * d);
        }
    }

    static void DrumSamples(LayerCanvas c, ref SplitMix64 random, float d, float t, SampleLibrary library)
    {
        var low = library.EntriesFor(SoundscapeLayer.Drums, SampleKind.Shot, "low").Select(library.Shot).ToList();
        var high = library.EntriesFor(SoundscapeLayer.Drums, SampleKind.Shot, "high").Select(library.Shot).ToList();
        var shaker = library.EntriesFor(SoundscapeLayer.Drums, SampleKind.Shot, "shaker").Select(library.Shot).ToList();
        var pitch = 0.85f + 0.35f * t;
        var lowHits = low.Select(samples => Resample(samples, pitch)).ToList();
        var highHits = high.Select(samples => Resample(samples, pitch)).ToList();

        var bpm = 60 + 50 * d;
        var bars = Math.Max(1, (int)MathF.Round(c.Seconds * bpm / 60 / 4, MidpointRounding.AwayFromZero));
        var stepFrames = (double)c.Period / (bars * 8);

        // One bar's pattern on an eighth-note grid: the same sound for the same beat, so it
        // grooves instead of rattling.
        var patternLow = new int?[8];
        var patternHigh = new int?[8];
        if (lowHits.Count > 0)
        {
            patternLow[0] = 0;
            if (random.Chance(0.6f))
            {
                var step = random.Chance(0.5f) ? 3 : 5;
                patternLow[step] = random.Int(0, lowHits.Count);
            }
            if (random.Chance(0.3f)) patternLow[6] = 0;
        }
        if (highHits.Count > 0)
        {
            var main = random.Int(0, highHits.Count);
            for (var step = 0; step < 8; step++)
            {
                if (patternLow[step] is not null) continue;
                if (step == 2 || step == 6 ? random.Chance(0.9f) : random.Chance(0.15f + 0.35f * d))
                {
                    patternHigh[step] = step % 2 == 0 ? main : random.Int(0, highHits.Count);
                }
            }
        }

        for (var bar = 0; bar < bars; bar++)
        {
            for (var step = 0; step < 8; step++)
            {
                var onset = (int)((bar * 8 + step) * stepFrames) + (int)(random.Uniform(-0.005f, 0.005f) * Rate);
                var velocity = random.Uniform(0.8f, 1);
                var hitLow = patternLow[step];
                var hitHigh = patternHigh[step];
                if (bar % 4 == 3 && step > 0 && random.Chance(0.15f) && highHits.Count > 0)
                {
                    hitHigh = hitHigh is null ? random.Int(0, highHits.Count) : null;
                }
                if (hitLow is { } lowIndex) c.Add(lowHits[lowIndex], onset, velocity, 0);
                if (hitHigh is { } highIndex) c.Add(highHits[highIndex], onset, 0.75f * velocity * (step % 2 == 0 ? 1 : 0.7f), 0.25f);
                if (d > 0.3f && shaker.Count > 0)
                {
                    c.Add(shaker[(bar * 8 + step) % shaker.Count], onset, 0.25f * velocity * (step % 2 == 0 ? 1 : 0.6f), -0.35f);
                }
            }
        }
    }

    static void CitySamples(LayerCanvas c, ref SplitMix64 random, float d, float t, SampleLibrary library)
    {
        AddBlendedBeds(c, library.EntriesFor(SoundscapeLayer.City, SampleKind.Bed, "light"), library.EntriesFor(SoundscapeLayer.City, SampleKind.Bed, "heavy"),
                       d, 1, ref random, library);
        var cars = library.EntriesFor(SoundscapeLayer.City, SampleKind.Shot, "car");
        var horns = library.EntriesFor(SoundscapeLayer.City, SampleKind.Shot, "horn");
        var closeness = 0.45f + 0.55f * t;

        if (cars.Count > 0)
        {
            var count = random.EventCount(0.02f + 0.2f * d, c.Seconds);
            for (var n = 0; n < count; n++)
            {
                var sound = Resample(library.Shot(cars[random.Int(0, cars.Count)]), random.Uniform(0.93f, 1.07f));
                c.Add(sound, random.Int(0, c.Period), 0.35f * closeness * random.Uniform(0.5f, 1), random.Uniform(-0.6f, 0.6f));
            }
        }
        if (horns.Count > 0)
        {
            var count = random.EventCount(0.004f + 0.02f * d, c.Seconds);
            for (var n = 0; n < count; n++)
            {
                var sound = Resample(library.Shot(horns[random.Int(0, horns.Count)]), random.Uniform(0.95f, 1.05f));
                var distance = new Biquad(Biquad.Kind.Lowpass, 1500 + 3000 * t);
                Filter(sound, ref distance);
                c.Add(sound, random.Int(0, c.Period), 0.15f * closeness * random.Uniform(0.4f, 1), random.Uniform(-0.8f, 0.8f));
            }
        }

        // Farther away is duller, and a little quieter.
        var cutoff = 1500 * MathF.Pow(20000f / 1500, t);
        Biquad filterL = new(Biquad.Kind.Lowpass, cutoff), filterR = new(Biquad.Kind.Lowpass, cutoff);
        for (var i = 0; i < c.BedCount; i++)
        {
            c.BedL[i] = filterL.Process(c.BedL[i]) * closeness;
            c.BedR[i] = filterR.Process(c.BedR[i]) * closeness;
        }
    }

    // MARK: Helpers

    /// <summary>
    /// Varispeed with cubic interpolation: <paramref name="speed"/> 2 is an octave up and half as long.
    /// Always a new array, so callers may change it.
    /// </summary>
    public static float[] Resample(float[] input, float speed, int? count = null)
    {
        if (speed <= 0 || input.Length <= 3) return (float[])input.Clone();
        if (MathF.Abs(speed - 1) < 0.0005f && (count is null || count == input.Length)) return (float[])input.Clone();
        var length = count ?? (int)((input.Length - 3) / speed);
        var output = new float[Math.Max(length, 0)];
        var last = input.Length - 2;
        for (var i = 0; i < output.Length; i++)
        {
            var position = (double)i * speed;
            var index = (int)position;
            if (index < 1 || index >= last)
            {
                output[i] = index < input.Length ? input[index] : 0;
                continue;
            }
            var f = (float)(position - index);
            float y0 = input[index - 1], y1 = input[index], y2 = input[index + 1], y3 = input[index + 2];
            var a = -0.5f * y0 + 1.5f * y1 - 1.5f * y2 + 0.5f * y3;
            var b = y0 - 2.5f * y1 + 2 * y2 - 0.5f * y3;
            var c = -0.5f * y0 + 0.5f * y2;
            output[i] = ((a * f + b) * f + c) * f + y1;
        }
        return output;
    }

    static float MidiNote(SampleEntry entry, float[] samples, SampleLibrary library)
    {
        var hz = library.Pitch(entry, () => PitchEstimator.Estimate(samples) ?? 261.63f);
        return 69 + 12 * MathF.Log2(hz / 440);
    }

    /// <summary>The nearest note of the key's major pentatonic scale, as a MIDI number.</summary>
    public static float NearestScaleNote(float midi, int key)
    {
        int[] steps = [0, 2, 4, 7, 9];
        var baseNote = (int)MathF.Floor(midi);
        float best = baseNote;
        var distance = float.PositiveInfinity;
        for (var candidate = baseNote - 6; candidate <= baseNote + 6; candidate++)
        {
            var pitchClass = ((candidate - key) % 12 + 12) % 12;
            if (steps.Contains(pitchClass) && MathF.Abs(candidate - midi) < distance)
            {
                distance = MathF.Abs(candidate - midi);
                best = candidate;
            }
        }
        return best;
    }
}
