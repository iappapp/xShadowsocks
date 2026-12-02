import Testing
@testable import xShadowsocks

struct MihomoYAMLConfigParserTests {

    @Test func parseBlockAndInlineProxies() {
        let yaml = """
        mixed-port: 7890
        proxies:
          - name: "香港 01"
            type: vless
            server: hk.example.com
            port: 443
            uuid: 11111111-1111-1111-1111-111111111111
            tls: true
            servername: cdn.example.com
            flow: xtls-rprx-vision
            client-fingerprint: chrome
            reality-opts: {public-key: pubKey, short-id: abcd}
          - {name: "日本 01", type: anytls, server: jp.example.com, port: 8443, password: secret, sni: jp.cdn.com, skip-cert-verify: true}
          - name: "无效节点"
            type: vless
            # missing server should be skipped
            port: 443
        proxy-groups:
          - name: Proxy
            type: select
            proxies: ["香港 01", "日本 01"]
        """

        let nodes = MihomoYAMLConfigParser.parseProxies(from: yaml)

        #expect(nodes.count == 2)

        #expect(nodes[0].name == "香港 01")
        #expect(nodes[0].host == "hk.example.com")
        #expect(nodes[0].port == 443)
        #expect(nodes[0].password == "11111111-1111-1111-1111-111111111111")
        #expect(nodes[0].nodeType == "vless")
        #expect(nodes[0].sni == "cdn.example.com")
        #expect(nodes[0].flow == "xtls-rprx-vision")
        #expect(nodes[0].tls == true)
        #expect(nodes[0].publicKey == "pubKey")
        #expect(nodes[0].shortId == "abcd")
        #expect(nodes[0].clientFingerprint == "chrome")

        #expect(nodes[1].name == "日本 01")
        #expect(nodes[1].host == "jp.example.com")
        #expect(nodes[1].port == 8443)
        #expect(nodes[1].password == "secret")
        #expect(nodes[1].nodeType == "anytls")
        #expect(nodes[1].sni == "jp.cdn.com")
        #expect(nodes[1].skipCertVerify == true)
    }

    @Test func parseInlineObjectOnly() {
        let yaml = "{name: Solo, type: vless, server: solo.example.com, port: 443, uuid: abc-def}"
        let nodes = MihomoYAMLConfigParser.parseProxies(from: yaml)

        #expect(nodes.count == 1)
        #expect(nodes[0].name == "Solo")
        #expect(nodes[0].host == "solo.example.com")
        #expect(nodes[0].password == "abc-def")
        #expect(nodes[0].nodeType == "vless")
    }

    @Test func stripsQuotedCommentsAndDeduplicates() {
        let yaml = """
        proxies:
          - name: "节点#保留" # trailing comment
            type: vless
            server: a.example.com
            port: 443
            uuid: one
          - name: "节点#保留"
            type: vless
            server: a.example.com
            port: 443
            uuid: two
        """

        let nodes = MihomoYAMLConfigParser.parseProxies(from: yaml)
        #expect(nodes.count == 1)
        #expect(nodes[0].name == "节点#保留")
        #expect(nodes[0].password == "one")
    }

    @Test func ignoresContentOutsideProxiesSection() {
        let yaml = """
        dns:
          enable: true
        rules:
          - MATCH,DIRECT
        """

        let nodes = MihomoYAMLConfigParser.parseProxies(from: yaml)
        #expect(nodes.isEmpty)
    }

    @Test func parsesMihomoTemplateFormat() {
        let yaml = """
        mixed-port: 7890
        allow-lan: true
        bind-address: '*'
        mode: rule
        log-level: info
        external-controller: '127.0.0.1:9090'
        unified-delay: true
        sniffer:
            enable: true
            sniff: { TLS: { ports: [443], override-destination: true }, HTTP: { ports: [80], override-destination: true } }
            skip-domain: ['Mijia Cloud', dlg.io.mi.com]
            parse-pure-ip: false
        dns:
            enable: true
            ipv6: false
            enhanced-mode: fake-ip
            fake-ip-range: 198.18.0.1/16
            use-hosts: true
            respect-rules: true
            default-nameserver: [223.5.5.5, 119.29.29.29, 114.114.114.114]
            nameserver: [223.5.5.5, 119.29.29.29, 114.114.114.114]
            fallback: [1.1.1.1, 8.8.8.8]
        proxies:
            - { name: '🇭🇰 香港 01 [D]', type: anytls, server: fe0a4d7.csnau.cn, port: 17001, password: secret, client-fingerprint: chrome, udp: true, alpn: [h2], idle-session-check-interval: 30, idle-session-timeout: 30, min-idle-session: 0, tfo: false, sni: vod-stream.csnau.cn, skip-cert-verify: false }
        proxy-groups:
            - { name: XFLTD, type: select, proxies: [自动选择, 故障转移, '🇭🇰 香港 01 [D]'] }
            - { name: 自动选择, type: url-test, proxies: ['🇭🇰 香港 01 [D]'], url: 'http://cp.cloudflare.com/generate_204', interval: 86400 }
        rules:
            - 'IP-CIDR,1.1.1.1/32,XFLTD,no-resolve'
            - 'GEOIP,CN,DIRECT'
            - 'MATCH,XFLTD'
        """

        let nodes = MihomoYAMLConfigParser.parseProxies(from: yaml)

        #expect(nodes.count == 1)
        #expect(nodes[0].name == "🇭🇰 香港 01 [D]")
        #expect(nodes[0].host == "fe0a4d7.csnau.cn")
        #expect(nodes[0].port == 17001)
        #expect(nodes[0].password == "secret")
        #expect(nodes[0].nodeType == "anytls")
        #expect(nodes[0].sni == "vod-stream.csnau.cn")
        #expect(nodes[0].clientFingerprint == "chrome")
        #expect(nodes[0].skipCertVerify == false)
        #expect(nodes[0].alpn == ["h2"])
    }
}
