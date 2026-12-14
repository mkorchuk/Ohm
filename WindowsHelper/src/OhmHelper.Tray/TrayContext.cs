using System.Diagnostics;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using OhmHelper.Core;

namespace OhmHelper.Tray;

/// <summary>The notification-area icon: service status, pairing, and the log.</summary>
internal sealed class TrayContext : ApplicationContext
{
    private readonly NotifyIcon _icon;
    private readonly ToolStripMenuItem _status = new("Checking…") { Enabled = false };
    private readonly System.Windows.Forms.Timer _timer = new() { Interval = 15_000 };
    private readonly HttpClient _http = new() { Timeout = TimeSpan.FromSeconds(5) };
    private PairingForm? _pairing;

    public TrayContext()
    {
        var menu = new ContextMenuStrip();
        menu.Items.Add(_status);
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Pair iPhone or Mac…", null, (_, _) => ShowPairing());
        menu.Items.Add("Open log", null, (_, _) => OpenLog());
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Quit tray icon", null, (_, _) => ExitThread());

        _icon = new NotifyIcon
        {
            Icon = OmegaIcon.Create(),
            Text = "Ohm Helper",
            ContextMenuStrip = menu,
            Visible = true,
        };
        _icon.DoubleClick += (_, _) => ShowPairing();

        _timer.Tick += async (_, _) => await RefreshAsync();
        _timer.Start();
        _ = RefreshAsync();
    }

    private async Task RefreshAsync()
    {
        var text = await DescribeAsync();
        _status.Text = text;
        // NotifyIcon.Text is limited to 127 characters.
        _icon.Text = $"Ohm Helper: {text}"[..Math.Min(127, 12 + text.Length)];
    }

    private async Task<string> DescribeAsync()
    {
        HelperConfig config;
        try
        {
            config = HelperConfig.Load(HelperConfig.DefaultPath);
        }
        catch (Exception)
        {
            return "Not set up (run install.ps1)";
        }

        try
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, $"http://127.0.0.1:{config.Port}/v1/status");
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", config.Token);
            using var response = await _http.SendAsync(request);
            if (!response.IsSuccessStatusCode) return $"Service answered {(int)response.StatusCode}";
            var status = await response.Content.ReadFromJsonAsync<HelperStatus>();
            if (status is null) return "Service gave no status";
            if (status.ShutdownPending) return "Shutting down…";
            return status.DryRun ? "Running (dry run)" : "Running";
        }
        catch (Exception)
        {
            return "Service not running";
        }
    }

    private void ShowPairing()
    {
        if (_pairing is { IsDisposed: false })
        {
            _pairing.Activate();
            return;
        }
        _pairing = new PairingForm();
        _pairing.Show();
    }

    private static void OpenLog()
    {
        // The service writes to the Application log with source "Ohm Helper".
        Process.Start(new ProcessStartInfo("eventvwr.msc", "/c:Application") { UseShellExecute = true });
    }

    protected override void ExitThreadCore()
    {
        _timer.Stop();
        _icon.Visible = false;
        _icon.Dispose();
        _http.Dispose();
        base.ExitThreadCore();
    }
}
