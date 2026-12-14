using OhmHelper.Core;
using QRCoder;

namespace OhmHelper.Tray;

/// <summary>Shows the pairing QR code, plus the address and token for typing into Ohm on a Mac.</summary>
internal sealed class PairingForm : Form
{
    public PairingForm()
    {
        Text = "Pair Ohm with this PC";
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        MinimizeBox = false;
        StartPosition = FormStartPosition.CenterScreen;
        AutoSize = true;
        AutoSizeMode = AutoSizeMode.GrowAndShrink;
        Padding = new Padding(16);
        Font = new Font("Segoe UI", 10f);
        Icon = OmegaIcon.Create();

        var layout = new FlowLayoutPanel
        {
            FlowDirection = FlowDirection.TopDown,
            AutoSize = true,
            WrapContents = false,
        };
        Controls.Add(layout);

        HelperConfig config;
        try
        {
            config = HelperConfig.Load(HelperConfig.DefaultPath);
        }
        catch (Exception error)
        {
            layout.Controls.Add(Note($"Can't read the helper's settings ({error.Message}). Run install.ps1 as administrator."));
            return;
        }

        if (config.PublicUrl is null)
        {
            layout.Controls.Add(Note("The helper has no Tailscale address yet. Connect Tailscale, then run install.ps1 again."));
            return;
        }

        var link = Pairing.Link(config.PublicUrl, config.Token);
        layout.Controls.Add(Note("On your iPhone, point the Camera at this code and open it in Ohm."));
        layout.Controls.Add(new PictureBox
        {
            Image = QrImage(link),
            SizeMode = PictureBoxSizeMode.AutoSize,
            Margin = new Padding(0, 8, 0, 12),
        });
        layout.Controls.Add(Note("On a Mac, open the plug in Ohm → PC helper, and enter:"));
        layout.Controls.Add(CopyRow("Address", config.PublicUrl));
        layout.Controls.Add(CopyRow("Token", config.Token));
        if (config.DryRun)
            layout.Controls.Add(Note("Dry run is on: shutdown requests are only logged."));
    }

    private static Image QrImage(string text)
    {
        using var generator = new QRCodeGenerator();
        using var data = generator.CreateQrCode(text, QRCodeGenerator.ECCLevel.M);
        var png = new PngByteQRCode(data).GetGraphic(6);
        return Image.FromStream(new MemoryStream(png));
    }

    private static Label Note(string text) => new()
    {
        Text = text,
        AutoSize = true,
        MaximumSize = new Size(420, 0),
        Margin = new Padding(0, 4, 0, 4),
    };

    private static Control CopyRow(string label, string value)
    {
        var row = new FlowLayoutPanel { AutoSize = true, WrapContents = false, Margin = new Padding(0, 2, 0, 2) };
        row.Controls.Add(new Label { Text = label, Width = 70, TextAlign = ContentAlignment.MiddleLeft, Height = 28 });
        row.Controls.Add(new TextBox { Text = value, ReadOnly = true, Width = 280, Font = new Font("Consolas", 9.5f) });
        var copy = new Button { Text = "Copy", AutoSize = true };
        copy.Click += (_, _) => Clipboard.SetText(value);
        row.Controls.Add(copy);
        return row;
    }
}
