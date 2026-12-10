namespace Seseragi.Core;

public sealed record ImportedAudio(string FileName, string Title, double Duration);

public abstract record ImportUpdate
{
    public sealed record Title(string Value) : ImportUpdate;
    public sealed record Downloading(long Received, long Total, int? SecondsLeft) : ImportUpdate;
    public sealed record Converting : ImportUpdate;
}

/// <summary>Whether the platform's audio stack can play a file. The app answers with Media Foundation.</summary>
public interface IAudioProbe
{
    /// <summary>The length in seconds after decoding a first chunk (a readable header alone doesn't prove the codec works), or null.</summary>
    double? PlayableDuration(string path);
}

/// <summary>
/// Gets audio from wherever it lives into the cache as a file Windows can loop.
/// Every file an import writes is named <c>&lt;id&gt;…</c> so a failed import can be cleaned up by id.
/// </summary>
public sealed class Importer(SoundStore store, ExternalTools tools, IAudioProbe probe)
{
    public async Task<ImportedAudio> ImportFileAsync(string source, Guid id, Action<ImportUpdate>? onUpdate = null, CancellationToken cancellationToken = default)
    {
        var destination = CachePath(id, Path.GetExtension(source));
        await using (var input = File.OpenRead(source))
        await using (var output = File.Create(destination))
        {
            await input.CopyToAsync(output, cancellationToken);
        }
        var (file, duration) = await MakePlayableAsync(destination, id, onUpdate, cancellationToken);
        return new ImportedAudio(Path.GetFileName(file), Path.GetFileNameWithoutExtension(source), duration);
    }

    public async Task<ImportedAudio> ImportAudioLinkAsync(Uri url, Guid id, Action<ImportUpdate>? onUpdate = null, CancellationToken cancellationToken = default)
    {
        using var client = Http.CreateClient();
        using var response = await client.GetAsync(url, HttpCompletionOption.ResponseHeadersRead, cancellationToken);
        if (!response.IsSuccessStatusCode)
        {
            throw new SeseragiException(SeseragiErrorKind.HttpStatus, ((int)response.StatusCode).ToString());
        }
        var suggested = Path.GetExtension(response.Content.Headers.ContentDisposition?.FileNameStar
            ?? response.Content.Headers.ContentDisposition?.FileName?.Trim('"') ?? "");
        var extension = new[] { Path.GetExtension(url.AbsolutePath), suggested }.FirstOrDefault(e => !string.IsNullOrEmpty(e)) ?? "";
        var destination = CachePath(id, extension);

        var total = response.Content.Headers.ContentLength ?? 0;
        await using (var input = await response.Content.ReadAsStreamAsync(cancellationToken))
        await using (var output = File.Create(destination))
        {
            var buffer = new byte[81920];
            long received = 0;
            int read;
            while ((read = await input.ReadAsync(buffer, cancellationToken)) > 0)
            {
                await output.WriteAsync(buffer.AsMemory(0, read), cancellationToken);
                received += read;
                // No Content-Length: the row keeps its "Connecting…" text.
                if (total > 0) onUpdate?.Invoke(new ImportUpdate.Downloading(received, total, null));
            }
        }
        var (file, duration) = await MakePlayableAsync(destination, id, onUpdate, cancellationToken);
        var name = Uri.UnescapeDataString(Path.GetFileNameWithoutExtension(url.AbsolutePath));
        return new ImportedAudio(Path.GetFileName(file), name.Length > 0 ? name : url.Host, duration);
    }

    /// <summary>Pulls the audio track out of a YouTube (or any yt-dlp supported) page.</summary>
    public async Task<ImportedAudio> ImportVideoLinkAsync(
        Uri url, Guid id, string ytdlp, CookieSource? cookies, Action<ImportUpdate> onUpdate, CancellationToken cancellationToken = default)
    {
        var jsRuntime = tools.FindJavaScriptRuntime();
        var mayUpdate = tools.IsManaged(ytdlp);
        var template = Path.Combine(store.SoundsDirectory, $"{id}.%(ext)s");

        while (true)
        {
            cancellationToken.ThrowIfCancellationRequested();
            var arguments = YtDlp.Arguments(url, template, tools.Ffmpeg(), jsRuntime, cookies);
            var output = await ProcessRunner.RunAsync(ytdlp, arguments, tools.Environment(), line =>
            {
                switch (YtDlp.Event.Parse(line))
                {
                    case YtDlp.Event.Title title: onUpdate(new ImportUpdate.Title(title.Value)); break;
                    case YtDlp.Event.Progress p: onUpdate(new ImportUpdate.Downloading(p.Received, p.Total, p.SecondsLeft)); break;
                    case YtDlp.Event.Postprocessing { Name: not "MoveFiles" }: onUpdate(new ImportUpdate.Converting()); break;
                }
            }, cancellationToken);

            var events = output.Stdout.Concat(output.Stderr).Select(YtDlp.Event.Parse).Where(e => e is not null).ToList();
            var downloaded = events.OfType<YtDlp.Event.File>().LastOrDefault()?.Path;
            var title = events.OfType<YtDlp.Event.Title>().FirstOrDefault()?.Value;

            if (output.Status == 0 && downloaded is not null && File.Exists(downloaded))
            {
                var (file, duration) = await MakePlayableAsync(downloaded, id, onUpdate, cancellationToken);
                return new ImportedAudio(Path.GetFileName(file), title ?? url.Host, duration);
            }

            store.DiscardFiles(id);
            // Older yt-dlp builds don't know --js-runtimes yet.
            if (jsRuntime is not null && output.Stderr.Any(line => line.Contains("no such option")))
            {
                jsRuntime = null;
                continue;
            }
            var failure = YtDlp.Failure(output.Stderr, output.Status);
            if (output.Status != 0 && failure.Kind is SeseragiErrorKind.SignInRequired or SeseragiErrorKind.CookiesUnreadable)
            {
                throw failure; // A newer yt-dlp won't fix these; the user has to.
            }
            // Sites change all the time and yt-dlp follows; our own copy we can update ourselves.
            if (mayUpdate)
            {
                mayUpdate = false;
                var update = await ProcessRunner.RunAsync(ytdlp, ["--update"], tools.Environment(), cancellationToken: cancellationToken);
                var updated = update.Status == 0 && !update.Stdout.Concat(update.Stderr).Any(line => line.Contains("up to date"));
                if (updated) continue;
            }
            throw output.Status == 0 ? new SeseragiException(SeseragiErrorKind.NothingDownloaded) : failure;
        }
    }

    public Task<ImportedAudio> GenerateNoiseAsync(NoiseColor color, Guid id)
    {
        var destination = CachePath(id, ".wav");
        NoiseGenerator.Write(color, destination);
        return Task.FromResult(new ImportedAudio(Path.GetFileName(destination), color.Title(), NoiseGenerator.Duration));
    }

    /// <summary>Renders a Sound Studio mix to a loop the player repeats seamlessly.</summary>
    public async Task<ImportedAudio> GenerateSoundscapeAsync(Soundscape scape, string title, Guid id, CancellationToken cancellationToken = default)
    {
        var destination = CachePath(id, ".wav");
        await Task.Run(() => SoundscapeRenderer.WriteLoop(scape, destination), cancellationToken);
        return new ImportedAudio(Path.GetFileName(destination), title, SoundscapeRenderer.LoopDuration);
    }

    /// <summary>Keeps files Windows can play; converts anything else to AAC with ffmpeg.</summary>
    internal async Task<(string File, double Duration)> MakePlayableAsync(
        string file, Guid id, Action<ImportUpdate>? onUpdate, CancellationToken cancellationToken)
    {
        if (probe.PlayableDuration(file) is { } playable) return (file, playable);
        if (tools.Ffmpeg() is not { } ffmpeg)
        {
            TryDelete(file);
            throw new SeseragiException(SeseragiErrorKind.UnsupportedFormat, Path.GetExtension(file).TrimStart('.'));
        }
        onUpdate?.Invoke(new ImportUpdate.Converting());

        var converted = Path.Combine(store.SoundsDirectory, $"{id}-aac.m4a");
        var result = await ProcessRunner.RunAsync(ffmpeg, [
            "-nostdin", "-hide_banner", "-loglevel", "error", "-y",
            "-i", file,
            "-vn", "-map", "0:a:0", "-c:a", "aac", "-b:a", "192k",
            converted,
        ], tools.Environment(), cancellationToken: cancellationToken);
        TryDelete(file);

        if (result.Status != 0 || probe.PlayableDuration(converted) is not { } duration)
        {
            TryDelete(converted);
            throw new SeseragiException(SeseragiErrorKind.ToolFailed, result.Stderr.LastOrDefault() ?? "ffmpeg couldn't convert this file.");
        }
        return (converted, duration);
    }

    string CachePath(Guid id, string extension)
    {
        var ext = extension.TrimStart('.').ToLowerInvariant();
        return Path.Combine(store.SoundsDirectory, $"{id}.{(ext.Length == 0 ? "audio" : ext)}");
    }

    static void TryDelete(string path)
    {
        try { File.Delete(path); } catch (IOException) { }
    }
}
