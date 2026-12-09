namespace Seseragi.Core;

/// <summary><c>seseragi skill …</c>: installs the Claude Code skill that teaches Claude to use <c>seseragi todo</c>.</summary>
public sealed class SkillCommand(string? source, string destination)
{
    public const string Usage = """
        Usage: seseragi skill [command]

        The Claude Code skill that lets Claude read and tick off your focus checklist.

        Commands:
          show        Print the skill (SKILL.md). This is the default.
          install     Install it as a personal skill, or update it.
          uninstall   Remove it.
          path        Print where it's installed.

        Installs into %USERPROFILE%\.claude\skills\seseragi, or %CLAUDE_CONFIG_DIR%\skills\seseragi when that's set.
        """;

    public Action<string> StandardOutput { get; init; } = Console.Out.WriteLine;
    public Action<string> StandardError { get; init; } = Console.Error.WriteLine;

    string InstalledFile => Path.Combine(destination, "SKILL.md");

    public static int Main(IReadOnlyList<string> arguments) => new SkillCommand(BundledSkill(), DefaultDestination()).Run(arguments);

    internal static string DefaultDestination(Func<string, string?>? environment = null)
    {
        environment ??= Environment.GetEnvironmentVariable;
        var configured = environment("CLAUDE_CONFIG_DIR");
        var configuration = string.IsNullOrEmpty(configured)
            ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".claude")
            : configured;
        return Path.Combine(configuration, "skills", "seseragi");
    }

    /// <summary>Next to the program (the build copies it there).</summary>
    static string? BundledSkill()
    {
        var candidate = Path.Combine(AppContext.BaseDirectory, "SKILL.md");
        return File.Exists(candidate) ? candidate : null;
    }

    public int Run(IReadOnlyList<string> arguments)
    {
        if (arguments.Count > 1)
        {
            StandardError($"Too many arguments.\n\n{Usage}");
            return 2;
        }
        try
        {
            switch (arguments.Count > 0 ? arguments[0] : "show")
            {
                case "show": StandardOutput(File.ReadAllText(RequireSource()).TrimEnd('\n', '\r')); break;
                case "install": Install(); break;
                case "uninstall": Uninstall(); break;
                case "path": StandardOutput(InstalledFile); break;
                // For the installer: refreshes the skill after an update, and adds nothing when it isn't installed.
                case "update-if-installed":
                    if (File.Exists(InstalledFile)) Install();
                    break;
                case "help" or "--help" or "-h": StandardOutput(Usage); break;
                default:
                    StandardError($"Unknown command “{arguments[0]}”.\n\n{Usage}");
                    return 2;
            }
            return 0;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            StandardError(error.Message);
            return 1;
        }
    }

    void Install()
    {
        var skill = File.ReadAllText(RequireSource());
        var existed = File.Exists(InstalledFile);
        Json.WriteAtomically(InstalledFile, skill);
        StandardOutput($"{(existed ? "Updated" : "Installed")} the Seseragi skill: {InstalledFile}");
        StandardOutput("New Claude Code sessions can use it.");
    }

    void Uninstall()
    {
        if (!File.Exists(InstalledFile))
        {
            StandardOutput("The Seseragi skill isn't installed.");
            return;
        }
        File.Delete(InstalledFile);
        // Remove the folder too, unless something else was put in it.
        if (!Directory.EnumerateFileSystemEntries(destination).Any()) Directory.Delete(destination);
        StandardOutput("Removed the Seseragi skill.");
    }

    string RequireSource() => source
        ?? throw new FileNotFoundException("Couldn't find the SKILL.md that comes with Seseragi. Reinstall Seseragi.");
}
