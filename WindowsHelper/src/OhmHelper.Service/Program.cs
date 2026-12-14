using System.Net;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.EventLog;
using OhmHelper.Core;
using OhmHelper.Service;

// OhmHelper.Service.exe                      run (as the Windows Service, or in a console for debugging)
// OhmHelper.Service.exe init --public-url https://pc.tailnet.ts.net [--port 47123] [--dry-run]
// OhmHelper.Service.exe pairing              print the pairing link

var configPath = HelperConfig.DefaultPath;

switch (args.FirstOrDefault())
{
    case "init":
        return Commands.Init(configPath, args[1..]);
    case "pairing":
        return Commands.Pairing(configPath);
    case null or "run":
        break;
    default:
        Console.Error.WriteLine($"Unknown command '{args[0]}'. Use init, pairing or run.");
        return 2;
}

HelperConfig config;
try
{
    config = HelperConfig.Load(configPath);
}
catch (Exception error) when (error is IOException or InvalidDataException or System.Text.Json.JsonException or UnauthorizedAccessException)
{
    Console.Error.WriteLine($"Can't read {configPath}: {error.Message}. Run install.ps1 first.");
    return 1;
}

var builder = WebApplication.CreateBuilder(new WebApplicationOptions
{
    Args = [],
    ContentRootPath = AppContext.BaseDirectory,
});
builder.Host.UseWindowsService(options => options.ServiceName = Commands.ServiceName);
builder.Logging.ClearProviders();
builder.Logging.AddConsole();
builder.Logging.AddEventLog(new EventLogSettings { SourceName = Commands.EventSource, LogName = "Application" });
builder.Logging.AddFilter<EventLogLoggerProvider>("Microsoft", LogLevel.Warning);
// Loopback only: tailscale serve is the only way in from other devices.
builder.WebHost.ConfigureKestrel(kestrel => kestrel.Listen(IPAddress.Loopback, config.Port));

var app = builder.Build();
var logger = app.Services.GetRequiredService<ILoggerFactory>().CreateLogger(HelperApi.LoggerCategory);
HelperApi.Map(app, config, new ShutdownGate(new WindowsShutdownInitiator()), logger);

logger.LogInformation("Ohm Helper {Version} listening on 127.0.0.1:{Port}{DryRun}.",
    HelperApi.Version, config.Port, config.DryRun ? " (dry run: shutdowns are only logged)" : "");
await app.RunAsync();
return 0;
