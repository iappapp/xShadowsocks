import Foundation

/// What a subscription endpoint handed back.
enum SubscriptionPayload {
    /// A complete mihomo/Clash YAML config, plus the proxies parsed from it.
    case config(yaml: String, nodes: [ServerNode])
    /// A bare proxy catalogue: plain or Base64-encoded share URIs.
    case nodeList([ServerNode])

    var nodes: [ServerNode] {
        switch self {
        case .config(_, let nodes): return nodes
        case .nodeList(let nodes): return nodes
        }
    }
}

/// Turns a raw subscription response into a `SubscriptionPayload`.
///
/// Three shapes are recognised, tried in order: a YAML config as-is, Base64 of a
/// share-URI list, and finally anything that still parses as a YAML config.
enum SubscriptionPayloadDecoder {
    static func decode(_ payload: String) -> SubscriptionPayload {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)

        if looksLikeYAMLConfig(trimmed) {
            return .config(
                yaml: trimmed,
                nodes: MihomoProxyListParser.parseProxies(from: trimmed)
            )
        }

        if let decoded = decodeBase64(trimmed) {
            let nodes = ProxyURIParser.parse(decoded)
            if !nodes.isEmpty { return .nodeList(nodes) }
        }

        let nodes = MihomoProxyListParser.parseProxies(from: trimmed)
        return nodes.isEmpty ? .nodeList([]) : .config(yaml: trimmed, nodes: nodes)
    }

    // MARK: - Format detection

    /// Whether the payload carries the top-level keys of a Clash/Mihomo config.
    private static func looksLikeYAMLConfig(_ payload: String) -> Bool {
        if payload.hasPrefix("---") { return true }

        let configKeys = [
            "proxies:",
            "proxy-providers:",
            "proxy-groups:",
            "rule-providers:",
            "rules:",
            "payload:"
        ]
        let lowercased = payload.lowercased()
        return configKeys.contains { lowercased.contains($0) }
    }

    // MARK: - Base64 helper

    /// Decodes URL-safe or standard Base64 text (strips whitespace, fixes padding).
    /// Returns nil if the input is not valid Base64 or decodes to non-UTF8 bytes.
    static func decodeBase64(_ text: String) -> String? {
        let compact = text
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
        guard !compact.isEmpty else { return nil }

        let normalized = compact
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")

        let paddingCount = (4 - normalized.count % 4) % 4
        let padded = normalized + String(repeating: "=", count: paddingCount)

        guard let data = Data(base64Encoded: padded, options: [.ignoreUnknownCharacters]),
              let decoded = String(data: data, encoding: .utf8),
              !decoded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }

        return decoded
    }
}
