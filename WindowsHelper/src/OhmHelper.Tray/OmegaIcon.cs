using System.Drawing.Drawing2D;
using System.Drawing.Text;
using System.Runtime.InteropServices;

namespace OhmHelper.Tray;

/// <summary>Draws the Ω icon in Ohm's accent blue, so the project needs no .ico file.</summary>
internal static class OmegaIcon
{
    public static Icon Create(int size = 32)
    {
        using var bitmap = new Bitmap(size, size);
        using (var g = Graphics.FromImage(bitmap))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.TextRenderingHint = TextRenderingHint.AntiAliasGridFit;
            using var blue = new SolidBrush(Color.FromArgb(0x2F, 0x5B, 0xFF));
            g.FillEllipse(blue, 0, 0, size - 1, size - 1);
            using var font = new Font("Segoe UI", size * 0.5f, FontStyle.Bold, GraphicsUnit.Pixel);
            using var format = new StringFormat { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center };
            g.DrawString("Ω", font, Brushes.White, new RectangleF(0, 0, size, size), format);
        }
        var handle = bitmap.GetHicon();
        try
        {
            // Clone so the icon owns its own handle, then free the temporary one.
            return (Icon)Icon.FromHandle(handle).Clone();
        }
        finally
        {
            DestroyIcon(handle);
        }
    }

    [DllImport("user32.dll")]
    private static extern bool DestroyIcon(IntPtr handle);
}
