namespace Clarry.Core;

/// <summary>
/// Where the repository lives, found rather than assumed.
///
/// This used to be a fallback to one absolute path, which is a promise that the code only works
/// on the machine it was written on. The marker is <c>stage/index.html</c>: a file that exists in
/// exactly one place in this tree, costs one stat to test, and is absent from any copy of a build
/// that was moved somewhere on its own.
///
/// The search order is deliberate. CLARRY_ROOT first, because that is the only one a person can
/// state on purpose. Then the running executable's own directory and its ancestors, which is what
/// makes a desktop build work from its output folder. Last the current directory, which is what
/// makes <c>dotnet run</c> work from a shell. First hit wins, and a wrong answer is checkable:
/// a root without that marker shows an empty stage instead of failing loudly.
/// </summary>
public static class ProjectRoot
{
    /// <summary>The one path that only exists at the repository root.</summary>
    public const string Marker = "stage/index.html";

    /// <summary>The root, or null when none of the three guesses lands on one.</summary>
    public static string? Find()
    {
        var declared = Environment.GetEnvironmentVariable("CLARRY_ROOT");
        if (LooksLikeRoot(declared)) return Path.GetFullPath(declared!);

        foreach (var start in new[] { AppContext.BaseDirectory, Directory.GetCurrentDirectory() })
        {
            for (var dir = new DirectoryInfo(start); dir is not null; dir = dir.Parent)
            {
                if (LooksLikeRoot(dir.FullName)) return dir.FullName;
            }
        }

        return null;
    }

    /// <summary>Whether a path is a repository root, judged by the marker file alone.</summary>
    public static bool LooksLikeRoot(string? path) =>
        !string.IsNullOrWhiteSpace(path) && File.Exists(Path.Combine(path, Marker));
}
