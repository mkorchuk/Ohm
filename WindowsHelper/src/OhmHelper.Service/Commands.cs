using OhmHelper.Core;

namespace OhmHelper.Service;

/// <summary>Command-line tasks the install script runs.</summary>
internal static class Commands
{
    public const string ServiceName = "OhmHelper";
    public const string EventSource = "Ohm Helper";

    /// <summary><c>init --public-url &lt;https url&gt; [--port N] [--dry-run]</c>: writes the config, keeping an existing token.</summary>
    public static int Init(string configPath, string[] args)
    {
        string? publicUrl = null;
        var port = HelperConfig.DefaultPort;
        var dryRun = false;
        for (var i = 0; i < args.Length; i++)
        {
            switch (args[i])
            {
                case "--public-url" when i + 1 < args.Length:
                    publicUrl = args[++i];
                    break;
                case "--port" when i + 1 < args.Length && int.TryParse(args[i + 1], out var parsed):
                    port = parsed;
                    i++;
                    break;
                case "--dry-run":
                    dryRun = true;
                    break;
                default:
                    Console.Error.WriteLine($"Unexpected argument '{args[i]}'.");
                    return 2;
            }
        }

        try
        {
            var config = HelperConfig.Initialize(configPath, port, dryRun, publicUrl);
            Console.WriteLine($"Wrote {configPath} (port {config.Port}{(config.DryRun ? ", dry run" : "")}).");
            return 0;
        }
        catch (Exception error) when (error is IOException or InvalidDataException or UnauthorizedAccessException)
        {
            Console.Error.WriteLine($"Can't write {configPath}: {error.Message}");
            return 1;
        }
    }

    /// <summary><c>pairing</c>: prints the address, token and pairing link for Ohm.</summary>
    public static int Pairing(string configPath)
    {
        try
        {
            var config = HelperConfig.Load(configPath);
            if (config.PublicUrl is null)
            {
                Console.Error.WriteLine("No public URL in the config. Re-run install.ps1 once Tailscale is connected.");
                return 1;
            }
            Console.WriteLine($"Address: {config.PublicUrl}");
            Console.WriteLine($"Token:   {config.Token}");
            Console.WriteLine($"Link:    {Core.Pairing.Link(config.PublicUrl, config.Token)}");
            return 0;
        }
        catch (Exception error) when (error is IOException or InvalidDataException or System.Text.Json.JsonException or UnauthorizedAccessException)
        {
            Console.Error.WriteLine($"Can't read {configPath}: {error.Message}");
            return 1;
        }
    }
}
