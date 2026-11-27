import Foundation
import Observation

/// Holds the signed-in Splunk connection. Token lives in the Keychain, the rest in UserDefaults.
@Observable
final class SessionStore {
    struct Connection: Equatable {
        let baseURL: URL
        let username: String
        let tokenExpiry: Date?
    }

    private(set) var connection: Connection?
    private(set) var client: SplunkClient?
    /// Shown on the login screen, e.g. after the token expired.
    var notice: String?

    private enum Key {
        static let server = "server"
        static let username = "username"
        static let tokenExpiry = "tokenExpiry"
        static let token = "splunkToken"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        restore()
    }

    /// A client built from the stored token, for code that runs without the UI (App Intents).
    /// Returns nil when nobody is signed in or the token has expired.
    static func storedClient(defaults: UserDefaults = .standard) -> SplunkClient? {
        guard let token = Keychain.get(Key.token),
              let server = defaults.string(forKey: Key.server),
              let url = URL(string: server)
        else { return nil }
        if let expiry = defaults.object(forKey: Key.tokenExpiry) as? Double,
           Date(timeIntervalSince1970: expiry) < .now {
            return nil
        }
        return SplunkClient(baseURL: url, token: token)
    }

    var lastServer: String { defaults.string(forKey: Key.server) ?? "" }
    var lastUsername: String { defaults.string(forKey: Key.username) ?? "" }

    func signIn(server: String, username: String, password: String) async throws {
        let url = try ServerAddress.parse(server)
        let token = try await SplunkClient.createToken(baseURL: url, username: username, password: password)
        try store(baseURL: url, username: username, token: token)
    }

    func signIn(server: String, token: String) async throws {
        let url = try ServerAddress.parse(server)
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let username = try await SplunkClient(baseURL: url, token: token).currentUsername()
        try store(baseURL: url, username: username, token: token)
    }

    func signOut(notice: String? = nil) {
        Keychain.delete(Key.token)
        defaults.removeObject(forKey: Key.tokenExpiry)
        connection = nil
        client = nil
        self.notice = notice
    }

    private func store(baseURL: URL, username: String, token: String) throws {
        try Keychain.set(token, for: Key.token)
        let expiry = JWT.expiry(of: token)
        defaults.set(baseURL.absoluteString, forKey: Key.server)
        defaults.set(username, forKey: Key.username)
        defaults.set(expiry?.timeIntervalSince1970, forKey: Key.tokenExpiry)
        activate(baseURL: baseURL, username: username, token: token, expiry: expiry)
        notice = nil
    }

    private func restore() {
        guard let token = Keychain.get(Key.token),
              let server = defaults.string(forKey: Key.server),
              let url = URL(string: server)
        else { return }
        let expiry = defaults.object(forKey: Key.tokenExpiry) as? Double
        let expiryDate = expiry.map(Date.init(timeIntervalSince1970:))
        if let expiryDate, expiryDate < .now {
            signOut(notice: String(localized: "Your Splunk token has expired. Please sign in again."))
            return
        }
        activate(baseURL: url, username: lastUsername, token: token, expiry: expiryDate)
    }

    private func activate(baseURL: URL, username: String, token: String, expiry: Date?) {
        connection = Connection(baseURL: baseURL, username: username, tokenExpiry: expiry)
        client = SplunkClient(baseURL: baseURL, token: token)
    }
}
