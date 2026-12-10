using System.IO.Compression;
using System.Security.Cryptography;

namespace Seseragi.Core;

/// <summary>
/// The Sound Studio's recordings, downloaded on first use instead of shipped in the app or kept in
/// git. <c>assets/sounds/pack-sounds.py</c> makes the zip; it lives on its own GitHub release, the
/// same one the Mac app uses. Each version unpacks into its own folder, so changing the version
/// fetches the new one.
/// </summary>
public static class SoundPack
{
    public const int Version = 1;
    public static readonly Uri Url = new("https://github.com/wotta/seseragi/releases/download/sounds-v1/sounds-v1.zip");
    public const long Size = 31_397_485;
    const string Sha256 = "54ad41e34b466706b49ebfccd6855d2a4dface0fc398b5ab96909bd5997cc267";

    static string StudioDirectory(SoundStore store) => Path.Combine(store.Root, "Studio");

    /// <summary><c>Studio\sounds-v&lt;N&gt;</c> in the app's data folder.</summary>
    public static string Directory(SoundStore store) => Path.Combine(StudioDirectory(store), $"sounds-v{Version}");

    /// <summary>
    /// Downloads, checks and unpacks the recordings, then points <see cref="SampleLibrary.Shared"/> at
    /// them. Only a complete, verified pack ever lands in the final folder.
    /// </summary>
    public static async Task InstallAsync(SoundStore store, Action<long, long>? onProgress = null, CancellationToken cancellationToken = default)
    {
        var studio = StudioDirectory(store);
        System.IO.Directory.CreateDirectory(studio);
        var download = Path.Combine(studio, $".download-{Guid.NewGuid()}.zip");
        try
        {
            using (var client = Http.CreateClient())
            using (var response = await client.GetAsync(Url, HttpCompletionOption.ResponseHeadersRead, cancellationToken))
            {
                if (!response.IsSuccessStatusCode)
                {
                    throw new SeseragiException(SeseragiErrorKind.HttpStatus, ((int)response.StatusCode).ToString());
                }
                var total = response.Content.Headers.ContentLength ?? Size;
                await using var input = await response.Content.ReadAsStreamAsync(cancellationToken);
                await using var output = File.Create(download);
                var buffer = new byte[81920];
                long received = 0;
                int read;
                while ((read = await input.ReadAsync(buffer, cancellationToken)) > 0)
                {
                    await output.WriteAsync(buffer.AsMemory(0, read), cancellationToken);
                    received += read;
                    onProgress?.Invoke(received, total);
                }
            }
            await Task.Run(() => Unpack(store, download, Sha256), cancellationToken);
        }
        finally
        {
            TryDelete(download);
        }
        SampleLibrary.Reload();
    }

    /// <summary>Checks <paramref name="zip"/> against <paramref name="sha256"/>, unpacks it next to the destination and moves it into place in one step.</summary>
    internal static void Unpack(SoundStore store, string zip, string sha256)
    {
        using (var stream = File.OpenRead(zip))
        {
            if (!Convert.ToHexString(SHA256.HashData(stream)).Equals(sha256, StringComparison.OrdinalIgnoreCase))
            {
                throw new SeseragiException(SeseragiErrorKind.ToolFailed, "The downloaded recordings were damaged. Try again.");
            }
        }

        var studio = StudioDirectory(store);
        var staging = Path.Combine(studio, $".unpacking-{Guid.NewGuid()}");
        try
        {
            ZipFile.ExtractToDirectory(zip, staging);
            var destination = Directory(store);
            if (System.IO.Directory.Exists(destination)) System.IO.Directory.Delete(destination, recursive: true);
            System.IO.Directory.Move(staging, destination);
        }
        finally
        {
            if (System.IO.Directory.Exists(staging)) TryDeleteDirectory(staging);
        }

        // Older versions are no longer used.
        foreach (var other in System.IO.Directory.EnumerateDirectories(studio, "sounds-v*"))
        {
            if (!string.Equals(Path.GetFullPath(other), Path.GetFullPath(Directory(store)), StringComparison.OrdinalIgnoreCase)) TryDeleteDirectory(other);
        }
    }

    static void TryDelete(string path)
    {
        try { File.Delete(path); } catch (IOException) { } catch (UnauthorizedAccessException) { }
    }

    static void TryDeleteDirectory(string path)
    {
        try { System.IO.Directory.Delete(path, recursive: true); } catch (IOException) { } catch (UnauthorizedAccessException) { }
    }
}
