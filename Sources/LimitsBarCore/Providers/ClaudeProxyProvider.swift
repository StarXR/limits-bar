import Foundation

/// A Claude account signed in through CLIProxyAPI (github.com/router-for-me/CLIProxyAPI).
///
/// CLIProxyAPI keeps one JSON file per login in its auth directory (`claude-…-<email>.json`). This
/// finds the file whose `email` matches and calls the same usage endpoint as `ClaudeProvider`
/// with its access token. CLIProxyAPI refreshes the token while it runs; LimitsBar only reads it, so
/// the proxy's login is never rotated or signed out.
public struct ClaudeProxyProvider: UsageProvider {
    public let id: ProviderID
    let account: Config.ClaudeAccount

    public init(_ account: Config.ClaudeAccount) {
        self.account = account
        self.id = account.providerID
    }

    public func fetch() async -> ProviderSnapshot {
        await snapshot {
            let auth = try Self.findAuth(email: account.email, in: account.authDirectory)
            if (auth["disabled"] as? Bool) == true {
                throw ProviderError.failed(L("This login is turned off in CLIProxyAPI"))
            }
            guard let token = auth["access_token"] as? String, !token.isEmpty else {
                throw ProviderError.failed(Lf("No CLIProxyAPI login found for %@", account.email))
            }
            if let expiry = Dates.iso(auth["expired"]), expiry < Date() {
                throw ProviderError.stale(L("CLIProxyAPI hasn't refreshed this login. Check that it is running."))
            }
            return ProviderSnapshot(provider: id, plan: account.email, windows: try await ClaudeProvider.usage(token: token))
        }
    }

    /// The Claude auth file in `dir` whose email matches (case-insensitive).
    static func findAuth(email: String, in dir: URL) throws -> [String: Any] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        where file.lastPathComponent.hasPrefix("claude-") && file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file), let auth = try? JSONObject.parse(data) else { continue }
            if auth["type"] as? String == "claude", (auth["email"] as? String)?.lowercased() == email.lowercased() {
                return auth
            }
        }
        throw ProviderError.failed(Lf("No CLIProxyAPI login found for %@", email))
    }
}
