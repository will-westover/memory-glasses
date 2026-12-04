import Foundation

enum APIError: LocalizedError {
    case badAddress
    case status(Int)

    var errorDescription: String? {
        switch self {
        case .badAddress: "The server address isn't a valid URL."
        case .status(401): "The server refused the token."
        case .status(let code): "The server answered with error \(code)."
        }
    }

    var isRefusal: Bool {
        guard case .status(let code) = self else { return false }

        return (400..<500).contains(code) && ![401, 403, 408, 429].contains(code)
    }
}

extension Error {
    var isCancellation: Bool {
        self is CancellationError || (self as? URLError)?.code == .cancelled
    }
}

struct API {
    static let defaultAddress = built("ServerAddress") ?? "http://127.0.0.1:8000"
    static let defaultToken = built("ServerToken") ?? ""

    let address: String
    let token: String

    static var current: API {
        return API(
            address: saved("serverAddress") ?? defaultAddress,
            token: saved("serverToken") ?? defaultToken
        )
    }

    private static func built(_ key: String) -> String? {
        let value = Bundle.main.object(forInfoDictionaryKey: key) as? String

        return value?.isEmpty == false ? value : nil
    }

    private static func saved(_ key: String) -> String? {
        let value = UserDefaults.standard.string(forKey: key)

        return value?.isEmpty == false ? value : nil
    }

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom(decodeDate)

        return decoder
    }()

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase

        return encoder
    }()

    private static let dates = ISO8601DateFormatter()

    static func timestamp(_ date: Date) -> String {
        dates.string(from: date)
    }

    @Sendable static func decodeDate(_ decoder: Decoder) throws -> Date {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        let wholeSeconds = text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)

        guard let date = dates.date(from: wholeSeconds) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "not a date: \(text)")
        }

        return date
    }

    static func check(_ response: URLResponse) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0

        guard (200..<300).contains(status) else {
            throw APIError.status(status)
        }
    }

    func request(_ path: String, query: [String: String] = [:], method: String = "GET", body: Data? = nil) throws -> URLRequest {
        guard var components = URLComponents(string: address.trimmingCharacters(in: .whitespaces) + path) else {
            throw APIError.badAddress
        }

        if !query.isEmpty {
            let items = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            components.queryItems = (components.queryItems ?? []) + items
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }

        guard let url = components.url else {
            throw APIError.badAddress
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.timeoutInterval = 60

        if body != nil {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        return request
    }

    func data(for request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request, delegate: TokenStaysHome())
        try API.check(response)

        return data
    }

    private func call(_ method: String, _ path: String, query: [String: String] = [:],
                      body: (any Encodable)? = nil) async throws -> Data {
        let encoded = try body.map { try API.encoder.encode($0) }

        return try await data(for: request(path, query: query, method: method, body: encoded))
    }

    func get<Result: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> Result {
        try API.decoder.decode(Result.self, from: await call("GET", path, query: query))
    }

    func post<Result: Decodable>(_ path: String, body: (any Encodable)? = nil) async throws -> Result {
        try API.decoder.decode(Result.self, from: await call("POST", path, body: body))
    }

    func post(_ path: String, body: (any Encodable)? = nil) async throws {
        _ = try await call("POST", path, body: body)
    }

    func put<Result: Decodable>(_ path: String, body: any Encodable) async throws -> Result {
        try API.decoder.decode(Result.self, from: await call("PUT", path, body: body))
    }

    func put(_ path: String, body: any Encodable) async throws {
        _ = try await call("PUT", path, body: body)
    }

    func delete(_ path: String) async throws {
        _ = try await call("DELETE", path)
    }

    func download(_ path: String, query: [String: String] = [:]) async throws -> Data {
        try await call("GET", path, query: query)
    }

    func events(_ path: String, body: any Encodable) async throws -> ServerEvents {
        var request = try request(path, method: "POST", body: API.encoder.encode(body))
        request.timeoutInterval = 180
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")

        let (bytes, response) = try await URLSession.shared.bytes(for: request, delegate: TokenStaysHome())
        try API.check(response)

        return ServerEvents(lines: bytes.lines)
    }

    func wake() async throws {
        _ = try await download("/settings")
    }
}

final class TokenStaysHome: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        guard request.url?.host != task.originalRequest?.url?.host else { return request }

        var next = request
        next.setValue(nil, forHTTPHeaderField: "Authorization")

        return next
    }
}
