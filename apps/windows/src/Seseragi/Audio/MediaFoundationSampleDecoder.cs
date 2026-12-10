using NAudio.Wave;
using Seseragi.Core;

namespace Seseragi.Audio;

/// <summary>Reads the Sound Studio's AAC recordings with Media Foundation.</summary>
sealed class MediaFoundationSampleDecoder : ISampleDecoder
{
    public long Length(string path)
    {
        try
        {
            using var reader = new MediaFoundationReader(path);
            return (long)(reader.TotalTime.TotalSeconds * reader.WaveFormat.SampleRate);
        }
        catch (Exception)
        {
            return 0;
        }
    }

    public SampleSlice? Read(string path, long start, int? count)
    {
        try
        {
            using var reader = new MediaFoundationReader(path);
            var format = reader.WaveFormat;
            var channels = format.Channels;
            // The fetch script writes 44.1 kHz; anything else is read at its own rate (the pitch
            // would be off, but nothing breaks).
            if (start > 0) reader.CurrentTime = TimeSpan.FromSeconds((double)start / format.SampleRate);
            var provider = reader.ToSampleProvider();

            var wanted = count is { } frames ? (long)frames * channels : long.MaxValue;
            var interleaved = new List<float>(count is { } c ? c * channels : format.SampleRate * channels * 4);
            var buffer = new float[format.SampleRate * channels];
            while (interleaved.Count < wanted)
            {
                var read = provider.Read(buffer, 0, (int)Math.Min(buffer.Length, wanted - interleaved.Count));
                if (read <= 0) break;
                interleaved.AddRange(buffer.AsSpan(0, read));
            }

            var total = interleaved.Count / channels;
            if (total == 0) return null;
            var left = new float[total];
            if (channels == 1)
            {
                interleaved.CopyTo(0, left, 0, total);
                return new SampleSlice(left, left, IsMono: true);
            }
            var right = new float[total];
            for (var i = 0; i < total; i++)
            {
                left[i] = interleaved[i * channels];
                right[i] = interleaved[i * channels + 1];
            }
            return new SampleSlice(left, right, IsMono: false);
        }
        catch (Exception)
        {
            return null;
        }
    }
}
