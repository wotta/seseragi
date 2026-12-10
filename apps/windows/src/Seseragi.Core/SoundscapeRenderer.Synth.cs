using static Seseragi.Core.Dsp;

namespace Seseragi.Core;

/// <summary>The synthesizer: every layer without recordings, used until they're downloaded.</summary>
public static partial class SoundscapeRenderer
{
    // MARK: Nature

    static void Rain(LayerCanvas c, ref SplitMix64 random, float d, float t)
    {
        // The hiss of countless far-off drops.
        PinkNoise pinkL = new(), pinkR = new();
        Biquad highL = new(Biquad.Kind.Highpass, 350), highR = new(Biquad.Kind.Highpass, 350);
        Biquad lowL = new(Biquad.Kind.Lowpass, 1600 + 7000 * t, 0.6f), lowR = new(Biquad.Kind.Lowpass, 1600 + 7000 * t, 0.6f);
        var swell = new Wander(4, ref random);
        var bedGain = 0.12f + 0.5f * d;
        for (var i = 0; i < c.BedCount; i++)
        {
            var g = bedGain * (0.75f + 0.25f * swell.Next(ref random));
            c.BedL[i] = lowL.Process(highL.Process(pinkL.Next(ref random))) * g;
            c.BedR[i] = lowR.Process(highR.Process(pinkR.Next(ref random))) * g;
        }

        // Single drops nearby: tiny filtered ticks.
        var drops = random.EventCount(6 + 80 * d, c.Seconds);
        for (var n = 0; n < drops; n++)
        {
            var length = (int)(random.Uniform(0.002f, 0.009f) * Rate);
            var filter = new Biquad(Biquad.Kind.Bandpass, random.Uniform(1500, 4500) * (0.7f + 0.6f * t), 2);
            var drop = new float[length + 220];
            for (var k = 0; k < drop.Length; k++)
            {
                var excite = k < length ? random.NextSigned() * MathF.Exp(-k / (length * 0.3f)) : 0;
                drop[k] = filter.Process(excite);
            }
            var near = random.Unit();
            c.Add(drop, random.Int(0, c.Period), 0.08f + 0.6f * near * near * near, random.Uniform(-0.9f, 0.9f));
        }

        // The odd drop into a puddle.
        var plinks = random.EventCount(0.5f + 4 * d, c.Seconds);
        for (var n = 0; n < plinks; n++)
        {
            var plink = new float[(int)(0.06f * Rate)];
            AddDecayingSine(plink, random.Uniform(1800, 4200), 1, 0.012f);
            c.Add(plink, random.Int(0, c.Period), random.Uniform(0.03f, 0.12f), random.Uniform(-0.8f, 0.8f));
        }
    }

    static void Thunder(LayerCanvas c, ref SplitMix64 random, float d, float t)
    {
        var strikes = random.EventCount((0.5f + 3 * d) / 60, c.Seconds, minimum: 1);
        for (var s = 0; s < strikes; s++)
        {
            var close = Math.Min(1, t * random.Uniform(0.6f, 1.25f));
            var seconds = random.Uniform(5, 9) + 3 * (1 - close);
            var length = Math.Min((int)(seconds * Rate), c.Period);

            // Rolls: overlapping swells of rumble, the first one the loudest.
            var rollCount = random.Int(3, 8);
            var rolls = new List<(float Time, float Amplitude, float Decay)> { (0, 1, random.Uniform(0.6f, 1.5f)) };
            for (var r = 1; r < rollCount; r++)
            {
                rolls.Add((random.Uniform(0.2f, seconds * 0.6f), random.Uniform(0.25f, 0.8f), random.Uniform(0.5f, 2)));
            }
            var attack = 0.02f + 0.25f * (1 - close);
            var startCutoff = 250 + 2200 * close;
            const float endCutoff = 90;

            BrownNoise noiseL = new(), noiseR = new();
            Biquad filterL = new(Biquad.Kind.Lowpass, startCutoff), filterR = new(Biquad.Kind.Lowpass, startCutoff);
            var left = new float[length];
            var right = new float[length];
            float envelope = 0;
            for (var k = 0; k < length; k++)
            {
                var time = k / Rate;
                if (k % 64 == 0)
                {
                    var cutoff = endCutoff + (startCutoff - endCutoff) * MathF.Exp(-time / (0.8f + seconds * 0.15f));
                    filterL.Set(cutoff);
                    filterR.Set(cutoff);
                    envelope = 0;
                    foreach (var roll in rolls)
                    {
                        if (time <= roll.Time) continue;
                        var dt = time - roll.Time;
                        envelope += roll.Amplitude * (1 - MathF.Exp(-dt / attack)) * MathF.Exp(-dt / roll.Decay);
                    }
                    envelope *= MathF.Exp(-time / seconds);
                }
                left[k] = filterL.Process(noiseL.Next(ref random)) * envelope;
                right[k] = filterR.Process(noiseR.Next(ref random)) * envelope;
            }

            // A close strike starts with a crack.
            if (close > 0.45f)
            {
                var crackFilter = new Biquad(Biquad.Kind.Highpass, 700);
                var crackLength = Math.Min((int)(0.25f * Rate), length);
                for (var k = 0; k < crackLength; k++)
                {
                    var sample = crackFilter.Process(random.NextSigned()) * MathF.Exp(-k / (0.04f * Rate)) * (close - 0.45f) * 1.6f;
                    left[k] += sample;
                    right[k] += sample * random.Uniform(0.7f, 1);
                }
            }
            FadeOutEnd(left, 0.5f);
            FadeOutEnd(right, 0.5f);
            c.Add(left, right, random.Int(0, c.Period), 1.4f * (0.5f + 0.5f * close));
        }
    }

    static void Wind(LayerCanvas c, ref SplitMix64 random, float d, float t)
    {
        PinkNoise pinkL = new(), pinkR = new();
        Biquad filterL = new(Biquad.Kind.Bandpass, 400, 1), filterR = new(Biquad.Kind.Bandpass, 400, 1);
        var gust = new Wander(7 - 5 * d, ref random);
        var driftL = new Wander(2.5f, ref random);
        var driftR = new Wander(2.5f, ref random);
        var baseFrequency = 160 + 420 * t;
        float ampL = 0, ampR = 0;
        for (var i = 0; i < c.BedCount; i++)
        {
            var raw = gust.Next(ref random);
            var sideL = driftL.Next(ref random);
            var sideR = driftR.Next(ref random);
            if (i % 32 == 0)
            {
                var g = raw * raw * (0.35f + 0.65f * d) + 0.1f * raw;
                var q = 0.7f + 3 * g;
                filterL.Set(baseFrequency * (0.7f + 1.6f * g) * (0.95f + 0.1f * sideL), q);
                filterR.Set(baseFrequency * (0.7f + 1.6f * g) * (0.95f + 0.1f * sideR), q);
                ampL = (0.25f + 1.6f * g) * (0.85f + 0.3f * sideL);
                ampR = (0.25f + 1.6f * g) * (0.85f + 0.3f * sideR);
            }
            c.BedL[i] = filterL.Process(pinkL.Next(ref random)) * ampL;
            c.BedR[i] = filterR.Process(pinkR.Next(ref random)) * ampR;
        }
    }

    static void Ocean(LayerCanvas c, ref SplitMix64 random, float d, float t)
    {
        // The swell of each wave at control rate (every 32 samples), then noise shaped by it.
        const int step = 32;
        var controlCount = c.BedCount / step + 2;
        var envelope = new float[controlCount];
        var meanWave = (14 - 8 * d) * Rate / step;
        var position = -(int)(random.Uniform(0, 1) * meanWave);
        while (position < controlCount)
        {
            var length = (int)(meanWave * random.Uniform(0.75f, 1.3f));
            var peak = random.Uniform(0.6f, 1);
            for (var k = 0; k < length; k++)
            {
                var index = position + k;
                if (index < 0 || index >= controlCount) continue;
                var x = (float)k / length;
                var shape = x < 0.4f ? 0.5f - 0.5f * MathF.Cos(MathF.PI * x / 0.4f) : MathF.Exp(-(x - 0.4f) * 4.5f);
                envelope[index] += peak * shape;
            }
            position += (int)(length * random.Uniform(0.65f, 0.95f));
        }

        PinkNoise pinkL = new(), pinkR = new();
        BrownNoise brownL = new(), brownR = new();
        Biquad filterL = new(Biquad.Kind.Lowpass, 500), filterR = new(Biquad.Kind.Lowpass, 500);
        var offset = (int)(0.3f * Rate) / step; // The right ear hears each wave a moment later.
        float eL = 0, eR = 0;
        for (var i = 0; i < c.BedCount; i++)
        {
            if (i % step == 0)
            {
                var k = i / step;
                eL = Math.Max(0.15f, Math.Min(envelope[k], 1.3f));
                eR = Math.Max(0.15f, Math.Min(envelope[Math.Max(k - offset, 0)], 1.3f));
                filterL.Set(250 + (700 + 3500 * t) * eL * eL);
                filterR.Set(250 + (700 + 3500 * t) * eR * eR);
            }
            var l = filterL.Process(pinkL.Next(ref random) + 0.5f * brownL.Next(ref random));
            var r = filterR.Process(pinkR.Next(ref random) + 0.5f * brownR.Next(ref random));
            c.BedL[i] = l * eL * 0.9f;
            c.BedR[i] = r * eR * 0.9f;
        }
    }

    static void Stream(LayerCanvas c, ref SplitMix64 random, float d, float t)
    {
        BrownNoise brownL = new(), brownR = new();
        PinkNoise pinkL = new(), pinkR = new();
        Biquad filterL = new(Biquad.Kind.Bandpass, 700 * (0.7f + 0.6f * t), 0.6f), filterR = new(Biquad.Kind.Bandpass, 760 * (0.7f + 0.6f * t), 0.6f);
        var burbleL = new Wander(0.2f, ref random);
        var burbleR = new Wander(0.23f, ref random);
        var bedGain = 0.25f + 0.5f * d;
        for (var i = 0; i < c.BedCount; i++)
        {
            var l = filterL.Process(0.6f * brownL.Next(ref random) + 0.4f * pinkL.Next(ref random));
            var r = filterR.Process(0.6f * brownR.Next(ref random) + 0.4f * pinkR.Next(ref random));
            c.BedL[i] = l * bedGain * (0.6f + 0.6f * burbleL.Next(ref random));
            c.BedR[i] = r * bedGain * (0.6f + 0.6f * burbleR.Next(ref random));
        }

        // Bubbles: a sine whose pitch rises as it decays.
        var bubbles = random.EventCount(25 + 220 * d, c.Seconds);
        for (var n = 0; n < bubbles; n++)
        {
            var f0 = random.Uniform(350, 1400) * (0.6f + 0.8f * t);
            var length = (int)(random.Uniform(0.006f, 0.03f) * Rate * 1.6f);
            var bubble = new float[length];
            float phase = 0;
            var attack = (int)(0.001f * Rate);
            for (var k = 0; k < length; k++)
            {
                var x = (float)k / length;
                phase += 2 * MathF.PI * f0 * (1 + 1.2f * x) / Rate;
                var env = MathF.Exp(-x * 5) * Math.Min(1, (float)k / attack);
                bubble[k] = MathF.Sin(phase) * env;
            }
            var loud = random.Unit();
            c.Add(bubble, random.Int(0, c.Period), 0.02f + 0.12f * loud * loud, random.Uniform(-0.8f, 0.8f));
        }
    }

    static void Fire(LayerCanvas c, ref SplitMix64 random, float d, float t)
    {
        BrownNoise brownL = new(), brownR = new();
        PinkNoise pinkL = new(), pinkR = new();
        Biquad roarL = new(Biquad.Kind.Lowpass, 180 + 220 * t), roarR = new(Biquad.Kind.Lowpass, 180 + 220 * t);
        Biquad hissL = new(Biquad.Kind.Highpass, 2500), hissR = new(Biquad.Kind.Highpass, 2500);
        var flickerL = new Wander(0.3f, ref random);
        var flickerR = new Wander(0.35f, ref random);
        for (var i = 0; i < c.BedCount; i++)
        {
            var fL = flickerL.Next(ref random);
            var fR = flickerR.Next(ref random);
            c.BedL[i] = roarL.Process(brownL.Next(ref random)) * 0.9f * (0.7f + 0.3f * fL)
                + hissL.Process(pinkL.Next(ref random)) * 0.06f * fL;
            c.BedR[i] = roarR.Process(brownR.Next(ref random)) * 0.9f * (0.7f + 0.3f * fR)
                + hissR.Process(pinkR.Next(ref random)) * 0.06f * fR;
        }

        // Crackles come in little bursts.
        var clusters = random.EventCount(0.8f + 9 * d, c.Seconds);
        for (var n = 0; n < clusters; n++)
        {
            var onset = random.Int(0, c.Period);
            var pan = random.Uniform(-0.6f, 0.6f);
            var count = random.Int(1, 7);
            for (var m = 0; m < count; m++)
            {
                var length = (int)(random.Uniform(0.0008f, 0.004f) * Rate);
                var filter = new Biquad(Biquad.Kind.Highpass, 1500 + 3500 * t);
                var crackle = new float[length + 60];
                for (var k = 0; k < crackle.Length; k++)
                {
                    crackle[k] = filter.Process(k < length ? random.NextSigned() * MathF.Exp(-k / (length * 0.35f)) : 0);
                }
                var loud = random.Unit();
                c.Add(crackle, onset + (int)(random.Uniform(0, 0.2f) * Rate), 0.1f + 0.9f * loud * loud * loud, pan + random.Uniform(-0.1f, 0.1f));
            }
        }

        // And now and then a pop from a knot in the wood.
        var pops = random.EventCount(0.1f + 0.6f * d, c.Seconds);
        for (var n = 0; n < pops; n++)
        {
            var length = (int)(random.Uniform(0.015f, 0.03f) * Rate);
            var filter = new Biquad(Biquad.Kind.Bandpass, random.Uniform(500, 1500) * (0.8f + 0.4f * t), 1.5f);
            var pop = new float[length];
            for (var k = 0; k < length; k++)
            {
                pop[k] = filter.Process(random.NextSigned() * MathF.Exp(-k / (length * 0.2f)));
            }
            c.Add(pop, random.Int(0, c.Period), random.Uniform(0.5f, 1.1f), random.Uniform(-0.5f, 0.5f));
        }
    }

    static void Leaves(LayerCanvas c, ref SplitMix64 random, float d, float t)
    {
        var rustles = random.EventCount(0.25f + 2.5f * d, c.Seconds, minimum: 1);
        for (var n = 0; n < rustles; n++)
        {
            var length = (int)(random.Uniform(0.12f, 0.8f) * Rate);
            var filter = new Biquad(Biquad.Kind.Bandpass, random.Uniform(2000, 5000) * (0.7f + 0.6f * t), 0.9f);
            var grainChance = random.Uniform(0.01f, 0.06f);
            var skew = random.Uniform(0.6f, 1.6f);
            float grain = 0;
            var rustle = new float[length];
            for (var k = 0; k < length; k++)
            {
                if (random.Chance(grainChance)) grain = random.Uniform(0.3f, 1);
                grain *= 0.985f;
                var x = MathF.Pow((float)k / length, skew);
                rustle[k] = filter.Process(random.NextSigned() * grain) * MathF.Pow(MathF.Sin(MathF.PI * x), 1.5f);
            }
            c.Add(rustle, random.Int(0, c.Period), random.Uniform(0.3f, 0.9f), random.Uniform(-0.85f, 0.85f));
        }
    }

    enum BirdShape { Up, Down, Arch, Trill }

    record struct Species(float Base, int ChirpsLow, int ChirpsHigh, float ChirpLength, float Gap, BirdShape Shape, float Depth, float Pan, float Distance);

    static void Birds(LayerCanvas c, ref SplitMix64 random, float d, float t)
    {
        var species = new Species[3];
        for (var s = 0; s < species.Length; s++)
        {
            var baseFrequency = random.Uniform(2200, 4600) * (0.7f + 0.6f * t);
            var chirpsLow = random.Int(1, 3);
            var chirpsHigh = random.Int(4, 9);
            var chirpLength = random.Uniform(0.04f, 0.16f);
            var gap = random.Uniform(0.04f, 0.2f);
            var shape = (BirdShape)random.Int(0, 4);
            var depth = random.Uniform(0.15f, 0.6f);
            var pan = random.Uniform(-0.8f, 0.8f);
            var distance = random.Unit();
            species[s] = new Species(baseFrequency, chirpsLow, chirpsHigh, chirpLength, gap, shape, depth, pan, distance);
        }

        var songs = random.EventCount(0.04f + 0.4f * d, c.Seconds, minimum: 1);
        for (var n = 0; n < songs; n++)
        {
            var bird = species[random.Int(0, species.Length)];
            var chirpCount = random.Int(bird.ChirpsLow, bird.ChirpsHigh);
            var chirpFrames = (int)(bird.ChirpLength * Rate);
            var gapFrames = (int)(bird.Gap * Rate);
            var song = new float[chirpCount * (chirpFrames + gapFrames) + chirpFrames];
            float phase = 0;
            for (var chirp = 0; chirp < chirpCount; chirp++)
            {
                var start = chirp * (chirpFrames + gapFrames);
                var length = (int)(chirpFrames * random.Uniform(0.85f, 1.15f));
                var pitch = bird.Base * random.Uniform(0.96f, 1.04f);
                for (var k = 0; k < length && start + k < song.Length; k++)
                {
                    var x = (float)k / length;
                    var f = bird.Shape switch
                    {
                        BirdShape.Up => pitch * (1 + bird.Depth * x),
                        BirdShape.Down => pitch * (1 + bird.Depth * (1 - x)),
                        BirdShape.Arch => pitch * (1 + bird.Depth * MathF.Sin(MathF.PI * x)),
                        _ => pitch * (1 + 0.12f * MathF.Sin(2 * MathF.PI * 32 * k / Rate)) * (1 + 0.3f * bird.Depth * x),
                    };
                    phase += 2 * MathF.PI * f / Rate;
                    var env = MathF.Sin(MathF.PI * x);
                    song[start + k] = (MathF.Sin(phase) + 0.15f * MathF.Sin(2 * phase)) * env * env;
                }
            }
            if (bird.Distance > 0.5f)
            {
                var muffle = new Smoother(7000 - 4000 * bird.Distance);
                for (var k = 0; k < song.Length; k++) song[k] = muffle.Process(song[k]);
            }
            var gain = random.Uniform(0.08f, 0.2f) * (1 - 0.6f * bird.Distance);
            c.Add(song, random.Int(0, c.Period), gain, bird.Pan + random.Uniform(-0.1f, 0.1f));
        }
    }

    static void Crickets(LayerCanvas c, ref SplitMix64 random, float d, float t)
    {
        var count = 1 + (int)(d * 7.99f);
        for (var n = 0; n < count; n++)
        {
            var carrier = random.Uniform(3800, 5000) * (0.8f + 0.4f * t);
            var interval = random.Uniform(0.45f, 1.1f);
            var pulses = random.Int(3, 6);
            var pulseLength = random.Uniform(0.010f, 0.016f);
            var pan = random.Uniform(-0.9f, 0.9f);
            var gain = random.Uniform(0.04f, 0.1f);
            var distance = random.Unit();

            var pulseFrames = (int)(pulseLength * Rate);
            var chirp = new float[pulses * pulseFrames * 2];
            float phase = 0;
            for (var k = 0; k < chirp.Length; k++)
            {
                phase += 2 * MathF.PI * carrier / Rate;
                var inPulse = k % (pulseFrames * 2);
                if (inPulse >= pulseFrames) continue;
                var env = MathF.Sin(MathF.PI * inPulse / pulseFrames);
                chirp[k] = (MathF.Sin(phase) + 0.2f * MathF.Sin(2 * phase)) * env;
            }
            if (distance > 0.6f)
            {
                var muffle = new Smoother(6000);
                for (var k = 0; k < chirp.Length; k++) chirp[k] = muffle.Process(chirp[k]) * 1.3f;
            }

            var time = random.Uniform(0, interval);
            while (time < c.Seconds)
            {
                c.Add(chirp, (int)(time * Rate), gain * random.Uniform(0.85f, 1) * (1 - 0.5f * distance), pan);
                time += interval * random.Uniform(0.96f, 1.04f);
                if (random.Chance(0.03f)) time += random.Uniform(2, 6); // Stops to listen.
            }
        }
    }

    // MARK: Instruments

    static void WindChimes(LayerCanvas c, ref SplitMix64 random, float d, float t, int key)
    {
        // Free-free bar partials: what makes a tube sound like a chime instead of a flute.
        float[] ratios = [1, 2.756f, 5.404f, 8.933f];
        float[] amplitudes = [1, 0.55f, 0.3f, 0.15f];
        float[] decays = [3.5f, 1.8f, 0.9f, 0.45f];
        var octave = 5 + Math.Min((int)(t * 3), 2);
        const int tubeCount = 5;
        var length = Math.Min((int)(5 * Rate), c.Period);

        var tubes = new List<float[]>();
        var pans = new List<float>();
        for (var tube = 0; tube < tubeCount; tube++)
        {
            var f = Pentatonic(key, octave, tube);
            var sound = new float[length];
            for (var index = 0; index < ratios.Length; index++)
            {
                var decay = decays[index] * random.Uniform(0.8f, 1.2f);
                AddDecayingSine(sound, f * ratios[index], amplitudes[index], decay);
                AddDecayingSine(sound, f * ratios[index] * 1.0015f, amplitudes[index] * 0.3f, decay * 0.8f);
            }
            for (var k = 0; k < (int)(0.0015f * Rate) && k < length; k++) sound[k] += random.NextSigned() * 0.3f;
            FadeOutEnd(sound);
            tubes.Add(sound);
            pans.Add(-0.6f + 1.2f * tube / (tubeCount - 1));
        }

        var gusts = random.EventCount(0.04f + 0.35f * d, c.Seconds, minimum: 1);
        for (var n = 0; n < gusts; n++)
        {
            var time = random.Int(0, c.Period) / Rate;
            var strikes = random.Int(1, 3 + (int)(6 * d));
            for (var s = 0; s < strikes; s++)
            {
                var tube = random.Int(0, tubeCount);
                c.Add(tubes[tube], (int)(time * Rate), 0.15f * random.Uniform(0.25f, 1), pans[tube]);
                time += random.Uniform(0.08f, 0.45f);
            }
        }
    }

    static void Bells(LayerCanvas c, ref SplitMix64 random, float d, float t, int key)
    {
        // Hum, prime, tierce, quint, nominal and upward: the partials of a cast bell.
        float[] ratios = [0.5f, 1, 1.19f, 1.5f, 2, 2.5f, 2.66f, 3.01f, 4.17f, 5.43f];
        float[] amplitudes = [0.5f, 0.6f, 0.45f, 0.2f, 0.65f, 0.25f, 0.2f, 0.18f, 0.1f, 0.06f];
        float[] decays = [12, 8, 6, 4, 4, 2.5f, 2, 1.6f, 1.1f, 0.7f];
        var octave = 3 + Math.Min((int)(t * 2), 1);
        var length = Math.Min((int)(12 * Rate), c.Period);
        int[] degrees = [0, 3, 1, 5];

        var notes = degrees.Select(degree =>
        {
            var f = Pentatonic(key, octave, degree);
            var sound = new float[length];
            for (var index = 0; index < ratios.Length; index++)
            {
                var brightness = index >= 4 ? 0.5f + t : 1;
                var amplitude = amplitudes[index] * brightness;
                AddDecayingSine(sound, f * ratios[index], amplitude, decays[index]);
                // A slightly detuned twin: the slow beating of a real bell.
                AddDecayingSine(sound, f * ratios[index] + 0.3f * (index + 1), amplitude * 0.5f, decays[index] * 0.9f);
            }
            FadeOutEnd(sound, 0.3f);
            return sound;
        }).ToList();

        var strikes = random.EventCount(0.02f + 0.2f * d, c.Seconds, minimum: 1);
        for (var n = 0; n < strikes; n++)
        {
            var onset = random.Int(0, c.Period);
            var note = random.Chance(0.5f) ? 0 : random.Int(0, notes.Count);
            c.Add(notes[note], onset, 0.3f * random.Uniform(0.6f, 1), random.Uniform(-0.4f, 0.4f));
            if (random.Chance(0.3f))
            {
                var answer = random.Int(0, notes.Count);
                c.Add(notes[answer], onset + (int)(random.Uniform(1.5f, 3) * Rate), 0.22f * random.Uniform(0.6f, 1), random.Uniform(-0.4f, 0.4f));
            }
        }
    }

    static void SingingBowl(LayerCanvas c, ref SplitMix64 random, float d, float t, int key)
    {
        float[] ratios = [1, 2.71f, 5.15f, 8.3f];
        float[] amplitudes = [1, 0.5f, 0.22f, 0.08f];
        float[] decays = [16, 9, 5, 2.5f];
        var octave = 3 + Math.Min((int)(t * 2), 1);
        var length = Math.Min((int)(20 * Rate), c.Period);

        // Each partial is a pair a hair apart, one leaning left and one right: the slow swirl.
        var bowls = new[] { 0, 3 }.Select(degree =>
        {
            var f = Pentatonic(key, octave, degree);
            var left = new float[length];
            var right = new float[length];
            for (var index = 0; index < ratios.Length; index++)
            {
                var beat = 0.6f + 0.4f * index;
                var low = f * ratios[index] - beat / 2;
                var high = f * ratios[index] + beat / 2;
                AddDecayingSine(left, low, amplitudes[index] * 0.7f, decays[index]);
                AddDecayingSine(left, high, amplitudes[index] * 0.3f, decays[index]);
                AddDecayingSine(right, low, amplitudes[index] * 0.3f, decays[index]);
                AddDecayingSine(right, high, amplitudes[index] * 0.7f, decays[index]);
            }
            FadeOutEnd(left, 0.5f);
            FadeOutEnd(right, 0.5f);
            return (Left: left, Right: right);
        }).ToList();

        var strikes = random.EventCount(0.015f + 0.08f * d, c.Seconds, minimum: 1);
        for (var n = 0; n < strikes; n++)
        {
            var bowl = bowls[random.Chance(0.7f) ? 0 : 1];
            var (left, right) = (bowl.Left, bowl.Right);
            if (random.Chance(0.3f))
            {
                // Played around the rim: it swells instead of starting with a strike.
                left = (float[])left.Clone();
                right = (float[])right.Clone();
                for (var k = 0; k < left.Length; k++)
                {
                    var swell = 1 - MathF.Exp(-k / (1.5f * Rate));
                    left[k] *= swell;
                    right[k] *= swell;
                }
            }
            c.Add(left, right, random.Int(0, c.Period), 0.28f * random.Uniform(0.7f, 1));
        }
    }

    /// <summary>Karplus-Strong: a burst of noise circulating in a tuned, slightly lossy delay line.</summary>
    static float[] Pluck(float frequency, float brightness, float seconds, ref SplitMix64 random)
    {
        var length = (int)(seconds * Rate);
        var delay = Rate / frequency - 0.5f;
        var whole = (int)delay;
        var fraction = delay - whole;
        if (fraction < 0.1f)
        {
            whole -= 1;
            fraction += 1;
        }
        var allpass = (1 - fraction) / (1 + fraction);
        var sustain = 2.5f + 2 * (1 - brightness);
        var loss = MathF.Pow(0.001f, 1 / (frequency * sustain));

        // The excitation: noise, darker for a softer pick.
        var excitation = new float[whole];
        var soften = new Smoother(1500 + 9000 * brightness);
        for (var k = 0; k < excitation.Length; k++) excitation[k] = soften.Process(random.NextSigned());
        var mean = excitation.Sum() / Math.Max(excitation.Length, 1);
        for (var k = 0; k < excitation.Length; k++) excitation[k] -= mean;

        var y = new float[length];
        float apIn = 0, apOut = 0;
        for (var n = 0; n < length; n++)
        {
            var value = n < whole ? excitation[n] : 0;
            if (n > whole)
            {
                var averaged = 0.5f * (y[n - whole] + y[n - whole - 1]);
                var shifted = allpass * averaged + apIn - allpass * apOut;
                apIn = averaged;
                apOut = shifted;
                value += loss * shifted;
            }
            y[n] = value;
        }
        var body = new Biquad(Biquad.Kind.Lowpass, 3000 + 4000 * brightness);
        Filter(y, ref body);
        FadeOutEnd(y, 0.2f);
        return y;
    }

    static void Guitar(LayerCanvas c, ref SplitMix64 random, float d, float t, int key)
    {
        var time = random.Uniform(0, 2);
        while (time < c.Seconds)
        {
            if (random.Chance(0.7f))
            {
                // A few notes picked up or down the scale.
                var count = random.Int(3, 7);
                var degree = random.Int(0, 6);
                var direction = random.Chance(0.5f) ? 1 : -1;
                var spacing = random.Uniform(0.22f, 0.45f) * (1.3f - 0.5f * d);
                for (var n = 0; n < count; n++)
                {
                    var f = Pentatonic(key, 3, degree);
                    var note = Pluck(f, t, 3.5f, ref random);
                    c.Add(note, (int)(time * Rate), 0.5f * random.Uniform(0.7f, 1), -0.3f + 0.06f * degree);
                    time += spacing * random.Uniform(0.9f, 1.1f);
                    degree = Math.Clamp(degree + direction * (random.Chance(0.25f) ? 2 : 1), 0, 10);
                }
            }
            else
            {
                // A slow strum of root, fifth, octave and third.
                var root = random.Int(0, 3);
                int[] strings = [root, root + 3, root + 5, root + 7];
                for (var s = 0; s < strings.Length; s++)
                {
                    var f = Pentatonic(key, 2, strings[s]);
                    var note = Pluck(f, t * 0.8f, 4, ref random);
                    c.Add(note, (int)((time + 0.025f * s) * Rate), 0.35f, -0.2f + 0.13f * s);
                }
                time += 1.5f;
            }
            time += random.Uniform(0.5f, 1.5f) * (4.5f - 4 * d);
        }
    }

    static void Drums(LayerCanvas c, ref SplitMix64 random, float d, float t)
    {
        // Fit a whole number of bars into the loop, so the beat never stumbles at the seam.
        var bpm = 60 + 50 * d;
        var bars = Math.Max(1, (int)MathF.Round(c.Seconds * bpm / 60 / 4, MidpointRounding.AwayFromZero));
        var steps = bars * 8;
        var stepFrames = (double)c.Period / steps;

        // Doum: a low drum whose pitch drops right after the hit.
        var low = 50 + 40 * t;
        var doum = new float[(int)(0.6f * Rate)];
        float phase = 0;
        var thump = new Biquad(Biquad.Kind.Lowpass, 200);
        for (var k = 0; k < doum.Length; k++)
        {
            var time = k / Rate;
            phase += 2 * MathF.PI * low * (1 + 1.2f * MathF.Exp(-time / 0.025f)) / Rate;
            var attack = Math.Min(1, time / 0.002f);
            doum[k] = (MathF.Sin(phase) * MathF.Exp(-time / 0.3f) + thump.Process(random.NextSigned()) * MathF.Exp(-time / 0.02f) * 0.6f) * attack;
        }

        // Tak: the bright slap on the rim.
        var tak = new float[(int)(0.25f * Rate)];
        AddDecayingSine(tak, 180 + 160 * t, 0.6f, 0.07f);
        var slap = new Biquad(Biquad.Kind.Bandpass, 2200, 1.2f);
        for (var k = 0; k < (int)(0.04f * Rate); k++)
        {
            tak[k] += slap.Process(random.NextSigned()) * MathF.Exp(-k / (0.012f * Rate)) * 1.2f;
        }

        var shaker = new float[(int)(0.09f * Rate)];
        var hiss = new Biquad(Biquad.Kind.Highpass, 6000);
        for (var k = 0; k < shaker.Length; k++)
        {
            var time = k / Rate;
            shaker[k] = hiss.Process(random.NextSigned()) * Math.Min(1, time / 0.015f) * MathF.Exp(-time / 0.03f);
        }

        // One bar's pattern on an eighth-note grid, varied a little bar by bar.
        var lowHits = new bool[8];
        var highHits = new bool[8];
        lowHits[0] = true;
        var second = random.Chance(0.5f) ? 3 : 5;
        lowHits[second] = random.Chance(0.6f);
        lowHits[6] = random.Chance(0.3f);
        for (var step = 0; step < 8; step++)
        {
            highHits[step] = step == 2 || step == 6 ? random.Chance(0.9f) : !lowHits[step] && random.Chance(0.15f + 0.35f * d);
        }
        var useShaker = d > 0.3f;

        for (var bar = 0; bar < bars; bar++)
        {
            var barLow = (bool[])lowHits.Clone();
            var barHigh = (bool[])highHits.Clone();
            if (bar % 4 == 3 && random.Chance(0.6f))
            {
                var step = random.Int(1, 8);
                barHigh[step] = !barHigh[step];
                barLow[step] = barLow[step] && !barHigh[step];
            }
            for (var step = 0; step < 8; step++)
            {
                var onset = (int)((bar * 8 + step) * stepFrames) + (int)(random.Uniform(-0.004f, 0.004f) * Rate);
                var velocity = random.Uniform(0.85f, 1);
                if (barLow[step]) c.Add(doum, onset, 0.75f * velocity, 0);
                if (barHigh[step]) c.Add(tak, onset, 0.45f * velocity * (step % 2 == 0 ? 1 : 0.7f), 0.25f);
                if (useShaker) c.Add(shaker, onset, 0.12f * velocity * (step % 2 == 0 ? 1 : 0.6f), -0.35f);
            }
        }
    }

    // MARK: Places

    struct Voice
    {
        public PinkNoise Noise;
        public Biquad Filter;
        public Wander Formant;
        public Wander Syllables;
        public float Pan;
    }

    static void City(LayerCanvas c, ref SplitMix64 random, float d, float t)
    {
        // The bed: traffic rumble, the wash of a city, and voices you can't quite make out.
        BrownNoise brownL = new(), brownR = new();
        PinkNoise pinkL = new(), pinkR = new();
        Biquad rumbleL = new(Biquad.Kind.Lowpass, 150), rumbleR = new(Biquad.Kind.Lowpass, 150);
        Biquad washL = new(Biquad.Kind.Bandpass, 500, 0.5f), washR = new(Biquad.Kind.Bandpass, 520, 0.5f);
        var traffic = new Wander(8, ref random);

        var voices = new Voice[4];
        for (var v = 0; v < voices.Length; v++)
        {
            var formant = new Wander(0.15f, ref random);
            var syllables = new Wander(0.09f, ref random);
            voices[v] = new Voice
            {
                Noise = new PinkNoise(),
                Filter = new Biquad(Biquad.Kind.Bandpass, 800, 2.5f),
                Formant = formant,
                Syllables = syllables,
                Pan = random.Uniform(-0.8f, 0.8f),
            };
        }
        var voicePans = voices.Select(voice => PanGains(voice.Pan)).ToArray();
        var murmur = 0.08f + 0.25f * t;
        float trafficLevel = 0;

        for (var i = 0; i < c.BedCount; i++)
        {
            if (i % 32 == 0) trafficLevel = 0.5f + 0.5f * traffic.Next(ref random);
            var l = rumbleL.Process(brownL.Next(ref random)) * 0.7f * trafficLevel * (0.4f + 0.6f * d);
            var r = rumbleR.Process(brownR.Next(ref random)) * 0.7f * trafficLevel * (0.4f + 0.6f * d);
            l += washL.Process(pinkL.Next(ref random)) * 0.25f;
            r += washR.Process(pinkR.Next(ref random)) * 0.25f;
            for (var v = 0; v < voices.Length; v++)
            {
                ref var voice = ref voices[v];
                var formant = voice.Formant.Next(ref random);
                var syllable = voice.Syllables.Next(ref random);
                if (i % 32 == 0) voice.Filter.Set(400 + 1400 * formant, 2.5f);
                var s = voice.Filter.Process(voice.Noise.Next(ref random)) * Math.Max(0, syllable - 0.35f) * 1.6f * murmur;
                l += s * voicePans[v].L;
                r += s * voicePans[v].R;
            }
            c.BedL[i] = l;
            c.BedR[i] = r;
        }

        // Cars going by, left to right or back, a little higher while they approach.
        var cars = random.EventCount(0.03f + 0.3f * d, c.Seconds, minimum: 1);
        for (var n = 0; n < cars; n++)
        {
            var seconds = random.Uniform(4, 9);
            var length = (int)(seconds * Rate);
            var center = length / 2f;
            var width = seconds * random.Uniform(0.08f, 0.15f) * Rate;
            var direction = random.Chance(0.5f) ? 1f : -1f;
            var engine = random.Uniform(45, 85);
            var tyres = new Biquad(Biquad.Kind.Bandpass, 700, 0.5f);
            var muffle = new Biquad(Biquad.Kind.Lowpass, 800 + 3000 * t);
            var noise = new PinkNoise();
            var left = new float[length];
            var right = new float[length];
            float phase = 0;
            for (var k = 0; k < length; k++)
            {
                var x = (k - center) / width;
                var envelope = 1 / (1 + x * x);
                phase += 2 * MathF.PI * engine * (1 - 0.05f * MathF.Tanh(x)) / Rate;
                var motor = MathF.Sin(phase) + 0.5f * MathF.Sin(2 * phase) + 0.25f * MathF.Sin(3 * phase);
                var s = muffle.Process(motor * 0.35f + tyres.Process(noise.Next(ref random)) * 2) * envelope;
                var (pl, pr) = PanGains(direction * MathF.Tanh(x * 0.8f) * 0.9f);
                left[k] = s * pl;
                right[k] = s * pr;
            }
            c.Add(left, right, random.Int(0, c.Period), 0.5f * random.Uniform(0.5f, 1) * (0.4f + 0.6f * t));
        }

        // A horn somewhere down the street.
        var horns = random.EventCount(0.005f + 0.03f * d, c.Seconds);
        for (var n = 0; n < horns; n++)
        {
            var f = random.Uniform(330, 440);
            var honk = random.Uniform(0.15f, 0.5f);
            var honks = random.Chance(0.4f) ? 2 : 1;
            var honkFrames = (int)(honk * Rate);
            var gapFrames = (int)(0.12f * Rate);
            var horn = new float[honks * (honkFrames + gapFrames)];
            var muffle = new Biquad(Biquad.Kind.Lowpass, 1800);
            float phase0 = 0, phase1 = 0;
            for (var k = 0; k < horn.Length; k++)
            {
                var inHonk = k % (honkFrames + gapFrames);
                phase0 += 2 * MathF.PI * f / Rate;
                phase1 += 2 * MathF.PI * f * 1.26f / Rate;
                float s = 0;
                if (inHonk < honkFrames)
                {
                    var env = Math.Min(1, inHonk / (0.01f * Rate)) * Math.Min(1, (honkFrames - inHonk) / (0.03f * Rate));
                    s = (Square(phase0) + Square(phase1)) * env;
                }
                horn[k] = muffle.Process(s);
            }
            c.Add(horn, random.Int(0, c.Period), random.Uniform(0.04f, 0.09f) * (0.3f + 0.7f * t), random.Uniform(-0.8f, 0.8f));
        }

        static float Square(float p) => MathF.Sin(p) + MathF.Sin(3 * p) / 3 + MathF.Sin(5 * p) / 5;
    }
}
