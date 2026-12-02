import Testing
@testable import xShadowsocks

struct MihomoRuntimeConfigBuilderTests {

    private let subscriptionYAML = """
    mixed-port: 7890
    allow-lan: true
    mode: rule
    log-level: info
    external-controller: 127.0.0.1:9999
    secret: "from-subscription"

    dns:
      enable: true
      enhanced-mode: fake-ip
      fake-ip-range: 198.18.0.1/16
      nameserver:
        - https://1.1.1.1/dns-query

    tun:
      enable: true
      stack: gvisor
      auto-route: true

    proxies:
      - name: "香港 01"
        type: vless
        server: hk.example.com
        port: 443
        uuid: 11111111-1111-1111-1111-111111111111

    proxy-groups:
      - name: Proxy
        type: select
        proxies: ["香港 01", DIRECT]

    rules:
      - GEOIP,CN,DIRECT
      - MATCH,Proxy
    """

    private func build(
        _ yaml: String,
        mixedPort: Int = 7890,
        allowLan: Bool = false
    ) -> String {
        MihomoRuntimeConfigBuilder.runtimeConfig(
            userYAML: yaml,
            mixedPort: mixedPort,
            allowLan: allowLan,
            ipv6Enabled: false,
            routingMode: .rule,
            externalControllerPort: 9090,
            externalControllerSecret: "test-secret"
        )
    }

    @Test func replacesOwnedKeysAndKeepsSubscriptionContent() {
        let output = build(subscriptionYAML)

        #expect(output.contains("mixed-port: 7890"))
        #expect(output.contains("allow-lan: false"))
        #expect(output.contains("bind-address: 127.0.0.1"))
        #expect(output.contains("external-controller: 127.0.0.1:9090"))
        #expect(output.contains("secret: \"test-secret\""))
        #expect(!output.contains("from-subscription"))
        #expect(!output.contains("9999"))

        #expect(output.contains("tun:"))
        #expect(output.contains("  enable: false"))
        #expect(!output.contains("file-descriptor"))
        #expect(!output.contains("gvisor"))
        #expect(!output.contains("auto-route: true"))

        #expect(output.contains("hk.example.com"))
        #expect(output.contains("GEOIP,CN,DIRECT"))
        #expect(output.contains("- MATCH,Proxy"))
        #expect(output.contains("https://1.1.1.1/dns-query"))
        #expect(output.contains("name: \"香港 01\""))
    }

    @Test func usesTheRequestedListenerAndLanBinding() {
        let output = build(subscriptionYAML, mixedPort: 8123, allowLan: true)

        #expect(output.contains("mixed-port: 8123"))
        #expect(output.contains("socks-port: 8124"))
        #expect(output.contains("allow-lan: true"))
        #expect(output.contains("bind-address: \"*\""))
    }

    @Test func keepsUserDNSConfiguration() {
        let dnsDisabled = """
        dns:
          enable: false
          nameserver:
            - 223.5.5.5
        rules:
          - MATCH,DIRECT
        """
        let output = build(dnsDisabled)

        #expect(output.contains("dns:"))
        #expect(output.contains("  enable: false"))
        #expect(output.contains("223.5.5.5"))
    }
}
