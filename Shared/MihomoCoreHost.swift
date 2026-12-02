import Foundation
import os

/// Owns the mihomo core inside the app process: transforms the selected imported
/// YAML in place, starts the core from that same filename, and keeps the traffic
/// counters flowing.
public final class MihomoCoreHost {
    public static let shared = MihomoCoreHost()

    public static let externalControllerPort = 9090

    public enum HostError: LocalizedError {
        case noActiveConfig
        case missingUserConfig(String)
        case workingDirectoryUnavailable(String)
        case runtimeConfigEncodingFailed
        case noSelectorGroup
        case nodeNotSelectable(String)

        public var errorDescription: String? {
            switch self {
            case .noActiveConfig:
                return "未选择配置文件，请先在“配置”页导入订阅"
            case .missingUserConfig(let path):
                return "找不到配置文件: \(path)"
            case .workingDirectoryUnavailable(let path):
                return "无法创建运行目录: \(path)"
            case .runtimeConfigEncodingFailed:
                return "运行配置编码失败"
            case .noSelectorGroup:
                return "配置中没有可切换的代理分组"
            case .nodeNotSelectable(let nodeName):
                return "节点“\(nodeName)”不在任何可切换分组中"
            }
        }
    }

    private let logger = Logger(subsystem: "com.aistarfish.xShadowsocks", category: "CoreHost")
    private let store = AppGroupStore.shared
    private let lock = NSLock()

    /// Cumulative counters mihomo reports for the current core run, used to derive the
    /// deltas added to the daily totals.
    private var lastReportedTotals: MihomoAPIClient.Totals?
    private var pendingUploadBytes: Double = 0
    private var pendingDownloadBytes: Double = 0
    private var secret: String = UUID().uuidString

    private init() {}

    public var isRunning: Bool { MihomoCoreBridge.shared.isRunning }
    public var apiSecret: String { lock.withLock { secret } }

    // MARK: - Lifecycle

    /// Loads the selected subscription, materializes the runtime form in place, and
    /// starts the core from that same imported filename.
    public func start(configFileName: String) throws {
        lock.withLock {
            lastReportedTotals = nil
            pendingUploadBytes = 0
            pendingDownloadBytes = 0
        }

        do {
            let userYAML = try loadUserYAML(forFileName: configFileName)
            try writeRuntimeConfig(userYAML: userYAML, toFileName: configFileName)
            try MihomoCoreBridge.shared.start(
                configPath: configFileName,
                workingDirectory: MihomoSharedPaths.directoryURL.path
            )
        } catch {
            lock.withLock {
                lastReportedTotals = nil
                pendingUploadBytes = 0
                pendingDownloadBytes = 0
            }
            throw error
        }

        logger.info("core started")
    }

    /// Rewrites the runtime config from the current store state and hot-reloads it.
    /// Used after a settings change or a subscription re-import.
    public func reload() throws {
        guard isRunning else {
            throw MihomoCoreBridge.BridgeError.notRunning
        }
        let configFileName = try activeConfigFileName()
        let userYAML = try loadUserYAML(forFileName: configFileName)
        try writeRuntimeConfig(userYAML: userYAML, toFileName: configFileName)
        try MihomoCoreBridge.shared.reload(configPath: configFileName)
        logger.info("core reloaded")
    }

    public func stop() throws {
        flushTraffic()
        try MihomoCoreBridge.shared.stop()
        lock.withLock {
            lastReportedTotals = nil
            pendingUploadBytes = 0
            pendingDownloadBytes = 0
        }
        logger.info("core stopped")
    }

    // MARK: - Node switching

    /// Switches the core's Selector group to `nodeName` through the external
    /// controller, so the change is instant — no config rewrite, no restart.
    ///
    /// The core persists the choice in its own cache, which is why nothing is stored
    /// on the app side.
    public func selectProxy(named nodeName: String) async throws {
        let client = MihomoAPIClient(port: Self.externalControllerPort, secret: apiSecret)
        let proxies = try await client.fetchProxies()

        let selectors = proxies.filter { $0.value.isSelector }
        guard let groupName = selectors
            .first(where: { $0.value.all?.contains(nodeName) == true })?
            .key else {
            throw selectors.isEmpty ? HostError.noSelectorGroup : HostError.nodeNotSelectable(nodeName)
        }

        try await client.selectProxy(nodeName, inGroup: groupName)
        logger.info("selector \(groupName, privacy: .public) switched to \(nodeName, privacy: .public)")
    }

    // MARK: - Traffic

    /// Fetches the core's cumulative counters and folds the delta into today's totals.
    public func pollTraffic() async {
        let client = MihomoAPIClient(port: Self.externalControllerPort, secret: apiSecret)
        guard let totals = try? await client.fetchTotals() else { return }
        recordDelta(totals)
    }

    /// Cumulative counters for the current run, for the Data tab.
    public func currentSessionTotals() -> (upload: Double, download: Double) {
        lock.withLock {
            guard let totals = lastReportedTotals else { return (0, 0) }
            return (Double(totals.upload), Double(totals.download))
        }
    }

    /// Moves any pending bytes into the daily counters.
    public func flushTraffic() {
        lock.withLock { flush(force: true) }
    }

    private func recordDelta(_ totals: MihomoAPIClient.Totals) {
        lock.withLock {
            defer { lastReportedTotals = totals }
            guard let previous = lastReportedTotals else { return }

            let uploadDelta = max(totals.upload - previous.upload, 0)
            let downloadDelta = max(totals.download - previous.download, 0)
            guard uploadDelta > 0 || downloadDelta > 0 else { return }

            pendingUploadBytes += Double(uploadDelta)
            pendingDownloadBytes += Double(downloadDelta)
            flush(force: false)
        }
    }

    /// Must be called with `lock` held.
    private func flush(force: Bool) {
        guard pendingUploadBytes > 0 || pendingDownloadBytes > 0 else { return }
        // Small deltas are batched: a defaults write per poll is not free, and the Data
        // tab only refreshes once a second anyway.
        guard force || pendingUploadBytes + pendingDownloadBytes >= 64 * 1024 else { return }

        let upload = pendingUploadBytes
        let download = pendingDownloadBytes
        pendingUploadBytes = 0
        pendingDownloadBytes = 0
        store.addTodayTrafficBytes(upload: upload, download: download)
    }

    // MARK: - Config

    private func writeRuntimeConfig(userYAML: String, toFileName fileName: String) throws {
        guard MihomoSharedPaths.ensureDirectory() else {
            throw HostError.workingDirectoryUnavailable(MihomoSharedPaths.directoryURL.path)
        }

        // `Country.mmdb` must sit in the core's home directory or mihomo will try to
        // download it.
        let missingGeoFiles = GeoDataStore().ensureAvailable()
        if !missingGeoFiles.isEmpty {
            logger.error("missing geo data: \(missingGeoFiles.joined(separator: ", "), privacy: .public)")
        }

        let yaml = MihomoRuntimeConfigBuilder.runtimeConfig(
            userYAML: userYAML,
            mixedPort: currentMixedPort(),
            allowLan: store.loadBool(forKey: store.lanAccessKey, default: false),
            ipv6Enabled: store.loadBool(forKey: store.ipv6Key, default: false),
            routingMode: currentRoutingMode(),
            externalControllerPort: Self.externalControllerPort,
            externalControllerSecret: apiSecret
        )

#if DEBUG
        print("""

        ===== Generated Mihomo config: \(fileName) =====
        \(yaml)
        ===== End generated Mihomo config =====


        """)
#endif

        guard let data = yaml.data(using: .utf8) else {
            throw HostError.runtimeConfigEncodingFailed
        }
        try data.write(to: MihomoSharedPaths.configFileURL(forFileName: fileName), options: .atomic)
        logger.info("config \(fileName, privacy: .public) written (\(data.count) bytes)")
    }

    private func activeConfigFileName() throws -> String {
        let fileName = store.loadString(forKey: store.activeConfigFileNameKey)
        guard !fileName.isEmpty else { throw HostError.noActiveConfig }
        return fileName
    }

    private func loadUserYAML(forFileName fileName: String) throws -> String {
        let url = MihomoSharedPaths.configFileURL(forFileName: fileName)
        guard let yaml = try? String(contentsOf: url, encoding: .utf8), !yaml.isEmpty else {
            throw HostError.missingUserConfig(url.path)
        }
        return yaml
    }

    private func currentMixedPort() -> Int {
        let port = store.loadInt(forKey: store.proxyPortKey, default: 7890)
        return min(max(port, 1024), 65_000)
    }

    private func currentRoutingMode() -> MihomoRuntimeConfigBuilder.RoutingMode {
        MihomoRuntimeConfigBuilder.RoutingMode.resolved(
            fromPersistedValue: store.loadString(forKey: store.routeModeKey, default: "配置")
        )
    }
}
