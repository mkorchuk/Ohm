import Foundation

/// The address rules shared by the PC helper and Home Assistant: plain `https`, no path,
/// query or login in it.
enum ServiceAddress {
    /// The address without trailing slashes, or nil if it breaks the rules.
    static func normalized(_ url: URL) -> URL? {
        guard isValid(url) else { return nil }
        var text = url.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        return URL(string: text)
    }

    /// From typed text: trims whitespace and adds `https://` when the scheme is missing.
    static func parse(_ typed: String) -> URL? {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        return URL(string: text).flatMap(normalized)
    }

    static func isValid(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host(), !host.isEmpty,
              url.query() == nil, url.fragment() == nil,
              url.user() == nil
        else { return false }
        return url.path().isEmpty || url.path() == "/"
    }

    /// A token without surrounding whitespace, or nil if it's empty or has whitespace inside.
    static func cleanToken(_ token: String) -> String? {
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        return token.isEmpty || token.contains(where: \.isWhitespace) ? nil : token
    }
}
