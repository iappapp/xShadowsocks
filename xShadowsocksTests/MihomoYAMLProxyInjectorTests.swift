import Testing
@testable import xShadowsocks

struct MihomoYAMLProxyInjectorTests {

    @Test func appendsMissingNodesToProxySection() {
        let yaml = """
        proxies:
          - {name: '🇭🇰 香港 01 [D]', type: anytls, server: hk.example.com, port: 17001, password: abc}
        proxy-groups:
          - {name: XFLTD, type: select, proxies: ['🇭🇰 香港 01 [D]', '🇸🇬 狮城 01 [D]']}
        rules:
          - MATCH,XFLTD
        """
        let nodes = [
            ServerNode(
                name: "🇭🇰 香港 01 [D]",
                host: "hk.example.com",
                port: 17001,
                password: "abc",
                nodeType: "anytls",
                latency: nil
            ),
            ServerNode(
                name: "🇸🇬 狮城 01 [D]",
                host: "sg.example.com",
                port: 17002,
                password: "def",
                nodeType: "anytls",
                latency: nil
            )
        ]

        let merged = MihomoYAMLProxyInjector.injecting(nodes, into: yaml)
        let parsed = MihomoYAMLConfigParser.parseProxies(from: merged)

        #expect(parsed.count == 2)
        #expect(parsed.map { $0.name }.contains("🇸🇬 狮城 01 [D]"))
        #expect(merged.contains("proxy-groups:"))
        #expect(merged.contains("- MATCH,XFLTD"))
    }

    @Test func leavesCompleteYAMLUntouched() {
        let yaml = """
        proxies:
          - {name: HK, type: anytls, server: hk.example.com, port: 443, password: abc}
        rules:
          - MATCH,DIRECT
        """
        let nodes = [
            ServerNode(name: "HK", host: "hk.example.com", port: 443, password: "abc", nodeType: "anytls", latency: nil)
        ]

        let merged = MihomoYAMLProxyInjector.injecting(nodes, into: yaml)

        #expect(merged == yaml)
    }

    @Test func replacesInlineEmptyProxyArrayWithBlockList() {
        let yaml = """
        proxies: []
        proxy-groups:
          - {name: XFLTD, type: select, proxies: ['🇭🇰 香港 01 [D]']}
        rules:
          - MATCH,XFLTD
        """
        let nodes = [
            ServerNode(
                name: "🇭🇰 香港 01 [D]",
                host: "hk.example.com",
                port: 17001,
                password: "abc",
                nodeType: "anytls",
                latency: nil
            )
        ]

        let merged = MihomoYAMLProxyInjector.injecting(nodes, into: yaml)
        let parsed = MihomoYAMLConfigParser.parseProxies(from: merged)

        #expect(!merged.contains("proxies: []"))
        #expect(merged.contains("proxies:\n    - {name: \"🇭🇰 香港 01 [D]\""))
        #expect(parsed.count == 1)
        #expect(parsed[0].name == "🇭🇰 香港 01 [D]")
    }

    @Test func repairsLegacyPersistedSourceYAML() {
        let legacyYAML = """
        proxies: []
            - {name: "🇭🇰 香港 01 [D]", type: anytls, server: hk.example.com, port: 17001, password: abc}
        rules:
          - MATCH,DIRECT
        """
        var sources = [
            ConfigSourceModel(
                name: "XFLTD",
                url: "https://example.com/sub",
                nodes: [
                    ServerNode(
                        name: "🇭🇰 香港 01 [D]",
                        host: "hk.example.com",
                        port: 17001,
                        password: "abc",
                        nodeType: "anytls",
                        latency: nil
                    )
                ],
                yamlConfig: legacyYAML,
                fileName: "XFLTD.yaml"
            )
        ]

        let changed = sources.repairLegacyYAMLConfigIfNeeded()
        let parsed = MihomoYAMLConfigParser.parseProxies(from: sources[0].yamlConfig ?? "")

        #expect(changed)
        #expect(parsed.count == 1)
        #expect(sources[0].yamlConfig?.contains("proxies:\n    - {name: \"🇭🇰 香港 01 [D]\"") == true)
    }

    @Test func appendsNodesToMainSelectorGroup() {
        let yaml = """
        proxies:
          - {name: '🇭🇰 香港 01 [D]', type: anytls, server: hk.example.com, port: 17001, password: abc}
        proxy-groups:
          - {name: XFLTD, type: select, proxies: [自动选择, 故障转移]}
          - {name: 自动选择, type: url-test, proxies: ['🇭🇰 香港 01 [D]', '🇸🇬 狮城 01 [D]'], url: 'http://cp.cloudflare.com/generate_204', interval: 86400}
          - {name: 故障转移, type: fallback, proxies: ['🇭🇰 香港 01 [D]', '🇸🇬 狮城 01 [D]'], url: 'http://cp.cloudflare.com/generate_204', interval: 7200}
        rules:
          - MATCH,XFLTD
        """
        let nodes = [
            ServerNode(
                name: "🇭🇰 香港 01 [D]",
                host: "hk.example.com",
                port: 17001,
                password: "abc",
                nodeType: "anytls",
                latency: nil
            ),
            ServerNode(
                name: "🇸🇬 狮城 01 [D]",
                host: "sg.example.com",
                port: 17002,
                password: "def",
                nodeType: "anytls",
                latency: nil
            )
        ]

        let merged = MihomoYAMLProxyInjector.injecting(nodes, into: yaml)
        let selector = merged.components(separatedBy: "\n")
            .first { $0.contains("name: XFLTD, type: select") }

        #expect(selector?.contains("自动选择") == true)
        #expect(selector?.contains("故障转移") == true)
        #expect(selector?.contains("\"🇭🇰 香港 01 [D]\"") == true)
        #expect(selector?.contains("\"🇸🇬 狮城 01 [D]\"") == true)
    }

    @Test func removesReferencesToMissingSubgroups() {
        let yaml = """
        proxies:
          - {name: '🇭🇰 香港 01 [D]', type: anytls, server: hk.example.com, port: 17001, password: abc}
        proxy-groups:
          - {name: XFLTD, type: select, proxies: [不存在的分组, '🇭🇰 香港 01 [D]']}
        rules:
          - MATCH,XFLTD
        """
        let nodes = [
            ServerNode(
                name: "🇭🇰 香港 01 [D]",
                host: "hk.example.com",
                port: 17001,
                password: "abc",
                nodeType: "anytls",
                latency: nil
            )
        ]

        let merged = MihomoYAMLProxyInjector.injecting(nodes, into: yaml)
        let selector = merged.components(separatedBy: "\n")
            .first { $0.contains("name: XFLTD, type: select") }

        #expect(selector?.contains("不存在的分组") == false)
        #expect(selector?.contains("🇭🇰 香港 01 [D]") == true)
    }

    @Test func generatesMissingConventionalSubgroups() {
        let yaml = """
        proxies:
          - {name: '🇭🇰 香港 01 [D]', type: anytls, server: hk.example.com, port: 17001, password: abc}
        proxy-groups:
          - {name: XFLTD, type: select, proxies: [自动选择, 故障转移]}
        rules:
          - MATCH,XFLTD
        """
        let nodes = [
            ServerNode(
                name: "🇭🇰 香港 01 [D]",
                host: "hk.example.com",
                port: 17001,
                password: "abc",
                nodeType: "anytls",
                latency: nil
            )
        ]

        let merged = MihomoYAMLProxyInjector.injecting(nodes, into: yaml)

        #expect(merged.contains("name: XFLTD, type: select"))
        #expect(merged.contains("name: 自动选择, type: url-test"))
        #expect(merged.contains("name: 故障转移, type: fallback"))
        #expect(merged.contains("url: 'http://cp.cloudflare.com/generate_204'"))
        #expect(merged.contains("interval: 86400"))
        #expect(merged.contains("interval: 7200"))
    }

    @Test func refreshesLegacyRenderedProxyFields() {
        let legacyYAML = """
        proxies:
            - {name: "🇭🇰 香港 01 [D]", type: anytls, server: "hk.example.com", port: 17001, password: "abc", sni: "cdn.example.com", network: "tcp", client-fingerprint: "chrome", tls: true, skip-cert-verify: false}
            - {name: "🇭🇰 香港 01 [V]", type: vless, server: "hk.example.com", port: 10001, password: "uuid-1", flow: xtls-rprx-vision, network: tcp, tls: true, servername: "www.example.com", client-fingerprint: "chrome"}
        proxy-groups:
            - {name: XFLTD, type: select, proxies: ["🇭🇰 香港 01 [D]", "🇭🇰 香港 01 [V]"]}
        rules:
            - MATCH,XFLTD
        """
        let nodes = [
            ServerNode(
                name: "🇭🇰 香港 01 [D]",
                host: "hk.example.com",
                port: 17001,
                password: "abc",
                nodeType: "anytls",
                sni: "cdn.example.com",
                latency: nil,
                skipCertVerify: false,
                clientFingerprint: "chrome"
            ),
            ServerNode(
                name: "🇭🇰 香港 01 [V]",
                host: "hk.example.com",
                port: 10001,
                password: "uuid-1",
                nodeType: "vless",
                sni: "www.example.com",
                latency: nil,
                flow: "xtls-rprx-vision",
                tls: true,
                network: "tcp",
                clientFingerprint: "chrome"
            )
        ]

        #expect(MihomoYAMLProxyInjector.hasLegacyRenderedProxies(in: legacyYAML))

        var refreshed = MihomoYAMLProxyInjector.replacingProxiesSection(with: nodes, in: legacyYAML)
        refreshed = MihomoYAMLProxyInjector.injecting(nodes, into: refreshed)

        #expect(!MihomoYAMLProxyInjector.hasLegacyRenderedProxies(in: refreshed))
        #expect(refreshed.contains("uuid: \"uuid-1\""))
        #expect(refreshed.contains("encryption: \"none\""))
        #expect(refreshed.contains("alpn: [\"h2\"]"))
        #expect(refreshed.contains("idle-session-timeout: 30"))
        #expect(refreshed.contains("servername: \"www.example.com\""))
    }
}
