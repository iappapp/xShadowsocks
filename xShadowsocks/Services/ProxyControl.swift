import Foundation
import os

/// The app's single entry point for pushing a config change to the local core.
@MainActor
enum ProxyControl {
    private static let logger = Logger(subsystem: "com.aistarfish.xShadowsocks", category: "ProxyControl")

    static func reload() async {
        guard LocalProxyHost.shared.isRunning else { return }
        do {
            try LocalProxyHost.shared.reload()
            logger.info("local core reloaded")
        } catch {
            logger.error("local reload failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
