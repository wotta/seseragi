using System.Text;
using Seseragi.Core;

const string usage = """
    Usage: seseragi [todo | skill] …

      seseragi todo …    Read and edit the focus checklist. See: seseragi todo help
      seseragi skill …   Install the Claude Code skill for it. See: seseragi skill help

    The Seseragi app itself lives in the system tray: start it from the Start menu.
    """;

Console.OutputEncoding = Encoding.UTF8;
return args.FirstOrDefault() switch
{
    "todo" => TodoCommand.Main(args[1..]),
    "skill" => SkillCommand.Main(args[1..]),
    "help" or "--help" or "-h" or null => Help(),
    var other => Unknown(other),
};

int Help()
{
    Console.WriteLine(usage);
    return 0;
}

int Unknown(string command)
{
    Console.Error.WriteLine($"Unknown command “{command}”.\n\n{usage}");
    return 2;
}
