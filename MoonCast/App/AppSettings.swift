import Foundation

extension String {
    /// Returns nil when the trimmed string is empty.
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// Small persisted preferences shared by the shell and the native player.
final class AppSettings {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let serverURL = "mooncast.serverURL"
        static let authToken = "mooncast.authToken"
        static let recentServers = "mooncast.recentServers"
        static let preferredQuality = "mooncast.preferredQuality"
    }

    private init() {}

    /// Normalized server origin, e.g. `http://192.168.1.10:5220`.
    var serverURL: String? {
        get { defaults.string(forKey: Keys.serverURL)?.nonEmpty }
        set { defaults.set(newValue, forKey: Keys.serverURL) }
    }

    /// Token synced from the web shell (`syncAuthToken`) or player payload, used for native API calls.
    var authToken: String? {
        get { defaults.string(forKey: Keys.authToken)?.nonEmpty }
        set { defaults.set(newValue, forKey: Keys.authToken) }
    }

    /// "auto" | "4k" | "1080p" | "720p" | "low" — which transcoded HLS stream the native player should prefer.
    var preferredQuality: String {
        get {
            let value = defaults.string(forKey: Keys.preferredQuality) ?? "auto"
            return ["auto", "4k", "1080p", "720p", "low"].contains(value) ? value : "auto"
        }
        set { defaults.set(newValue, forKey: Keys.preferredQuality) }
    }

    var recentServers: [String] {
        get { defaults.stringArray(forKey: Keys.recentServers) ?? [] }
        set { defaults.set(newValue, forKey: Keys.recentServers) }
    }

    func rememberServer(_ origin: String) {
        var list = recentServers.filter { $0 != origin }
        list.insert(origin, at: 0)
        if list.count > 5 {
            list = Array(list.prefix(5))
        }
        recentServers = list
    }

    /// Accepts things like `192.168.1.5:5220`, `http://nas.local:5220/#/home`, `https://mc.example.com/`
    /// and returns a clean `scheme://host[:port]` origin. Returns nil when the address is unusable.
    static func normalizeServerURL(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        if text.contains("://") {
            let lower = text.lowercased()
            guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else { return nil }
        } else {
            text = "http://" + text
        }

        if let hashIndex = text.firstIndex(of: "#") {
            text = String(text[..<hashIndex])
        }

        guard
            let components = URLComponents(string: text),
            let scheme = components.scheme?.lowercased(),
            scheme == "http" || scheme == "https",
            let host = components.host?.nonEmpty
        else {
            return nil
        }

        var port = components.port
        if (scheme == "http" && port == 80) || (scheme == "https" && port == 443) {
            port = nil
        }
        let hostText = host.lowercased()
        let hostPart = hostText.contains(":") ? "[\(hostText)]" : hostText
        let portPart = port.map { ":\($0)" } ?? ""
        return "\(scheme)://\(hostPart)\(portPart)"
    }
}
