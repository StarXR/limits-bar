import Foundation

/// User configuration, stored as JSON at `~/.config/limits-bar/config.json`
/// (or `$XDG_CONFIG_HOME/limits-bar/config.json`). Every field is optional.
///
///     {
///       "menuBar": "compact",
///       "enabled": ["claude", "codex"],
///       "alerts": { "enabled": true, "thresholds": [20, 5], "muted": ["codex/Week"] },
///       "custom": [
///         { "id": "gemini", "name": "Gemini", "tag": "G",
///           "command": ["~/bin/gemini-quota"], "timeout": 30 }
///       ]
///     }
public struct Config: Codable, Equatable, Sendable {
    /// "compact" (default), "bars" or "numbers".
    public var menuBar: String?
    /// Built-in provider ids to turn on. Built-ins stay off, and their credentials unread, until
    /// they are listed here. Custom providers are on unless listed in `disabled`.
    public var enabled: [String]?
    /// Provider ids to turn off. This wins over `enabled`.
    public var disabled: [String]?
    /// App that "Edit config.json…" opens: a name ("Sublime Text"), bundle id or path to the .app.
    public var editor: String?
    /// Low-limit notifications.
    public var alerts: Alerts?
    /// Extra providers backed by a command that prints usage JSON.
    public var custom: [CustomProvider]
    /// Extra Claude accounts signed in through CLIProxyAPI, each shown as its own row.
    public var claudeAccounts: [ClaudeAccount]?

    public init(menuBar: String? = nil, enabled: [String]? = nil, disabled: [String]? = nil,
                alerts: Alerts? = nil, custom: [CustomProvider] = []) {
        self.menuBar = menuBar
        self.enabled = enabled
        self.disabled = disabled
        self.alerts = alerts
        self.custom = custom
    }

    public struct Alerts: Codable, Equatable, Sendable {
        public static let defaultThresholds: [Double] = [20, 5]

        /// Defaults to true.
        public var enabled: Bool?
        /// Remaining-percent levels that trigger a notification. Defaults to [20, 5].
        public var thresholds: [Double]?
        /// "provider/window" keys (e.g. "codex/Week") that should never notify.
        public var muted: [String]?

        public init(enabled: Bool? = nil, thresholds: [Double]? = nil, muted: [String]? = nil) {
            self.enabled = enabled
            self.thresholds = thresholds
            self.muted = muted
        }

        public var isEnabled: Bool { enabled ?? true }
        /// Valid levels only (finite, 0...100), highest first, without duplicates.
        public var effectiveThresholds: [Double] {
            Array(Set((thresholds ?? Self.defaultThresholds).filter { $0.isFinite && (0...100).contains($0) }))
                .sorted(by: >)
        }
    }

    public var effectiveAlerts: Alerts { alerts ?? Alerts() }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        menuBar = try c.decodeIfPresent(String.self, forKey: .menuBar)
        editor = try c.decodeIfPresent(String.self, forKey: .editor)
        enabled = try c.decodeIfPresent([String].self, forKey: .enabled)
        disabled = try c.decodeIfPresent([String].self, forKey: .disabled)
        alerts = try c.decodeIfPresent(Alerts.self, forKey: .alerts)
        custom = try c.decodeIfPresent([CustomProvider].self, forKey: .custom) ?? []
        claudeAccounts = try c.decodeIfPresent([ClaudeAccount].self, forKey: .claudeAccounts)
    }

    /// A Claude login kept by CLIProxyAPI, found by its email in CLIProxyAPI's auth directory.
    public struct ClaudeAccount: Codable, Equatable, Sendable {
        public var email: String
        /// Row name; defaults to "Claude (email)".
        public var name: String?
        /// Menu bar letters; defaults to "C" plus the first letter of the email.
        public var tag: String?
        /// CLIProxyAPI's `auth-dir`; defaults to ~/.cli-proxy-api.
        public var authDir: String?

        public init(email: String, name: String? = nil, tag: String? = nil, authDir: String? = nil) {
            self.email = email
            self.name = name
            self.tag = tag
            self.authDir = authDir
        }

        public var authDirectory: URL {
            URL(fileURLWithPath: ((authDir ?? "~/.cli-proxy-api") as NSString).expandingTildeInPath)
        }

        public var providerID: ProviderID {
            let defaultTag = "C" + email.prefix(1).uppercased()
            return ProviderID(id: "claude:" + email.lowercased(),
                              displayName: name ?? "Claude (\(email))",
                              shortTag: tag.flatMap { $0.isEmpty ? nil : String($0.prefix(2)) } ?? defaultTag)
        }
    }

    /// Claude accounts with an email, one per email (first one wins).
    public var validClaudeAccounts: [ClaudeAccount] {
        var seen = Set<String>()
        return (claudeAccounts ?? []).filter { !$0.email.isEmpty && seen.insert($0.email.lowercased()).inserted }
    }

    public struct CustomProvider: Codable, Equatable, Sendable {
        public var id: String
        public var name: String
        /// Menu bar letter; defaults to the first letter of `name`.
        public var tag: String?
        /// Program and arguments. `~` is expanded; a bare name is looked up on PATH.
        public var command: [String]
        public var timeout: Double?

        /// `timeout` clamped to 1...300 seconds (default 60).
        public var effectiveTimeout: TimeInterval {
            guard let t = timeout, t.isFinite else { return 60 }
            return min(300, max(1, t))
        }

        public init(id: String, name: String, tag: String? = nil, command: [String], timeout: Double? = nil) {
            self.id = id
            self.name = name
            self.tag = tag
            self.command = command
            self.timeout = timeout
        }

        public var providerID: ProviderID {
            ProviderID(id: id, displayName: name,
                       shortTag: tag.flatMap { $0.isEmpty ? nil : String($0.prefix(2)) } ?? String(name.prefix(1)).uppercased())
        }
    }

    public func isEnabled(_ id: ProviderID) -> Bool {
        if (disabled ?? []).contains(id.id) { return false }
        let isBuiltIn = ProviderID.builtIns.contains { $0.id == id.id }
        return !isBuiltIn || (enabled ?? []).contains(id.id)
    }

    /// Built-ins in their usual order, each replaced in place by a custom provider with its id, then
    /// the extra Claude accounts, then the other custom providers.
    public var allProviderIDs: [ProviderID] {
        let overrides = Dictionary(validCustom.map { ($0.id, $0.providerID) }, uniquingKeysWith: { a, _ in a })
        let builtIn = Set(ProviderID.builtIns.map(\.id))
        return ProviderID.builtIns.map { overrides[$0.id] ?? $0 }
            + validClaudeAccounts.map(\.providerID)
            + validCustom.filter { !builtIn.contains($0.id) }.map(\.providerID)
    }

    /// Custom providers with a usable, unique id (first one wins). One with a built-in's id replaces
    /// that built-in: a script someone set up for a service before LimitsBar supported it keeps working.
    public var validCustom: [CustomProvider] {
        var seen = Set<String>()
        return custom.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
    }

    // MARK: - File

    public static var fileURL: URL {
        (Env.value("XDG_CONFIG_HOME").map { URL(fileURLWithPath: $0) }
            ?? Env.home.appendingPathComponent(".config"))
            .appendingPathComponent("limits-bar/config.json")
    }

    /// Loads the config. A missing file is an empty config; a broken file is reported, not overwritten.
    public static func load(from url: URL = fileURL) -> (Config, String?) {
        guard let data = try? Data(contentsOf: url) else { return (Config(), nil) }
        do {
            return (try JSONDecoder().decode(Config.self, from: data), nil)
        } catch {
            return (Config(), Lf("config.json could not be read: %@", error.localizedDescription))
        }
    }

    public func save(to url: URL = fileURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try enc.encode(self).write(to: url, options: .atomic)
    }
}
