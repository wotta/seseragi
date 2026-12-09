namespace Seseragi.Core;

/// <summary>The arithmetic behind seamless loops, kept apart from the audio output so it can be tested.</summary>
public static class LoopMath
{
    /// <summary>Anything longer streams from disk instead (a 10-hour rain video would need gigabytes of samples).</summary>
    public const double MaximumInMemoryDuration = 120;

    public static double CrossfadeDuration(double loopDuration) =>
        loopDuration < 2 ? 0 : Math.Min(1, loopDuration * 0.04);

    /// <summary>
    /// Blends the last <paramref name="fadeFrames"/> frames of interleaved <paramref name="samples"/> into the first
    /// ones (equal-power) and returns how many frames to keep: the tail is dropped, so the frame after the
    /// new end is, in effect, the old continuation of the end.
    /// </summary>
    public static int ApplySeamCrossfade(float[] samples, int channels, int fadeFrames)
    {
        var total = samples.Length / channels;
        var fade = Math.Min(fadeFrames, total / 4);
        if (fade <= 0) return total;

        var kept = total - fade;
        for (var i = 0; i < fade; i++)
        {
            var angle = (i + 0.5f) / fade * (MathF.PI / 2);
            var (rise, fall) = (MathF.Sin(angle), MathF.Cos(angle));
            for (var channel = 0; channel < channels; channel++)
            {
                var head = i * channels + channel;
                var tail = (kept + i) * channels + channel;
                samples[head] = samples[head] * rise + samples[tail] * fall;
            }
        }
        return kept;
    }

    /// <summary><paramref name="time"/> folded into 0..<paramref name="length"/>; 0 when the loop has no length.</summary>
    public static double Wrap(double time, double length)
    {
        if (length <= 0 || !double.IsFinite(time)) return 0;
        var remainder = time % length;
        return remainder < 0 ? remainder + length : remainder;
    }
}
