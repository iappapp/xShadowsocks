import Foundation

/// Merges a node-list response into a YAML template that may be missing them.
///
/// Some providers return two different payloads: a complete config template with
/// every group/rule, and a node catalogue. The groups can still reference the whole
/// catalogue, so the template alone is often unparseable. This appends missing
/// proxies and makes the main `select` groups carry the node names as well as any
/// group references they already had.
enum MihomoYAMLProxyInjector {
    static func injecting(_ nodes: [ServerNode], into yaml: String) -> String {
        guard !nodes.isEmpty else { return yaml }

        let normalized = MihomoConfigFileStore.normalizeForMihomoYAML(yaml)
        let lines = normalized.components(separatedBy: "\n")

        // Preserve the user's proxy definitions, including their original order.
        let existingProxyNames = Set(
            MihomoYAMLConfigParser.parseProxies(from: normalized).map { $0.name }
        )
        guard let proxyRange = sectionRange(named: "proxies", in: lines) else {
            return yaml
        }

        var updated = lines
        let missingNodes = nodes.filter { !existingProxyNames.contains($0.name) }
        if !missingNodes.isEmpty {
            let proxyHeader = updated[proxyRange.lowerBound]
            if isInlineEmptyArray(proxyHeader) {
                updated.replaceSubrange(
                    proxyRange.lowerBound..<proxyRange.lowerBound + 1,
                    with: ["proxies:"] + missingNodes.map(renderProxy)
                )
            } else {
                updated.insert(contentsOf: missingNodes.map(renderProxy), at: proxyRange.upperBound)
            }
        }

        updated = addingNodesToSelectorGroups(nodes, in: updated)
        return updated.joined(separator: "\n")
    }

    /// `proxies: []` is a complete one-line array. Appending indented list items after
    /// it is invalid YAML, so the header itself must be rewritten into block form.
    private static func isInlineEmptyArray(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces)
            .hasPrefix("proxies: []")
    }

    /// True when the `proxies:` section still carries entries rendered by builds
    /// before the protocol-field fix: anytls without `alpn`, or vless whose secret
    /// was written as `password` instead of `uuid`.
    static func hasLegacyRenderedProxies(in yaml: String) -> Bool {
        let lines = yaml.components(separatedBy: "\n")
        guard let range = sectionRange(named: "proxies", in: lines) else { return false }

        return lines[range].contains { line in
            if line.contains("type: anytls") { return !line.contains("alpn:") }
            if line.contains("type: vless") { return line.contains("password:") }
            return false
        }
    }

    /// Rebuilds the whole `proxies:` section from `nodes`, dropping entries rendered
    /// by older builds so their corrected fields reach the core.
    static func replacingProxiesSection(with nodes: [ServerNode], in yaml: String) -> String {
        let lines = yaml.components(separatedBy: "\n")
        guard let range = sectionRange(named: "proxies", in: lines) else { return yaml }

        var updated = lines
        updated.replaceSubrange(range, with: ["proxies:"] + nodes.map(renderProxy))
        return updated.joined(separator: "\n")
    }

    /// Appends every node not already present to each inline `select` group.
    ///
    /// Providers commonly deliver a template whose main group only references
    /// sub-groups (`自动选择`, `故障转移`). The UI expects the main selector to also
    /// expose individual nodes, so those names are appended while the original group
    /// references stay first.
    private static func addingNodesToSelectorGroups(_ nodes: [ServerNode], in lines: [String]) -> [String] {
        guard let groupRange = sectionRange(named: "proxy-groups", in: lines) else {
            return lines
        }

        var updated = lines
        let groupNames = Set(
            groupRange
                .map { updated[$0] }
                .compactMap(groupName(in:))
        )
        let proxyNames = Set(
            MihomoYAMLConfigParser.parseProxies(from: lines.joined(separator: "\n"))
                .map(\.name)
        )
        let missingConventionalGroups = Set(
            groupRange
                .map { updated[$0] }
                .compactMap(groupProxies(in:))
                .flatMap(flowListItems)
                .map(MihomoYAMLConfigParser.unquote)
                .filter { Self.conventionalSubgroups[$0] != nil && !groupNames.contains($0) }
        )
        let validReferences = groupNames
            .union(proxyNames)
            .union(nodes.map(\.name))
            .union(missingConventionalGroups)
        for index in groupRange where updated.indices.contains(index) {
            if let (_, rewritten) = selectorGroupLine(
                updated[index],
                adding: nodes,
                validReferences: validReferences
            ) {
                updated[index] = rewritten
            }
        }
        if !missingConventionalGroups.isEmpty {
            let generated = missingConventionalGroups
                .sorted { lhs, rhs in
                    Self.conventionalSubgroupOrder[lhs, default: .max] <
                    Self.conventionalSubgroupOrder[rhs, default: .max]
                }
                .map { renderConventionalSubgroup(named: $0, nodes: nodes) }
            updated.insert(contentsOf: generated, at: groupRange.upperBound)
        }
        return updated
    }

    private static let conventionalSubgroups: [String: String] = [
        "自动选择": "url-test",
        "故障转移": "fallback"
    ]

    private static let conventionalSubgroupOrder: [String: Int] = [
        "自动选择": 0,
        "故障转移": 1
    ]

    private static func renderConventionalSubgroup(named name: String, nodes: [ServerNode]) -> String {
        let type = conventionalSubgroups[name] ?? "select"
        let interval = name == "故障转移" ? 7200 : 86400
        let proxyNames = nodes.map { quoted($0.name) }.joined(separator: ", ")
        return "    - { name: \(name), type: \(type), proxies: [\(proxyNames)], url: 'http://cp.cloudflare.com/generate_204', interval: \(interval) }"
    }

    private static func selectorGroupLine(
        _ line: String,
        adding nodes: [ServerNode],
        validReferences: Set<String>
    ) -> (String, String)? {
        let indent = line.prefix(while: { $0 == " " || $0 == "\t" })
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("- {"), trimmed.hasSuffix("}") else { return nil }

        let body = String(trimmed.dropFirst(3).dropLast())
        var fields = MihomoYAMLConfigParser.splitOnCommas(body)
        var isSelector = false
        var proxiesIndex: Int?
        var existingNames = Set<String>()
        var existingItems: [String] = []

        for (index, field) in fields.enumerated() {
            guard let pair = MihomoYAMLConfigParser.keyValuePair(in: field) else { continue }
            switch pair.key {
            case "type":
                isSelector = pair.value == "select"
            case "proxies":
                proxiesIndex = index
                existingItems = flowListItems(in: pair.value)
                existingNames = Set(flowListItems(in: pair.value).map(MihomoYAMLConfigParser.unquote))
            default:
                break
            }
        }

        guard isSelector, let proxiesIndex else { return nil }
        let validItems = existingItems.filter {
            validReferences.contains(MihomoYAMLConfigParser.unquote($0))
        }
        let additions = nodes
            .filter { !existingNames.contains($0.name) }
            .map { quoted($0.name) }
        guard validItems != existingItems || !additions.isEmpty else { return nil }

        fields[proxiesIndex] = "proxies: [\((validItems + additions).joined(separator: ", "))]"
        let proxyValue = String(fields[proxiesIndex].dropFirst("proxies:".count))
            .trimmingCharacters(in: .whitespaces)
        return (proxyValue, "\(indent)- {\(fields.joined(separator: ", "))}")
    }

    private static func groupName(in line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("- {"), trimmed.hasSuffix("}") else { return nil }

        let body = String(trimmed.dropFirst(3).dropLast())
        return MihomoYAMLConfigParser.splitOnCommas(body)
            .compactMap { MihomoYAMLConfigParser.keyValuePair(in: $0) }
            .first { $0.key == "name" }?
            .value
    }

    private static func groupProxies(in line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("- {"), trimmed.hasSuffix("}") else { return nil }

        let body = String(trimmed.dropFirst(3).dropLast())
        return MihomoYAMLConfigParser.splitOnCommas(body)
            .compactMap { MihomoYAMLConfigParser.keyValuePair(in: $0) }
            .first { $0.key == "proxies" }?
            .value
    }

    private static func flowListItems(in value: String) -> [String] {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("["), trimmed.hasSuffix("]") else { return [] }
        let body = String(trimmed.dropFirst().dropLast())
        return MihomoYAMLConfigParser.splitOnCommas(body).filter { !$0.isEmpty }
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

        switch node.nodeType.lowercased() {
        case "vless":
            if !node.password.isEmpty { fields.append("uuid: \(quoted(node.password))") }
            fields.append("encryption: \(quoted(node.encryption ?? "none"))")
        default:
            if !node.password.isEmpty { fields.append("password: \(quoted(node.password))") }
        }
        if let method = node.method, !method.isEmpty { fields.append("cipher: \(quoted(method))") }
        if let sni = node.sni, !sni.isEmpty {
            // mihomo's vless outbound reads the SNI from `servername`.
            let key = node.nodeType.lowercased() == "vless" ? "servername" : "sni"
            fields.append("\(key): \(quoted(sni))")
        }
        if let network = node.network, !network.isEmpty, node.nodeType.lowercased() == "vless" {
            fields.append("network: \(quoted(network))")
        }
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
        if node.nodeType.lowercased() != "vless",
           let serviceName = node.serviceName, !serviceName.isEmpty {
            fields.append("servername: \(quoted(serviceName))")
        }
        if let alpn = node.alpn, !alpn.isEmpty {
            fields.append("alpn: [\(alpn.map(quoted).joined(separator: ", "))]")
        }
        if node.nodeType.lowercased() == "anytls", node.alpn == nil || node.alpn?.isEmpty == true {
            fields.append("alpn: [\"h2\"]")
        }
        if node.nodeType.lowercased() == "vless", node.tls == true {
            fields.append("tls: true")
        }
        if node.nodeType.lowercased() == "anytls" {
            fields.append("udp: true")
            fields.append("idle-session-check-interval: 30")
            fields.append("idle-session-timeout: 30")
            fields.append("min-idle-session: 0")
            fields.append("tfo: false")
        }
        if let skipCertVerify = node.skipCertVerify { fields.append("skip-cert-verify: \(skipCertVerify)") }

        return "    - {\(fields.joined(separator: ", "))}"
    }

    private static func quoted(_ value: String) -> String {
        "\"\(value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\""
    }
}
