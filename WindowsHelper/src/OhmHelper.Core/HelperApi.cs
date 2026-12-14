using System.Reflection;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Routing;
using Microsoft.Extensions.Logging;

namespace OhmHelper.Core;

/// <summary>
/// The HTTP API Ohm calls:
/// <list type="bullet">
/// <item><c>GET /v1/status</c>: 200 with <see cref="HelperStatus"/>.</item>
/// <item><c>POST /v1/shutdown</c>: 202 with <see cref="ShutdownAccepted"/>; 500 if Windows refused.</item>
/// </list>
/// Every request needs <c>Authorization: Bearer &lt;token&gt;</c>, or it gets 401.
/// </summary>
public static class HelperApi
{
    public const string LoggerCategory = "OhmHelper";

    public static string Version { get; } =
        typeof(HelperApi).Assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion.Split('+')[0]
        ?? "0.0.0";

    public static RouteGroupBuilder Map(
        IEndpointRouteBuilder app,
        HelperConfig config,
        ShutdownGate gate,
        ILogger logger,
        Func<DateTimeOffset>? bootTime = null)
    {
        bootTime ??= () => DateTimeOffset.Now - TimeSpan.FromMilliseconds(Environment.TickCount64);

        var v1 = app.MapGroup("/v1");

        v1.AddEndpointFilter(async (context, next) =>
        {
            var http = context.HttpContext;
            if (TokenAuth.IsAuthorized(http.Request.Headers.Authorization, config.Token))
                return await next(context);
            logger.LogWarning("Rejected {Method} {Path}: missing or wrong token.", http.Request.Method, http.Request.Path);
            http.Response.Headers.WWWAuthenticate = "Bearer";
            return Results.Json(new HelperError("unauthorized"), statusCode: StatusCodes.Status401Unauthorized);
        });

        v1.MapGet("/status", () =>
        {
            logger.LogInformation("Status requested.");
            return Results.Ok(new HelperStatus(
                Environment.MachineName, bootTime(), Version, gate.IsPending, config.DryRun));
        });

        v1.MapPost("/shutdown", () =>
        {
            if (config.DryRun)
            {
                logger.LogWarning("Shutdown requested. Dry run: not shutting down.");
                return Results.Json(new ShutdownAccepted(true, DryRun: true, AlreadyPending: false),
                    statusCode: StatusCodes.Status202Accepted);
            }
            try
            {
                var outcome = gate.Request();
                var already = outcome == ShutdownGate.Outcome.AlreadyPending;
                logger.LogWarning(already
                    ? "Shutdown requested again; one is already in progress."
                    : "Shutdown requested. Windows is shutting down.");
                return Results.Json(new ShutdownAccepted(true, DryRun: false, AlreadyPending: already),
                    statusCode: StatusCodes.Status202Accepted);
            }
            catch (ShutdownFailedException error)
            {
                logger.LogError("Shutdown requested, but Windows refused: {Message}", error.Message);
                return Results.Json(new HelperError(error.Message), statusCode: StatusCodes.Status500InternalServerError);
            }
        });

        return v1;
    }
}
