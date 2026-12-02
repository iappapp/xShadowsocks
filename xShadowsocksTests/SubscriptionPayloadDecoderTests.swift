import Foundation
import Testing
@testable import xShadowsocks

struct SubscriptionPayloadDecoderTests {

    @Test func decodesYAMLConfigPayload() {
        let payload = """
        proxies:
          - name: HK
            type: vless
            server: hk.example.com
            port: 443
            uuid: abc
        rules:
          - MATCH,Proxy
        """

        guard case .config(let yaml, let nodes) = SubscriptionPayloadDecoder.decode(payload) else {
            Issue.record("expected a config payload")
            return
        }

        #expect(yaml == payload.trimmingCharacters(in: .whitespacesAndNewlines))
        #expect(nodes.count == 1)
        #expect(nodes[0].name == "HK")
    }

    @Test func decodesBase64URIListPayload() {
        let uris = """
        vless://11111111-1111-1111-1111-111111111111@hk.example.com:443?encryption=none&security=tls&sni=cdn.example.com#香港
        anytls://secret@sg.example.com:443?sni=sg.cdn.com#新加坡
        """
        let payload = Data(uris.utf8).base64EncodedString()

        guard case .nodeList(let nodes) = SubscriptionPayloadDecoder.decode(payload) else {
            Issue.record("expected a node list payload")
            return
        }

        #expect(nodes.count == 2)
        #expect(nodes[0].name == "香港")
        #expect(nodes[1].name == "新加坡")
    }

    @Test func decodeBase64SupportsURLSafeAndPadding() {
        let text = "hello-world"
        let standard = Data(text.utf8).base64EncodedString()
        let urlSafe = standard
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")

        #expect(SubscriptionPayloadDecoder.decodeBase64(standard) == text)
        #expect(SubscriptionPayloadDecoder.decodeBase64(urlSafe) == text)
        #expect(SubscriptionPayloadDecoder.decodeBase64("not-base64!!!") == nil)
    }
}
