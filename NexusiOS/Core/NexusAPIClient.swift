import Foundation

/// A failed Nexus API call. FastAPI answers errors as `{"detail": ...}`; some
/// routes put a machine-readable `code` in there too (e.g. the time clock's
/// `bod_required`), so the raw payload is kept for callers that need it.
struct NexusAPIError: LocalizedError {
    let status: Int
    let detail: String
    let code: String
    let payload: Data

    var errorDescription: String? {
        if !detail.isEmpty { return detail }
        // Azure's own 502/503/504 come with no body: the server is restarting.
        if (502...504).contains(status) { return "Nexus is busy right now. Please try again in a minute." }
        return "The server answered \(status)."
    }

    var isConflict: Bool { status == 409 }
    var isForbidden: Bool { status == 403 }
    var isNotFound: Bool { status == 404 }

    init(status: Int, payload: Data) {
        self.status = status
        self.payload = payload
        // detail is either a string or an object like {code, message}.
        let json = try? JSONSerialization.jsonObject(with: payload) as? [String: Any]
        if let text = json?["detail"] as? String {
            detail = text
            code = ""
        } else if let obj = json?["detail"] as? [String: Any] {
            detail = (obj["message"] as? String) ?? (obj["detail"] as? String) ?? ""
            code = (obj["code"] as? String) ?? ""
        } else {
            detail = (json?["message"] as? String) ?? ""
            code = (json?["code"] as? String) ?? ""
        }
    }
}

/// Bearer-token HTTP client for the Nexus backend — the same endpoints the
/// web app calls from frontend/src/api.js. Every module's live service is a
/// thin wrapper over this. `token` supplies a fresh Entra access token per
/// request (MSAL, once sign-in exists).
struct NexusAPIClient: Sendable {
    let baseURL: URL
    let token: @Sendable () async throws -> String
    var session: URLSession = .shared

    // MARK: Requests

    func get<Reply: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> Reply {
        try await send("GET", path, query: query, body: EmptyBody?.none)
    }

    func post<Reply: Decodable>(_ path: String, body: (some Encodable)? = EmptyBody?.none, query: [String: String] = [:]) async throws -> Reply {
        try await send("POST", path, query: query, body: body)
    }

    func patch<Reply: Decodable>(_ path: String, body: some Encodable) async throws -> Reply {
        try await send("PATCH", path, query: [:], body: body)
    }

    func put<Reply: Decodable>(_ path: String, body: some Encodable) async throws -> Reply {
        try await send("PUT", path, query: [:], body: body)
    }

    func delete(_ path: String) async throws {
        _ = try await perform("DELETE", path, query: [:], body: EmptyBody?.none)
    }

    /// For routes whose reply the caller doesn't need (204s, `{ok: true}`).
    func fire(_ method: String, _ path: String, body: (some Encodable)? = EmptyBody?.none, query: [String: String] = [:]) async throws {
        _ = try await perform(method, path, query: query, body: body)
    }

    /// The reply's raw bytes, for files (`/files/view` redirects to a signed
    /// storage URL, which URLSession follows).
    func data(_ path: String, query: [String: String] = [:]) async throws -> Data {
        try await perform("GET", path, query: query, body: EmptyBody?.none)
    }

    func send<Reply: Decodable>(_ method: String, _ path: String, query: [String: String], body: (some Encodable)?) async throws -> Reply {
        let data = try await perform(method, path, query: query, body: body)
        return try JSONDecoder().decode(Reply.self, from: data)
    }

    // MARK: Transport

    private func perform(_ method: String, _ path: String, query: [String: String], body: (some Encodable)?) async throws -> Data {
        var url = baseURL.appending(path: path)
        if !query.isEmpty {
            url.append(queryItems: query.map { URLQueryItem(name: $0.key, value: $0.value) })
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        // Reads ride out a server restart or warm-up the way the web's api.js
        // does: 5xx answers and dropped connections get 4 attempts, 1s/2s/4s
        // apart. Writes get one attempt, since they may have gone through.
        let retries = method == "GET" || method == "HEAD"
        var attempt = 0
        while true {
            do {
                let (data, response) = try await session.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<300).contains(status) else {
                    throw NexusAPIError(status: status, payload: data)
                }
                // 204 and empty bodies decode as JSON null.
                return data.isEmpty ? Data("null".utf8) : data
            } catch {
                guard retries, attempt < 3, Self.isTransient(error) else { throw error }
                try await Task.sleep(for: .seconds(1 << attempt))
                attempt += 1
            }
        }
    }

    /// A server error or a dropped connection, which is worth another try.
    private static func isTransient(_ error: Error) -> Bool {
        if let api = error as? NexusAPIError { return api.status >= 500 }
        guard let url = error as? URLError else { return false }
        return [.timedOut, .networkConnectionLost, .cannotConnectToHost, .notConnectedToInternet].contains(url.code)
    }
}

/// Placeholder for requests with no body. Internal (not private) because it
/// appears in default arguments, which callers in other files inline.
struct EmptyBody: Encodable {}

/// Body for routes that take a single JSON value, e.g. `{"body": "..."}`.
typealias JSONBody = [String: JSONValue]

/// A JSON scalar/array/object, for ad-hoc request bodies without a struct.
enum JSONValue: Encodable, ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral,
                ExpressibleByFloatLiteral, ExpressibleByNilLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    case string(String), bool(Bool), int(Int), double(Double), null
    case array([JSONValue]), object([String: JSONValue])

    init(stringLiteral value: String) { self = .string(value) }
    init(booleanLiteral value: Bool) { self = .bool(value) }
    init(integerLiteral value: Int) { self = .int(value) }
    init(floatLiteral value: Double) { self = .double(value) }
    init(nilLiteral: ()) { self = .null }
    init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    init(dictionaryLiteral elements: (String, JSONValue)...) { self = .object(Dictionary(uniqueKeysWithValues: elements)) }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .int(let v): try c.encode(v)
        case .double(let v): try c.encode(v)
        case .null: try c.encodeNil()
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }
}
