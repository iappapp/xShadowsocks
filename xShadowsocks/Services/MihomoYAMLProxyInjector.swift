import Foundation

/// Merges a node-list response into a YAML template that may be missing them.
///
/// Some providers return two different payloads: a complete config template with
/// every group/rule, and a node catalogue. The groups can still reference the whole
/// catalogue, so the template alone is often unparseable. This keeps the original
/// `proxy-groups` and `rules` untouched and only appends missing proxies.
enum MihomoYAMLProxyInjector {
    static func injecting(_ nodes: [ServerNode], into yaml: String) -> String {
        guard !nodes.isEmpty else { return yaml }

        let normalized = MihomoConfigFileStore.normalizeForMihomoYAML(yaml)
        let lines = normalized.components(separatedBy: "\n")

        // Preserve the user's proxy definitions, including their original order.
        let existingProxyNames = Set(
            MihomoYAMLConfigParser.parseProxies(from: normalized).map { $0.name }
        )
        let missingNodes = nodes.filter { !existingProxyNames.contains($0.name) }
        guard !missingNodes.isEmpty else { return normalized }

        guard let proxyRange = sectionRange(named: "proxies", in: lines) else {
            return yaml
        }

        var updated = lines
        let insertIndex = proxyRange.upperBound
        updated.insert(contentsOf: missingNodes.map(renderProxy), at: insertIndex)
        return updated.joined(separator: "\n")
    }

    private static func sectionRange(named name: String, in lines: [String]) -> Range<Int>? {
        guard let start = lines.firstIndex(where: { line in
            guard !line.hasPrefix(" "), !line.hasPrefix("\t") else { return false }
            return line.trimmingCharacters(in: .whitespaces).hasPrefix("\(name):")
        }) else { return nil }

        var end = start + 1
        while end < lines.count {
            let line = lines[end]
            if !line.hasPrefix(" "), !line.hasPrefix("\t"), !line.trimmingCharacters(in: .whitespaces).isEmpty {
                break
            }
            end += 1
        }
        return start..<end
    }

    private static func renderProxy(_ node: ServerNode) -> String {
        var fields: [String] = [
            "name: \(quoted(node.name))",
            "type: \(node.nodeType)",
            "server: \(quoted(node.host))",
            "port: \(node.port)"
        ]

        if !node.password.isEmpty { fields.append("password: \(quoted(node.password))") }
        if let method = node.method, !method.isEmpty { fields.append("cipher: \(quoted(method))") }
        if let sni = node.sni, !sni.isEmpty { fields.append("sni: \(quoted(sni))") }
        if let network = node.network, !network.isEmpty { fields.append("network: \(quoted(network))") }
        if let flow = node.flow, !flow.isEmpty { fields.append("flow: \(quoted(flow))") }
        var realityOpts: [String] = []
        if let publicKey = node.publicKey, !publicKey.isEmpty {
            realityOpts.append("public-key: \(quoted(publicKey))")
        }
        if let shortId = node.shortId, !shortId.isEmpty {
            realityOpts.append("short-id: \(quoted(shortId))")
        }
        if !realityOpts.isEmpty {
            fields.append("reality-opts: {\(realityOpts.joined(separator: ", "))}")
        }
        if let fingerprint = node.clientFingerprint, !fingerprint.isEmpty {
            fields.append("client-fingerprint: \(quoted(fingerprint))")
        }
        if let serviceName = node.serviceName, !serviceName.isEmpty {
            fields.append("servername: \(quoted(serviceName))")
        }
        if node.tls == true { fields.append("tls: true") }
        if let skipCertVerify = node.skipCertVerify { fields.append("skip-cert-verify: \(skipCertVerify)") }

        return "    - {\(fields.joined(separator: ", "))}"
    }

    private static func quoted(_ value: String) -> String {
        "\"\(value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\""
    }
}
