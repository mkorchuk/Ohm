using System.Diagnostics;
using OhmHelper.Core;

namespace OhmHelper.Service;

/// <summary>
/// Starts a normal Windows shutdown with <c>shutdown.exe /s /t 0</c>.
/// <para>
/// It never passes <c>/f</c>, and the timeout must stay 0: any <c>/t</c> above 0 implies <c>/f</c>,
/// which closes apps without saving. If an app blocks the shutdown, Windows keeps running,
/// the plug keeps measuring load, and Ohm leaves the plug on.
/// </para>
/// </summary>
internal sealed class WindowsShutdownInitiator : IShutdownInitiator
{
    /// <summary>ERROR_SHUTDOWN_IN_PROGRESS and ERROR_SHUTDOWN_IS_SCHEDULED: one is already on its way.</summary>
    private static readonly int[] AlreadyShuttingDown = [1115, 1190];

    public void Shutdown()
    {
        var start = new ProcessStartInfo
        {
            FileName = Path.Combine(Environment.SystemDirectory, "shutdown.exe"),
            // /d p:0:0 records the reason as "Other (Planned)".
            Arguments = "/s /t 0 /d p:0:0 /c \"Ohm: safe power-off\"",
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardError = true,
            RedirectStandardOutput = true,
        };

        using var process = Process.Start(start)
            ?? throw new ShutdownFailedException("Couldn't start shutdown.exe.");
        if (!process.WaitForExit(TimeSpan.FromSeconds(15)))
            throw new ShutdownFailedException("shutdown.exe didn't finish.");
        if (process.ExitCode == 0 || AlreadyShuttingDown.Contains(process.ExitCode)) return;

        var detail = process.StandardError.ReadToEnd().Trim();
        throw new ShutdownFailedException(
            $"shutdown.exe exited with {process.ExitCode}{(detail.Length > 0 ? $": {detail}" : "")}");
    }
}
