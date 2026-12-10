namespace Seseragi.Core;

/// <summary>Writes the 16-bit PCM WAV files Seseragi makes itself (noise, Sound Studio mixes).</summary>
public static class Wav
{
    public static void WriteStereo16(string path, float[] left, float[] right, int sampleRate)
    {
        const int channels = 2;
        var frames = Math.Min(left.Length, right.Length);
        using var stream = File.Create(path);
        using var writer = new BinaryWriter(new BufferedStream(stream, 1 << 16));
        var dataBytes = frames * channels * 2;
        writer.Write("RIFF"u8);
        writer.Write(36 + dataBytes);
        writer.Write("WAVE"u8);
        writer.Write("fmt "u8);
        writer.Write(16);
        writer.Write((short)1); // PCM
        writer.Write((short)channels);
        writer.Write(sampleRate);
        writer.Write(sampleRate * channels * 2);
        writer.Write((short)(channels * 2));
        writer.Write((short)16);
        writer.Write("data"u8);
        writer.Write(dataBytes);
        for (var i = 0; i < frames; i++)
        {
            writer.Write(ToPcm(left[i]));
            writer.Write(ToPcm(right[i]));
        }
    }

    static short ToPcm(float sample) => (short)Math.Round(Math.Clamp(sample, -1f, 1f) * short.MaxValue);
}
