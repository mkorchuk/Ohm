namespace OhmHelper.Core;

// JSON bodies of the helper API. Field names (camelCase) are the contract with Ohm's PCHelperClient.
// The tray app compiles this file in directly, so it must stay free of ASP.NET types.

/// <summary>GET /v1/status. Field names are the contract with Ohm's <c>PCHelperClient</c>.</summary>
public sealed record HelperStatus(
    string Hostname,
    DateTimeOffset BootTime,
    string Version,
    bool ShutdownPending,
    bool DryRun);

public sealed record ShutdownAccepted(bool Accepted, bool DryRun, bool AlreadyPending);

public sealed record HelperError(string Error);
