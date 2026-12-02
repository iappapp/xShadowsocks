//
//  ConfigSoureModel.swift
//  xShadowsocks
//
//  Created by apple on 2026/7/21.
//

import Foundation

struct ConfigSourceModel: Identifiable, Equatable, Codable {
    let id: UUID
    var name: String
    var url: String
    var nodes: [ServerNode]
    var updatedAt: Date
    /// Merged mihomo YAML (original subscription YAML + injected proxies).
    /// When present, selecting this source re-writes its file before starting the proxy.
    var yamlConfig: String?
    /// On-disk filename (`<sanitized name>.yaml`) this source is persisted to.
    var fileName: String?

    init(
        id: UUID = UUID(),
        name: String,
        url: String,
        nodes: [ServerNode],
        updatedAt: Date = Date(),
        yamlConfig: String? = nil,
        fileName: String? = nil
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.nodes = nodes
        self.updatedAt = updatedAt
        self.yamlConfig = yamlConfig
        self.fileName = fileName
    }
}

extension Array where Element == ConfigSourceModel {
    /// Repairs YAML saved by builds before the empty-array merge fix.
    ///
    /// Those builds produced `proxies: []` followed by indented list items, which is
    /// invalid YAML. Re-running the injector over the persisted source repairs it in
    /// place; the result is persisted by the caller when this returns true.
    mutating func repairLegacyYAMLConfigIfNeeded() -> Bool {
        var changed = false

        for index in indices where !self[index].nodes.isEmpty {
            guard let yaml = self[index].yamlConfig else { continue }
            var candidate = yaml
            if MihomoProxyListInjector.hasLegacyRenderedProxies(in: candidate) {
                candidate = MihomoProxyListInjector.replacingProxiesSection(
                    with: self[index].nodes,
                    in: candidate
                )
            }
            let repaired = MihomoProxyListInjector.injecting(self[index].nodes, into: candidate)
            if repaired != yaml {
                self[index].yamlConfig = repaired
                changed = true
            }
        }

        return changed
    }
}

