using System.Security.Cryptography;
using System.Text;

namespace OhmHelper.Core;

public static class TokenAuth
{
    private const string Scheme = "Bearer ";

    /// <summary>
    /// True when <paramref name="authorizationHeader"/> is <c>Bearer &lt;token&gt;</c> for the expected token.
    /// The comparison takes the same time however much of the token matches.
    /// </summary>
    public static bool IsAuthorized(string? authorizationHeader, string expectedToken)
    {
        if (string.IsNullOrEmpty(expectedToken) || authorizationHeader is null) return false;
        if (!authorizationHeader.StartsWith(Scheme, StringComparison.OrdinalIgnoreCase)) return false;
        var presented = Encoding.UTF8.GetBytes(authorizationHeader[Scheme.Length..].Trim());
        var expected = Encoding.UTF8.GetBytes(expectedToken);
        return CryptographicOperations.FixedTimeEquals(presented, expected);
    }
}
