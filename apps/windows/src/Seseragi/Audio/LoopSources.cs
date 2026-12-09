using NAudio.Wave;
using Seseragi.Core;

namespace Seseragi.Audio;

/// <summary>A sound that never ends: once through, then from the top again, forever.</summary>
abstract class LoopSource : ISampleProvider, IDisposable
{
    public abstract WaveFormat WaveFormat { get; }
    public abstract long LengthFrames { get; }
    /// <summary>Frames into the current pass. Written by the audio thread.</summary>
    public abstract long PositionFrames { get; }
    public abstract int Read(float[] buffer, int offset, int count);
    public virtual void Dispose() { }

    public double Length => (double)LengthFrames / WaveFormat.SampleRate;
    public double Position => (double)PositionFrames / WaveFormat.SampleRate;
}

/// <summary>
/// Short sounds are decoded into memory and looped sample-accurately. Most clips weren't cut to loop,
/// so the end is crossfaded into the start to hide the seam.
/// </summary>
sealed class MemoryLoop : LoopSource
{
    readonly DecodedLoop loop;
    long position;

    public MemoryLoop(DecodedLoop loop, double startSeconds)
    {
        this.loop = loop;
        var start = (long)(LoopMath.Wrap(startSeconds, (double)loop.Frames / loop.Format.SampleRate) * loop.Format.SampleRate);
        position = Math.Clamp(start, 0, Math.Max(loop.Frames - 1, 0));
    }

    public override WaveFormat WaveFormat => loop.Format;
    public override long LengthFrames => loop.Frames;
    public override long PositionFrames => Interlocked.Read(ref position);

    public override int Read(float[] buffer, int offset, int count)
    {
        var channels = loop.Format.Channels;
        var written = 0;
        while (written < count && loop.Frames > 0)
        {
            var sampleIndex = (int)(position * channels);
            var available = loop.Frames * channels - sampleIndex;
            var chunk = (int)Math.Min(count - written, available);
            // Element by element: NAudio hands over a byte[] dressed up as a float[] (its WaveBuffer
            // trick), which Array.Copy rejects.
            var samples = loop.Samples;
            var target = offset + written;
            for (var i = 0; i < chunk; i++) buffer[target + i] = samples[sampleIndex + i];
            written += chunk;
            var next = position + chunk / channels;
            Interlocked.Exchange(ref position, next >= loop.Frames ? 0 : next);
        }
        return written;
    }
}

/// <summary>An interleaved float decode of a whole short file, seam already crossfaded. Cached between plays.</summary>
sealed record DecodedLoop(string Path, float[] Samples, long Frames, WaveFormat Format)
{
    public static DecodedLoop Decode(string path)
    {
        using var reader = new AudioFileReader(path);
        var format = reader.WaveFormat;
        var samples = new List<float>((int)(reader.TotalTime.TotalSeconds * format.SampleRate * format.Channels) + 4096);
        var buffer = new float[format.SampleRate * format.Channels];
        int read;
        while ((read = reader.Read(buffer, 0, buffer.Length)) > 0)
        {
            samples.AddRange(buffer.AsSpan(0, read));
        }
        var array = samples.ToArray();
        if (array.Length < format.Channels) throw new SeseragiException(SeseragiErrorKind.CannotDecode);
        var duration = (double)array.Length / format.Channels / format.SampleRate;
        var fadeFrames = (int)(LoopMath.CrossfadeDuration(duration) * format.SampleRate);
        var kept = LoopMath.ApplySeamCrossfade(array, format.Channels, fadeFrames);
        return new DecodedLoop(path, array, kept, WaveFormat.CreateIeeeFloatWaveFormat(format.SampleRate, format.Channels));
    }
}

/// <summary>Long files (10-hour rain videos) stream from disk and jump back to the start at the end.</summary>
sealed class StreamLoop : LoopSource
{
    readonly AudioFileReader reader;
    readonly long lengthFrames;
    long position;

    public StreamLoop(string path, double startSeconds)
    {
        reader = new AudioFileReader(path);
        lengthFrames = (long)(reader.TotalTime.TotalSeconds * reader.WaveFormat.SampleRate);
        var start = LoopMath.Wrap(startSeconds, reader.TotalTime.TotalSeconds);
        if (start > 0) reader.CurrentTime = TimeSpan.FromSeconds(start);
        position = (long)(start * reader.WaveFormat.SampleRate);
    }

    public override WaveFormat WaveFormat => reader.WaveFormat;
    public override long LengthFrames => lengthFrames;
    public override long PositionFrames => Interlocked.Read(ref position);

    public override int Read(float[] buffer, int offset, int count)
    {
        var channels = reader.WaveFormat.Channels;
        var written = 0;
        var restartedEmpty = false;
        while (written < count)
        {
            var read = reader.Read(buffer, offset + written, count - written);
            if (read > 0)
            {
                written += read;
                Interlocked.Add(ref position, read / channels);
                restartedEmpty = false;
                continue;
            }
            if (restartedEmpty) break; // An empty file: don't spin.
            reader.Position = 0;
            Interlocked.Exchange(ref position, 0);
            restartedEmpty = true;
        }
        return written;
    }

    public override void Dispose() => reader.Dispose();
}

/// <summary>
/// Volume and fades, applied per sample on the audio thread so they're smooth whatever the UI is doing.
/// Fades follow a smoothstep curve, like the Mac app's.
/// </summary>
sealed class FadeProvider(ISampleProvider source) : ISampleProvider
{
    readonly object gate = new();
    float from, to, gain;
    long fadeFrames, fadeDone;
    TaskCompletionSource? fadeFinished;

    public WaveFormat WaveFormat => source.WaveFormat;
    public float Volume { get; set; } = 1;

    public Task FadeTo(float target, double seconds)
    {
        lock (gate)
        {
            fadeFinished?.TrySetResult();
            from = gain;
            to = target;
            fadeFrames = Math.Max(1, (long)(seconds * WaveFormat.SampleRate));
            fadeDone = 0;
            fadeFinished = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            // The output may be paused, and then Read isn't called: don't wait for it forever.
            return Task.WhenAny(fadeFinished.Task, Task.Delay(TimeSpan.FromSeconds(seconds + 0.25)));
        }
    }

    public void SetGain(float value)
    {
        lock (gate)
        {
            from = to = gain = value;
            fadeFrames = fadeDone = 0;
            fadeFinished?.TrySetResult();
        }
    }

    public int Read(float[] buffer, int offset, int count)
    {
        var read = source.Read(buffer, offset, count);
        var channels = WaveFormat.Channels;
        lock (gate)
        {
            var volume = Volume;
            for (var frame = 0; frame < read / channels; frame++)
            {
                if (fadeDone < fadeFrames)
                {
                    fadeDone++;
                    var t = (float)fadeDone / fadeFrames;
                    gain = from + (to - from) * (t * t * (3 - 2 * t));
                    if (fadeDone == fadeFrames) fadeFinished?.TrySetResult();
                }
                var factor = gain * volume;
                for (var channel = 0; channel < channels; channel++) buffer[offset + frame * channels + channel] *= factor;
            }
        }
        return read;
    }
}
