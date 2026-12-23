import Foundation

/// Was in einem Link aus der Anmelde-Mail steckt. Er kann aus der Mail selbst kommen oder aus der Adresszeile,
/// nachdem ihn jemand angetippt hat.
public enum SignInLink: Equatable, Sendable {
    /// Noch nicht eingelöst
    case hash(type: String, token: String)
    /// Schon eingelöst, die Sitzung steht hinter dem #
    case session(refresh: String)
    /// Abgelaufen oder schon benutzt
    case dead

    /// `host` ist unser Server. Bestätigungslinks von anderswo werden nicht angenommen.
    public init?(_ text: String, host: String) {
        guard let found = text.split(whereSeparator: { $0.isWhitespace || "<>\"".contains($0) }).first(where: { $0.contains("://") }),
              let parts = URLComponents(string: String(found)) else { return nil }
        var fields: [String: String] = [:]
        for item in parts.queryItems ?? [] { fields[item.name] = item.value }
        var behind = URLComponents()
        behind.percentEncodedQuery = parts.percentEncodedFragment
        for item in behind.queryItems ?? [] { fields[item.name] = item.value }

        if parts.scheme == "https", parts.host == host, parts.path == "/auth/v1/verify" {
            guard let token = fields["token"] ?? fields["token_hash"], Self.clean(token), let type = fields["type"],
                  ["signup", "magiclink", "recovery", "email", "invite"].contains(type) else { return nil }
            self = .hash(type: type, token: token)
            return
        }
        guard parts.host == "localhost" || parts.host == "127.0.0.1" || parts.scheme == "torque" else { return nil }
        if let refresh = fields["refresh_token"], Self.clean(refresh) { self = .session(refresh: refresh) }
        else if fields["error"] != nil || fields["error_code"] != nil { self = .dead }
        else { return nil }
    }
    private static func clean(_ t: String) -> Bool {
        (8...512).contains(t.count) && t.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }
    }
}
