using OhmHelper.Core;

namespace OhmHelper.Core.Tests;

public sealed class ConfigAndPairingTests : IDisposable
{
    private readonly string _dir = Directory.CreateTempSubdirectory("ohmhelper-tests").FullName;
    private string ConfigPath => Path.Combine(_dir, "Ohm", "helper.json");

    public void Dispose() => Directory.Delete(_dir, recursive: true);

    [Fact]
    public void NewTokensAreLongRandomAndUrlSafe()
    {
        var a = HelperConfig.NewToken();
        var b = HelperConfig.NewToken();
        Assert.NotEqual(a, b);
        Assert.Equal(43, a.Length);
        Assert.Matches("^[A-Za-z0-9_-]+$", a);
    }

    [Fact]
    public void InitializeCreatesThenKeepsTheToken()
    {
        var first = HelperConfig.Initialize(ConfigPath, 47123, dryRun: true, "https://pc.example.ts.net");
        var second = HelperConfig.Initialize(ConfigPath, 47200, dryRun: false, "https://pc.example.ts.net");

        Assert.Equal(first.Token, second.Token);
        var loaded = HelperConfig.Load(ConfigPath);
        Assert.Equal(47200, loaded.Port);
        Assert.False(loaded.DryRun);
        Assert.Equal("https://pc.example.ts.net", loaded.PublicUrl);
    }

    [Fact]
    public void LoadsWhatTheInstallScriptWrites()
    {
        Directory.CreateDirectory(Path.GetDirectoryName(ConfigPath)!);
        var token = HelperConfig.NewToken();
        // Windows PowerShell writes UTF-8 with a BOM.
        File.WriteAllText(ConfigPath, $$"""{"token":"{{token}}","port":47123,"dryRun":true}""", new System.Text.UTF8Encoding(true));

        var config = HelperConfig.Load(ConfigPath);
        Assert.Equal(token, config.Token);
        Assert.True(config.DryRun);
        Assert.Null(config.PublicUrl);
    }

    [Theory]
    [InlineData("""{"token":"short"}""")]
    [InlineData("""{"token":"","port":1}""")]
    [InlineData("""{"token":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","port":70000}""")]
    [InlineData("""{"token":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","publicUrl":"http://pc.example.ts.net"}""")]
    public void RejectsBadConfigs(string json)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(ConfigPath)!);
        File.WriteAllText(ConfigPath, json);
        Assert.ThrowsAny<Exception>(() => HelperConfig.Load(ConfigPath));
    }

    [Fact]
    public void PairingLinkEscapesItsParts()
    {
        var link = Pairing.Link("https://pc.example.ts.net/", "abc-_123");
        Assert.Equal("ohm://pair-helper?url=https%3A%2F%2Fpc.example.ts.net&token=abc-_123", link);
    }

    [Theory]
    [InlineData("http://pc.example.ts.net")]
    [InlineData("https://pc.example.ts.net/v1")]
    [InlineData("pc.example.ts.net")]
    [InlineData("https://pc.example.ts.net/?x=1")]
    public void PairingNeedsAPlainHttpsAddress(string url)
    {
        Assert.False(Pairing.IsValidPublicUrl(url));
        Assert.Throws<ArgumentException>(() => Pairing.Link(url, "token"));
    }

    [Theory]
    [InlineData("Bearer secret", true)]
    [InlineData("bearer secret", true)]
    [InlineData("Bearer  secret ", true)]
    [InlineData("Bearer secre", false)]
    [InlineData("Bearer secrets", false)]
    [InlineData("Basic secret", false)]
    [InlineData("secret", false)]
    [InlineData("", false)]
    [InlineData(null, false)]
    public void TokenAuthNeedsTheExactBearerToken(string? header, bool expected)
    {
        Assert.Equal(expected, TokenAuth.IsAuthorized(header, "secret"));
    }

    [Fact]
    public void EmptyExpectedTokenNeverAuthorizes()
    {
        Assert.False(TokenAuth.IsAuthorized("Bearer ", ""));
    }
}
