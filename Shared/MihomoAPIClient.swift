import Foundation

/// Talks to mihomo's external-controller REST API on loopback.
struct MihomoAPIClient {
    let port: Int
    let secret: String
    var timeout: TimeInterval = 4

    struct Totals {
        let upload: Int64
        let download: Int64
    }

    /// One entry of `GET /proxies`; a `Selector` carries the switchable nodes.
    struct ProxySnapshot: Decodable {
        let type: String
        let now: String?
        let all: [String]?

        var isSelector: Bool { type == "Selector" }
    }

    private struct ConnectionsResponse: Decodable {
        let uploadTotal: Int64?
        let downloadTotal: Int64?
    }

    private struct ProxiesResponse: Decodable {
        let proxies: [String: ProxySnapshot]
    }

    func fetchTotals() async throws -> Totals {
        guard let url = URL(string: "http://127.0.0.1:\(port)/connections") else {
            throw APIError.invalidEndpoint
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        if !secret.isEmpty {
            request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw APIError.httpStatus(http.statusCode)
        }

        let decoded = try JSONDecoder().decode(ConnectionsResponse.self, from: data)
        return Totals(upload: decoded.uploadTotal ?? 0, download: decoded.downloadTotal ?? 0)
    }

    /// Returns every proxy and group the core knows about, keyed by name.
    func fetchProxies() async throws -> [String: ProxySnapshot] {
        try JSONDecoder().decode(ProxiesResponse.self, from: await get("/proxies")).proxies
    }

    /// Selects `nodeName` inside the `Selector` group named `groupName`.
    /// The core persists the choice itself, so no extra storage is needed here.
    func selectProxy(_ nodeName: String, inGroup groupName: String) async throws {
        struct Selection: Encodable { let name: String }

        guard let url = endpoint("/proxies/\(groupName)") else {
            throw APIError.invalidEndpoint
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        authorize(&request)
        request.httpBody = try JSONEncoder().encode(Selection(name: nodeName))

        let (_, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw APIError.httpStatus(http.statusCode)
        }
    }

    // MARK: - Request plumbing

    private func endpoint(_ path: String) -> URL? {
        var components = URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = port
        let encodedPath = path.split(separator: "/")
            .map { Self.encodePathComponent(String($0)) }
            .joined(separator: "/")
        components.percentEncodedPath = "/" + encodedPath
        return components.url
    }

    private func authorize(_ request: inout URLRequest) {
        if !secret.isEmpty {
            request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        }
    }

    private func get(_ path: String) async throws -> Data {
        guard let url = endpoint(path) else { throw APIError.invalidEndpoint }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        authorize(&request)

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw APIError.httpStatus(http.statusCode)
        }
        return data
    }

    /// Percent-encodes a path component, including "/" (mihomo's escape form is "%2F").
    private static func encodePathComponent(_ component: String) -> String {
        component.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? component
    }

    enum APIError: LocalizedError {
        case invalidEndpoint
        case httpStatus(Int)

        var errorDescription: String? {
            switch self {
            case .invalidEndpoint:
                return "无效的外部控制器地址"
            case .httpStatus(let status):
                return "外部控制器返回 HTTP \(status)"
            }
        }
    }
}
