import Foundation

nonisolated enum SplunkError: LocalizedError, Equatable {
    case invalidServer
    case unauthorized
    case server(status: Int, message: String?)
    case missingToken
    case jobFailed(String?)
    case timeout

    var errorDescription: String? {
        switch self {
        case .invalidServer:
            String(localized: "The server address is not valid.")
        case .unauthorized:
            String(localized: "Splunk rejected the credentials.")
        case .server(let status, let message):
            message ?? String(localized: "Splunk returned HTTP \(status).")
        case .missingToken:
            String(localized: "Splunk did not return a token.")
        case .jobFailed(let message):
            message ?? String(localized: "The search job failed.")
        case .timeout:
            String(localized: "The search took too long.")
        }
    }
}

/// Talks to the Splunk Management REST API (port 8089).
actor SplunkClient {
    nonisolated let baseURL: URL
    private let token: String
    private let session: URLSession
    private let decoder = JSONDecoder()

    init(baseURL: URL, token: String, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.token = token
        self.session = session
    }

    // MARK: Auth

    /// Creates a Splunk authentication token using a username and password (the password is not stored).
    static func createToken(
        baseURL: URL, username: String, password: String, session: URLSession = .shared
    ) async throws -> String {
        let basic = Data("\(username):\(password)".utf8).base64EncodedString()
        let request = SplunkRequest.make(
            baseURL: baseURL, path: "services/authorization/tokens", method: "POST",
            form: [
                ("name", username),
                ("audience", "LogLantern iOS"),
                ("expires_on", "+30d"),
                ("output_mode", "json"),
            ],
            authorization: "Basic \(basic)"
        )
        let data = try await SplunkRequest.send(request, session: session)
        let feed = try JSONDecoder().decode(SplunkFeed<SplunkTokenContent>.self, from: data)
        guard let token = feed.entry.first?.content?.token, !token.isEmpty else {
            throw SplunkError.missingToken
        }
        return token
    }

    /// Returns the user the token belongs to. Also a cheap way to validate a token.
    func currentUsername() async throws -> String {
        let data = try await send(path: "services/authentication/current-context")
        let feed = try decoder.decode(SplunkFeed<SplunkCurrentContext>.self, from: data)
        return feed.entry.first?.content?.username ?? ""
    }

    // MARK: Search

    func search(
        _ spl: String,
        timeRange: TimeRange,
        maxResults: Int = 1000,
        timeout: Duration = .seconds(300),
        progress: @escaping @Sendable @MainActor (Double) -> Void
    ) async throws -> SearchResult {
        let sid = try await createJob(spl, timeRange: timeRange)
        do {
            try await waitForJob(sid, timeout: timeout, progress: progress)
            return try await results(sid, count: maxResults)
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled {
                Task { try? await self.cancelJob(sid) }
            }
            throw error
        }
    }

    func createJob(_ spl: String, timeRange: TimeRange) async throws -> String {
        var form = [("search", SPL.normalized(spl)), ("output_mode", "json")]
        if let earliest = timeRange.earliest {
            form.append(("earliest_time", earliest))
            form.append(("latest_time", "now"))
        }
        let data = try await send(path: "services/search/jobs", method: "POST", form: form)
        return try decoder.decode(SplunkJobCreated.self, from: data).sid
    }

    func status(_ sid: String) async throws -> SplunkJobStatus {
        let data = try await send(path: "services/search/jobs/\(sid)")
        guard let status = try decoder.decode(SplunkFeed<SplunkJobStatus>.self, from: data).entry.first?.content else {
            throw SplunkError.jobFailed(nil)
        }
        return status
    }

    func results(_ sid: String, count: Int) async throws -> SearchResult {
        let data = try await send(path: "services/search/jobs/\(sid)/results", query: [("count", String(count))])
        return SearchResult(response: try decoder.decode(SplunkResultsResponse.self, from: data))
    }

    func cancelJob(_ sid: String) async throws {
        _ = try await send(path: "services/search/jobs/\(sid)/control", method: "POST", form: [("action", "cancel")])
    }

    private func waitForJob(
        _ sid: String, timeout: Duration, progress: @escaping @Sendable @MainActor (Double) -> Void
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        var interval = Duration.milliseconds(250)
        while true {
            try Task.checkCancellation()
            let status = try await status(sid)
            await progress(status.doneProgress)
            if status.isFailed || status.dispatchState == "FAILED" {
                let message = status.messages.first { $0.type == "FATAL" || $0.type == "ERROR" }?.text
                throw SplunkError.jobFailed(message)
            }
            if status.isDone { return }
            if ContinuousClock.now >= deadline { throw SplunkError.timeout }
            try await Task.sleep(for: interval)
            interval = min(interval * 2, .seconds(2))
        }
    }

    private func send(
        path: String, method: String = "GET", query: [(String, String)] = [], form: [(String, String)]? = nil
    ) async throws -> Data {
        let request = SplunkRequest.make(
            baseURL: baseURL, path: path, method: method, query: query, form: form,
            authorization: "Bearer \(token)"
        )
        return try await SplunkRequest.send(request, session: session)
    }
}

// MARK: - Request helpers

nonisolated enum SplunkRequest {
    static func make(
        baseURL: URL, path: String, method: String,
        query: [(String, String)] = [], form: [(String, String)]? = nil,
        authorization: String
    ) -> URLRequest {
        var url = baseURL.appending(path: path)
        var items = [URLQueryItem(name: "output_mode", value: "json")]
        items += query.map { URLQueryItem(name: $0.0, value: $0.1) }
        if method == "GET" { url.append(queryItems: items) }

        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = method
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let form {
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = formEncode(form)
        }
        return request
    }

    static func send(_ request: URLRequest, session: URLSession) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300:
            return data
        case 401:
            throw SplunkError.unauthorized
        default:
            let message = (try? JSONDecoder().decode(SplunkMessagesResponse.self, from: data))?
                .messages?.compactMap(\.text).joined(separator: "\n")
            throw SplunkError.server(status: status, message: message?.isEmpty == false ? message : nil)
        }
    }

    /// `application/x-www-form-urlencoded` with strict escaping (`+`, `=`, `&`, `|` all escaped).
    static func formEncode(_ pairs: [(String, String)]) -> Data {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func escape(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s }
        return Data(pairs.map { "\(escape($0.0))=\(escape($0.1))" }.joined(separator: "&").utf8)
    }
}

nonisolated enum SPL {
    /// Splunk needs a leading `search` command unless the query starts with a generating command (`| ...`).
    static func normalized(_ query: String) -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("|") || trimmed.lowercased().hasPrefix("search ") { return trimmed }
        return "search \(trimmed)"
    }
}

nonisolated enum ServerAddress {
    /// Accepts `host`, `host:port` or a full URL; defaults to https and the management port 8089.
    static func parse(_ input: String) throws -> URL {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard !text.isEmpty else { throw SplunkError.invalidServer }
        if !text.contains("://") { text = "https://\(text)" }
        guard var components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = components.host, !host.isEmpty
        else { throw SplunkError.invalidServer }
        if components.port == nil { components.port = 8089 }
        components.path = ""
        guard let url = components.url else { throw SplunkError.invalidServer }
        return url
    }
}

nonisolated enum JWT {
    /// Reads the `exp` claim. Splunk tokens are JWTs; static tokens without expiry return nil.
    static func expiry(of token: String) -> Date? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var base64 = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        guard let data = Data(base64Encoded: base64),
              let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let exp = payload["exp"] as? NSNumber
        else { return nil }
        return Date(timeIntervalSince1970: exp.doubleValue)
    }
}
