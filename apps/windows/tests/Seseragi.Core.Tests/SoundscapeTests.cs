using System.IO.Compression;
using System.Security.Cryptography;
using System.Text.Json;

namespace Seseragi.Core.Tests;

public class SoundscapeTests
{
    const int Frames = 4 * SoundscapeRenderer.SampleRate;

    public static IEnumerable<object[]> Layers => SoundscapeLayers.All.Select(layer => new object[] { layer });

    static Soundscape Only(SoundscapeLayer layer, uint seed = 7)
    {
        var scape = new Soundscape(seed);
        scape[layer] = new LayerSettings(true, 1, 0.5, 0.5);
        return scape;
    }

    [Theory]
    [MemberData(nameof(Layers))]
    public void SynthesizedLayersMakeSoundAndStayInRange(SoundscapeLayer layer)
    {
        var buffer = SoundscapeRenderer.Render(Only(layer), Frames, library: null);
        var samples = buffer.Left.Concat(buffer.Right).ToList();
        Assert.All(samples, s => Assert.True(float.IsFinite(s) && s is >= -1 and <= 1));
        Assert.Contains(samples, s => MathF.Abs(s) > 0.005f);
    }

    [Theory]
    [MemberData(nameof(Layers))]
    public void RecordedLayersMakeSoundAndStayFinite(SoundscapeLayer layer)
    {
        using var folder = new FakeRecordings();
        var buffer = SoundscapeRenderer.RenderLayer(layer, Only(layer), Frames, folder.Library);
        var samples = buffer.Left.Concat(buffer.Right).ToList();
        Assert.All(samples, s => Assert.True(float.IsFinite(s)));
        Assert.Contains(samples, s => MathF.Abs(s) > 0.005f);
    }

    [Fact]
    public void LibraryReadsTheManifestAndSkipsMissingFiles()
    {
        using var folder = new FakeRecordings();
        File.Delete(Path.Combine(folder.Path, "rain/light.m4a"));
        var library = SampleLibrary.Load(folder.Path, folder.Decoder)!;
        Assert.DoesNotContain(library.Entries, e => e.File == "rain/light.m4a");
        Assert.True(library.Has(SoundscapeLayer.Rain)); // The heavy one is still there.
        Assert.Single(library.EntriesFor(SoundscapeLayer.Thunder, SampleKind.Shot, "close"));
        Assert.Null(SampleLibrary.Load(Path.Combine(folder.Path, "nowhere"), folder.Decoder));
    }

    [Fact]
    public void PitchIsFoundAndSnappedToTheScale()
    {
        // A plucked-string-like tone at 220 Hz: fundamental plus decaying harmonics.
        var samples = Enumerable.Range(0, 44_100).Select(i =>
        {
            var t = i / 44_100f;
            return Enumerable.Range(1, 6).Sum(h => MathF.Sin(2 * MathF.PI * 220 * h * t) / h) * MathF.Exp(-t * 2);
        }).ToArray();
        var hz = PitchEstimator.Estimate(samples) ?? 0;
        Assert.True(MathF.Abs(hz - 220) < 2, $"estimated {hz}");
        // C major pentatonic: C D E G A. F (65) snaps to E (64).
        Assert.Equal(64, SoundscapeRenderer.NearestScaleNote(65, 0));
        Assert.Equal(69, SoundscapeRenderer.NearestScaleNote(70.4f, 0));
        // In D the scale is D E F♯ A B.
        Assert.Equal(66, SoundscapeRenderer.NearestScaleNote(66.2f, 2));
    }

    [Fact]
    public void VarispeedChangesLengthAndPitch()
    {
        var tone = Enumerable.Range(0, 44_100).Select(i => MathF.Sin(2 * MathF.PI * 440 * i / 44_100)).ToArray();
        var octaveUp = SoundscapeRenderer.Resample(tone, 2);
        Assert.InRange(octaveUp.Length, 22_047, 22_051);
        Assert.True(MathF.Abs((PitchEstimator.Estimate(octaveUp) ?? 0) - 880) < 4);
        // Unchanged speed still hands back a copy: callers filter it in place.
        Assert.NotSame(tone, SoundscapeRenderer.Resample(tone, 1));
    }

    [Fact]
    public void SameSeedSameSoundAndLayersDontDisturbEachOther()
    {
        var scape = Only(SoundscapeLayer.WindChimes);
        var first = SoundscapeRenderer.RenderLayer(SoundscapeLayer.WindChimes, scape, Frames, null);
        // Another layer and this one's volume don't touch this render.
        scape[SoundscapeLayer.Rain] = new LayerSettings(true, Density: 0.9);
        scape[SoundscapeLayer.WindChimes] = scape[SoundscapeLayer.WindChimes] with { Volume = 0.2 };
        Assert.Equal(first.Left, SoundscapeRenderer.RenderLayer(SoundscapeLayer.WindChimes, scape, Frames, null).Left);
        scape.Seed++;
        Assert.NotEqual(first.Left, SoundscapeRenderer.RenderLayer(SoundscapeLayer.WindChimes, scape, Frames, null).Left);
    }

    [Fact]
    public void SavedLoopPlaysBackAsTheSeamlessRender()
    {
        var path = System.IO.Path.Combine(System.IO.Path.GetTempPath(), $"seseragi-studio-{Guid.NewGuid()}.wav");
        try
        {
            var scape = Only(SoundscapeLayer.Wind);
            scape[SoundscapeLayer.Bells] = new LayerSettings(true, 0.8, 1, 0.5);
            SoundscapeRenderer.WriteLoop(scape, path, duration: 30);

            // The player crossfades the file's last second into its first and drops it; what's left
            // must be the periodic render itself, so the loop has no seam at all.
            var bytes = File.ReadAllBytes(path);
            var samples = new float[(bytes.Length - 44) / 2];
            for (var i = 0; i < samples.Length; i++) samples[i] = BitConverter.ToInt16(bytes, 44 + i * 2) / 32767f;
            var fade = (int)(LoopMath.CrossfadeDuration(30) * SoundscapeRenderer.SampleRate);
            var period = LoopMath.ApplySeamCrossfade(samples, 2, fade);
            Assert.Equal((30 - 1) * SoundscapeRenderer.SampleRate, period);

            var expected = SoundscapeRenderer.Render(scape, period);
            var worst = 0f;
            for (var i = 0; i < period; i++) worst = MathF.Max(worst, MathF.Abs(samples[i * 2] - expected.Left[i]));
            Assert.True(worst < 0.001f, $"largest difference {worst}");
        }
        finally
        {
            File.Delete(path);
        }
    }

    [Fact]
    public void RecipeSurvivesTheLibraryInTheMacShapeAndSkipsUnknownLayers()
    {
        var scape = SoundscapePreset.All[1].Soundscape;
        var sound = new Sound { Id = Guid.NewGuid(), Title = "Storm", FileName = "a.wav", Origin = SoundOrigin.Generated, Duration = 90, Recipe = scape };
        var json = JsonSerializer.Serialize(sound, Json.Options);
        Assert.Contains("\"rain\":", json);
        Assert.Contains("\"isOn\": true", json);
        var decoded = JsonSerializer.Deserialize<Sound>(json, Json.Options)!;
        Assert.Equal(scape, decoded.Recipe);
        Assert.Equal("Sound Studio", decoded.SourceLabel);

        const string future = """{"layers":{"windChimes":{"isOn":true,"volume":0.5,"density":0.5,"tone":0.5},"didgeridoo":{"isOn":true,"volume":1,"density":1,"tone":1}},"key":2,"seed":9}""";
        var recipe = JsonSerializer.Deserialize<Soundscape>(future, Json.Options)!;
        Assert.Equal([SoundscapeLayer.WindChimes], recipe.ActiveLayers);
        Assert.Equal(2, recipe.Key);
        Assert.Equal(9u, recipe.Seed);
    }

    [Fact]
    public void TitleNamesTheLoudestLayers()
    {
        var scape = new Soundscape();
        Assert.Equal("New Sound", scape.SuggestedTitle);
        scape[SoundscapeLayer.Rain] = new LayerSettings(true, 0.9);
        scape[SoundscapeLayer.WindChimes] = new LayerSettings(true, 0.5);
        scape[SoundscapeLayer.Wind] = new LayerSettings(true, 0.7);
        scape[SoundscapeLayer.Birds] = new LayerSettings(true, 0.1);
        Assert.Equal("Rain, Wind & Wind Chimes", scape.SuggestedTitle);
    }

    [Fact]
    public void PackIsCheckedAndUnpackedIntoItsVersionFolder()
    {
        var root = System.IO.Path.Combine(System.IO.Path.GetTempPath(), $"seseragi-pack-{Guid.NewGuid()}");
        try
        {
            var store = new SoundStore(root);
            var old = System.IO.Path.Combine(root, "Studio", "sounds-v0");
            Directory.CreateDirectory(old);
            var zip = System.IO.Path.Combine(root, "pack.zip");
            using (var archive = ZipFile.Open(zip, ZipArchiveMode.Create))
            {
                using var writer = new StreamWriter(archive.CreateEntry("sounds.json").Open());
                writer.Write("""{"sounds":[]}""");
            }
            var hash = Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(zip)));

            Assert.Throws<SeseragiException>(() => SoundPack.Unpack(store, zip, new string('0', 64)));
            Assert.False(Directory.Exists(SoundPack.Directory(store)));

            SoundPack.Unpack(store, zip, hash);
            Assert.True(File.Exists(System.IO.Path.Combine(SoundPack.Directory(store), "sounds.json")));
            Assert.False(Directory.Exists(old));
            Assert.Single(Directory.EnumerateFileSystemEntries(System.IO.Path.Combine(root, "Studio")));
        }
        finally
        {
            Directory.Delete(root, recursive: true);
        }
    }

    /// <summary>
    /// A recordings folder whose "files" are made up by the decoder: a texture of noise for every
    /// bed, a ringing tone for every shot. Exercises every recorded layer without real AAC.
    /// </summary>
    sealed class FakeRecordings : IDisposable
    {
        public string Path { get; } = System.IO.Path.Combine(System.IO.Path.GetTempPath(), $"seseragi-sounds-{Guid.NewGuid()}");
        public FakeDecoder Decoder { get; } = new();
        public SampleLibrary Library { get; }

        static readonly (string Layer, string Kind, string Tag)[] Files =
        [
            ("rain", "bed", "light"), ("rain", "bed", "heavy"),
            ("thunder", "shot", "close"), ("thunder", "shot", "distant"),
            ("wind", "bed", "light"), ("wind", "bed", "heavy"),
            ("ocean", "bed", "light"), ("ocean", "bed", "heavy"),
            ("stream", "bed", "light"), ("stream", "bed", "heavy"),
            ("fire", "bed", "light"), ("fire", "bed", "heavy"),
            ("leaves", "bed", ""), ("leaves", "shot", ""),
            ("birds", "bed", "light"), ("crickets", "bed", "light"), ("windChimes", "bed", "light"),
            ("bells", "shot", ""), ("singingBowl", "shot", ""), ("guitar", "shot", ""),
            ("drums", "shot", "low"), ("drums", "shot", "high"), ("drums", "shot", "shaker"),
            ("city", "bed", "light"), ("city", "bed", "heavy"), ("city", "shot", "car"), ("city", "shot", "horn"),
        ];

        public FakeRecordings()
        {
            var sounds = Files.Select(f => new
            {
                file = f.Layer == "rain" ? $"rain/{f.Tag}.m4a" : $"{f.Layer}/{f.Kind}-{f.Tag}.m4a",
                layer = f.Layer,
                kind = f.Kind,
                tags = f.Tag.Length > 0 ? new[] { f.Tag } : [],
            }).ToList();
            foreach (var sound in sounds)
            {
                var file = System.IO.Path.Combine(Path, sound.file);
                Directory.CreateDirectory(System.IO.Path.GetDirectoryName(file)!);
                File.WriteAllText(file, "");
            }
            File.WriteAllText(System.IO.Path.Combine(Path, "sounds.json"), JsonSerializer.Serialize(new { sounds }));
            Library = SampleLibrary.Load(Path, Decoder)!;
        }

        public void Dispose() => Directory.Delete(Path, recursive: true);
    }

    sealed class FakeDecoder : ISampleDecoder
    {
        static bool IsBed(string path) => System.IO.Path.GetFileName(path).StartsWith("bed") || path.Contains("rain");

        public long Length(string path) => (IsBed(path) ? 20 : 3) * SoundscapeRenderer.SampleRate;

        public SampleSlice? Read(string path, long start, int? count)
        {
            var frames = (int)Math.Min(count ?? Length(path), Length(path) - start);
            var random = new Random(path.GetHashCode() ^ (int)start);
            var samples = new float[Math.Max(frames, 0)];
            for (var i = 0; i < samples.Length; i++)
            {
                var t = (start + i) / (float)SoundscapeRenderer.SampleRate;
                samples[i] = IsBed(path)
                    ? (float)(random.NextDouble() * 2 - 1) * 0.3f
                    : MathF.Sin(2 * MathF.PI * 330 * t) * MathF.Exp(-t * 2) * 0.8f;
            }
            return new SampleSlice(samples, samples, IsMono: true);
        }
    }
}
