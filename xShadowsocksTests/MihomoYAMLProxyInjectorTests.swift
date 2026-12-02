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
}
