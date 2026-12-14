using System.Buffers.Text;
using System.Security.Cryptography;
using System.Text.Json;

namespace OhmHelper.Core;

/// <summary>
/// The helper's settings, stored as JSON at <see cref="DefaultPath"/>
/// (<c>C:\ProgramData\Ohm\helper.json</c>). The install script restricts the file
/// to SYSTEM, Administrators and the installing user, because it holds the token.
/// </summary>
public sealed record HelperConfig
{
    public const int DefaultPort = 47123;

    /// <summary>Shortest token we accept: 32 random bytes are 43 base64url characters.</summary>
    public const int MinimumTokenLength = 43;

    /// <summary>Shared secret: every request must send <c>Authorization: Bearer &lt;token&gt;</c>.</summary>
    public required string Token { get; init; }

    /// <summary>Loopback port the service listens on. <c>tailscale serve</c> forwards HTTPS to it.</summary>
    public int Port { get; init; } = DefaultPort;

    /// <summary>When true, shutdown requests are only logged. For testing the whole flow safely.</summary>
    public bool DryRun { get; init; }

    /// <summary>The address phones and Macs use, e.g. <c>https://pc.tailnet.ts.net</c>. Used for pairing only.</summary>
    public string? PublicUrl { get; init; }

    public static string DefaultPath => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "Ohm", "helper.json");

    internal static readonly JsonSerializerOptions JsonOptions = new(JsonSerializerDefaults.Web) { WriteIndented = true };

    /// <summary>32 random bytes, base64url without padding.</summary>
    public static string NewToken() => Base64Url.EncodeToString(RandomNumberGenerator.GetBytes(32));

    public static HelperConfig Load(string path)
    {
        var config = JsonSerializer.Deserialize<HelperConfig>(File.ReadAllText(path), JsonOptions)
            ?? throw new InvalidDataException($"{path} is empty.");
        config.Validate();
        return config;
    }

    public void Save(string path)
    {
        Validate();
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        File.WriteAllText(path, JsonSerializer.Serialize(this, JsonOptions));
    }

    /// <summary>
    /// Loads the config at <paramref name="path"/>, keeping its token, and applies the given
    /// settings; creates it with a new token if it doesn't exist. Used by <c>init</c> at install.
    /// </summary>
    public static HelperConfig Initialize(string path, int port, bool dryRun, string? publicUrl)
    {
        var token = File.Exists(path) ? Load(path).Token : NewToken();
        var config = new HelperConfig { Token = token, Port = port, DryRun = dryRun, PublicUrl = publicUrl };
        config.Save(path);
        return config;
    }

    public void Validate()
    {
        if (string.IsNullOrWhiteSpace(Token) || Token.Length < MinimumTokenLength)
            throw new InvalidDataException($"The token must be at least {MinimumTokenLength} characters.");
        if (Port is < 1 or > 65535)
            throw new InvalidDataException($"Port {Port} is out of range.");
        if (PublicUrl is not null && !Pairing.IsValidPublicUrl(PublicUrl))
            throw new InvalidDataException("publicUrl must be an https address.");
    }
}
