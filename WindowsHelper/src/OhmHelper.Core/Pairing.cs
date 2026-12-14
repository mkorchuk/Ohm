namespace OhmHelper.Core;

/// <summary>The link the tray shows as a QR code. Ohm opens it and asks which plug the PC is on.</summary>
public static class Pairing
{
    public static bool IsValidPublicUrl(string url) =>
        Uri.TryCreate(url, UriKind.Absolute, out var uri)
        && uri.Scheme == Uri.UriSchemeHttps
        && !string.IsNullOrEmpty(uri.Host)
        && uri.AbsolutePath == "/"
        && string.IsNullOrEmpty(uri.Query);

    /// <summary><c>ohm://pair-helper?url=&lt;https url&gt;&amp;token=&lt;token&gt;</c></summary>
    public static string Link(string publicUrl, string token)
    {
        if (!IsValidPublicUrl(publicUrl))
            throw new ArgumentException("The address must be an https URL with no path.", nameof(publicUrl));
        var url = publicUrl.TrimEnd('/');
        return $"ohm://pair-helper?url={Uri.EscapeDataString(url)}&token={Uri.EscapeDataString(token)}";
    }
}
