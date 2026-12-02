import Foundation
import UIKit
import os

/// Runs mihomo inside the app process, listening on a local mixed port.
///
/// The core only opens ordinary TCP/UDP listeners, so this needs no entitlement.
/// Apps that are told to use the endpoint (including the built-in browser) are
/// proxied; the app does not carry other apps' traffic.
@MainActor
public final class LocalProxyHost {
    public static let shared = LocalProxyHost()

    private let logger = Logger(subsystem: "com.aistarfish.xShadowsocks", category: "LocalProxyHost")
    private let store = AppGroupStore.shared

    private var trafficTimer: Timer?
    /// iOS suspends apps in the background; the assertion keeps the core's sockets
    /// alive for a while after the user leaves the app.
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    private init() {}

    public var isRunning: Bool { MihomoCoreHost.shared.isRunning }

    /// The loopback endpoint a client should be pointed at.
    public var proxyPort: Int {
        min(max(store.loadInt(forKey: store.proxyPortKey, default: 7890), 1024), 65_000)
    }

    // MARK: - Lifecycle

    public func start(configFileName: String) throws {
        try MihomoCoreHost.shared.start(configFileName: configFileName)
        startTrafficMonitor()
        beginBackgroundAssertion()
        logger.info("local core started from \(configFileName, privacy: .public) on port \(self.proxyPort)")
    }

    public func stop() {
        stopTrafficMonitor()
        endBackgroundAssertion()
        do {
            try MihomoCoreHost.shared.stop()
        } catch {
            logger.error("core stop failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    public func reload() throws {
        try MihomoCoreHost.shared.reload()
    }

    /// Hot-reloads a running core so settings and re-imports take effect without a
    /// reconnect. Does nothing while the core is stopped.
    public func reloadIfRunning() {
        guard isRunning else { return }
        do {
            try reload()
            logger.info("core reloaded")
        } catch {
            logger.error("core reload failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Traffic

    private func startTrafficMonitor() {
        stopTrafficMonitor()
        trafficTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            Task { await MihomoCoreHost.shared.pollTraffic() }
        }
    }

    private func stopTrafficMonitor() {
        trafficTimer?.invalidate()
        trafficTimer = nil
    }

    // MARK: - Background execution

    private func beginBackgroundAssertion() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "mihomo-local") { [weak self] in
            Task { @MainActor in
                self?.endBackgroundAssertion()
            }
        }
    }

    private func endBackgroundAssertion() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}
