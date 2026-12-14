using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Extensions.Logging.Abstractions;
using OhmHelper.Core;

namespace OhmHelper.Core.Tests;

public sealed class HelperApiTests : IAsyncLifetime
{
    private static readonly string Token = HelperConfig.NewToken();
    private static readonly DateTimeOffset Boot = new(2026, 12, 14, 8, 0, 0, TimeSpan.Zero);

    private readonly FakeShutdown _shutdown = new();
    private WebApplication? _app;

    public Task InitializeAsync() => Task.CompletedTask;

    public async Task DisposeAsync()
    {
        if (_app is not null) await _app.DisposeAsync();
    }

    private async Task<HttpClient> StartAsync(bool dryRun = false)
    {
        var builder = WebApplication.CreateBuilder();
        builder.WebHost.UseTestServer();
        _app = builder.Build();
        var config = new HelperConfig { Token = Token, DryRun = dryRun };
        HelperApi.Map(_app, config, new ShutdownGate(_shutdown), NullLogger.Instance, () => Boot);
        await _app.StartAsync();
        return _app.GetTestClient();
    }

    private static HttpRequestMessage Request(HttpMethod method, string path, string? token)
    {
        var request = new HttpRequestMessage(method, path);
        if (token is not null) request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        return request;
    }

    [Theory]
    [InlineData("GET", "/v1/status")]
    [InlineData("POST", "/v1/shutdown")]
    public async Task MissingTokenIsRejected(string method, string path)
    {
        var client = await StartAsync();
        var response = await client.SendAsync(Request(new HttpMethod(method), path, token: null));
        Assert.Equal(HttpStatusCode.Unauthorized, response.StatusCode);
        Assert.Equal(0, _shutdown.Calls);
    }

    [Theory]
    [InlineData("GET", "/v1/status")]
    [InlineData("POST", "/v1/shutdown")]
    public async Task WrongTokenIsRejected(string method, string path)
    {
        var client = await StartAsync();
        var response = await client.SendAsync(Request(new HttpMethod(method), path, HelperConfig.NewToken()));
        Assert.Equal(HttpStatusCode.Unauthorized, response.StatusCode);
        Assert.Equal("Bearer", response.Headers.WwwAuthenticate.Single().Scheme);
        Assert.Equal(0, _shutdown.Calls);
    }

    [Fact]
    public async Task TokenPrefixIsRejected()
    {
        var client = await StartAsync();
        var response = await client.SendAsync(Request(HttpMethod.Post, "/v1/shutdown", Token[..^1]));
        Assert.Equal(HttpStatusCode.Unauthorized, response.StatusCode);
        Assert.Equal(0, _shutdown.Calls);
    }

    [Fact]
    public async Task StatusReportsTheMachine()
    {
        var client = await StartAsync();
        var response = await client.SendAsync(Request(HttpMethod.Get, "/v1/status", Token));
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);

        // Check the raw field names: they are the contract with the Swift client.
        var json = await response.Content.ReadAsStringAsync();
        foreach (var field in new[] { "\"hostname\"", "\"bootTime\"", "\"version\"", "\"shutdownPending\"", "\"dryRun\"" })
            Assert.Contains(field, json);

        var status = await response.Content.ReadFromJsonAsync<HelperStatus>();
        Assert.NotNull(status);
        Assert.Equal(Environment.MachineName, status.Hostname);
        Assert.Equal(Boot, status.BootTime);
        Assert.False(status.ShutdownPending);
        Assert.False(status.DryRun);
    }

    [Fact]
    public async Task ShutdownRunsOnceAndRepeatsAreAccepted()
    {
        var client = await StartAsync();

        var first = await client.SendAsync(Request(HttpMethod.Post, "/v1/shutdown", Token));
        var second = await client.SendAsync(Request(HttpMethod.Post, "/v1/shutdown", Token));

        Assert.Equal(HttpStatusCode.Accepted, first.StatusCode);
        Assert.Equal(HttpStatusCode.Accepted, second.StatusCode);
        Assert.False((await first.Content.ReadFromJsonAsync<ShutdownAccepted>())!.AlreadyPending);
        Assert.True((await second.Content.ReadFromJsonAsync<ShutdownAccepted>())!.AlreadyPending);
        Assert.Equal(1, _shutdown.Calls);

        var status = await client.SendAsync(Request(HttpMethod.Get, "/v1/status", Token));
        Assert.True((await status.Content.ReadFromJsonAsync<HelperStatus>())!.ShutdownPending);
    }

    [Fact]
    public async Task DryRunNeverShutsDown()
    {
        var client = await StartAsync(dryRun: true);

        var response = await client.SendAsync(Request(HttpMethod.Post, "/v1/shutdown", Token));
        await client.SendAsync(Request(HttpMethod.Post, "/v1/shutdown", Token));

        Assert.Equal(HttpStatusCode.Accepted, response.StatusCode);
        Assert.True((await response.Content.ReadFromJsonAsync<ShutdownAccepted>())!.DryRun);
        Assert.Equal(0, _shutdown.Calls);
        var status = await client.SendAsync(Request(HttpMethod.Get, "/v1/status", Token));
        var body = (await status.Content.ReadFromJsonAsync<HelperStatus>())!;
        Assert.True(body.DryRun);
        Assert.False(body.ShutdownPending);
    }

    [Fact]
    public async Task RefusedShutdownIsAnErrorAndCanBeRetried()
    {
        _shutdown.FailNext = true;
        var client = await StartAsync();

        var refused = await client.SendAsync(Request(HttpMethod.Post, "/v1/shutdown", Token));
        Assert.Equal(HttpStatusCode.InternalServerError, refused.StatusCode);

        var status = await client.SendAsync(Request(HttpMethod.Get, "/v1/status", Token));
        Assert.False((await status.Content.ReadFromJsonAsync<HelperStatus>())!.ShutdownPending);

        var retried = await client.SendAsync(Request(HttpMethod.Post, "/v1/shutdown", Token));
        Assert.Equal(HttpStatusCode.Accepted, retried.StatusCode);
        Assert.Equal(2, _shutdown.Calls);
    }

    [Fact]
    public async Task UnknownPathIsNotFound()
    {
        var client = await StartAsync();
        var response = await client.SendAsync(Request(HttpMethod.Get, "/v1/nope", Token));
        Assert.Equal(HttpStatusCode.NotFound, response.StatusCode);
    }

    private sealed class FakeShutdown : IShutdownInitiator
    {
        public int Calls;
        public bool FailNext;

        public void Shutdown()
        {
            Calls++;
            if (FailNext)
            {
                FailNext = false;
                throw new ShutdownFailedException("Access is denied.");
            }
        }
    }
}
