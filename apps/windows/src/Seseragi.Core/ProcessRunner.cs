using System.Diagnostics;
using System.Text;

namespace Seseragi.Core;

public sealed record ProcessOutput(int Status, IReadOnlyList<string> Stdout, IReadOnlyList<string> Stderr);

public static class ProcessRunner
{
    /// <summary>
    /// Runs a program without a console window, streaming every stdout/stderr line to <paramref name="onLine"/>
    /// as it arrives. Cancelling kills the program and everything it started.
    /// </summary>
    public static async Task<ProcessOutput> RunAsync(
        string executable,
        IEnumerable<string> arguments,
        IDictionary<string, string?>? environment = null,
        Action<string>? onLine = null,
        CancellationToken cancellationToken = default)
    {
        var start = new ProcessStartInfo(executable)
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            RedirectStandardInput = true,
            StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8,
        };
        foreach (var argument in arguments) start.ArgumentList.Add(argument);
        if (environment is not null)
        {
            foreach (var (key, value) in environment) start.Environment[key] = value;
        }
        // Python tools (yt-dlp) print in the console's code page otherwise, which mangles titles.
        start.Environment["PYTHONIOENCODING"] = "utf-8";
        start.Environment["PYTHONUTF8"] = "1";

        using var process = new Process { StartInfo = start };
        var stdout = new List<string>();
        var stderr = new List<string>();
        process.Start();
        process.StandardInput.Close();

        async Task Pump(StreamReader reader, List<string> lines)
        {
            while (await reader.ReadLineAsync(CancellationToken.None) is { } line)
            {
                lock (lines) lines.Add(line);
                onLine?.Invoke(line);
            }
        }

        await using var registration = cancellationToken.Register(() =>
        {
            try { if (!process.HasExited) process.Kill(entireProcessTree: true); } catch (InvalidOperationException) { }
        });
        await Task.WhenAll(Pump(process.StandardOutput, stdout), Pump(process.StandardError, stderr));
        await process.WaitForExitAsync(CancellationToken.None);
        cancellationToken.ThrowIfCancellationRequested();
        return new ProcessOutput(process.ExitCode, stdout, stderr);
    }
}
