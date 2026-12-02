import Foundation
import os

@MainActor
final class HomeViewModel: ObservableObject {
    /// User intent, bound to the toggle.
    @Published var wantsProxy: Bool = false
    /// Actual running state, never written optimistically.
    @Published private(set) var proxyState: ProxyState = .disconnected
    @Published var proxyErrorMessage: String?
    @Published var routeMode: RouteMode = .configuration
    @Published var isTesting = false
    @Published var configSources: [ConfigSourceModel] = []
    @Published var selectedSourceID: UUID?
    @Published var nodes: [ServerNode] = []
    @Published var selectedNodeID: UUID?

    private let logger = Logger(subsystem: "com.aistarfish.xShadowsocks", category: "HomeViewModel")
    private let configSourcesKey = "config_sources"
    private let isPreviewMode: Bool
    private let store = AppGroupStore.shared
    private var isApplying = false
    /// The node whose selection was last pushed to the running core.
    private var lastSyncedNodeID: UUID?

    enum ProxyState: Equatable {
        case disconnected
        case connecting
        case connected
        case disconnecting
        case failed(String)
    }

    init(isPreviewMode: Bool = false) {
        self.isPreviewMode = isPreviewMode
        guard !isPreviewMode else { return }
        Task { await refreshProxyState() }
    }

    // MARK: - Derived state

    var selectedNode: ServerNode? {
        nodes.first { $0.id == selectedNodeID }
    }

    var selectedSource: ConfigSourceModel? {
        configSources.first { $0.id == selectedSourceID }
    }

    var activeConfigFileName: String? {
        guard let source = selectedSource ?? configSources.first else { return nil }
        return source.fileName ?? MihomoConfigFileStore.fileName(forConfigName: source.name)
    }

    /// Whether the user is allowed to start the proxy. Requires at least one imported
    /// config; with more than one the user must pick one first.
    var canConnect: Bool {
        !configSources.isEmpty && (configSources.count == 1 || selectedSourceID != nil)
    }

    var isApplyingProxyState: Bool {
        isApplying || proxyState == .connecting || proxyState == .disconnecting
    }

    var proxyStatusText: String {
        switch proxyState {
        case .connected:
            return "已连接（本地 \(LocalProxyHost.shared.proxyPort)）"
        case .connecting:
            return "连接中"
        case .disconnecting:
            return "断开中"
        case .disconnected:
            return "未连接"
        case .failed(let message):
            return "连接失败：\(message)"
        }
    }

    // MARK: - Lifecycle

    func onAppear() {
        guard !isPreviewMode else { return }
        loadConfigSourcesFromStore()
        ensureSelectedSourceAndNode()
        routeMode = loadRouteModeFromSettings()
        Task { await refreshProxyState() }
    }

    func persistRouteMode() {
        guard !isPreviewMode else { return }
        store.saveValue(routeMode.rawValue, forKey: store.routeModeKey)
    }

    func selectNode(_ node: ServerNode) {
        let previousNodeID = selectedNodeID
        selectedNodeID = node.id
        Task { await switchRuntimeNode(to: node, restoring: previousNodeID) }
    }

    func selectSource(_ source: ConfigSourceModel) {
        selectedSourceID = source.id
        nodes = source.nodes
        if selectedNodeID == nil || !nodes.contains(where: { $0.id == selectedNodeID }) {
            selectedNodeID = nodes.first?.id
        }
    }

    func nodes(for source: ConfigSourceModel) -> [ServerNode] {
        source.nodes
    }

    // MARK: - Connect / disconnect

    /// Pushes the selection to the running core through mihomo's external controller.
    /// A tap updates the UI immediately and rolls back only on failure; the
    /// post-connect sync passes nil because there is nothing to restore.
    private func switchRuntimeNode(to node: ServerNode, restoring previousNodeID: UUID?) async {
        guard !isPreviewMode, proxyState == .connected else { return }

        do {
            try await MihomoCoreHost.shared.selectProxy(named: node.name)
            lastSyncedNodeID = node.id
            logger.info("switched to node \(node.name, privacy: .public)")
        } catch {
            if let previousNodeID, previousNodeID != node.id {
                selectedNodeID = previousNodeID
            }
            proxyErrorMessage = error.localizedDescription
        }
    }

    /// Called when the user flips the toggle.
    func setProxyEnabled(_ enabled: Bool) {
        guard !isApplying else { return }
        wantsProxy = enabled
        Task { await applyProxyIntent() }
    }

    private func applyProxyIntent() async {
        guard !isPreviewMode else { return }
        guard !isApplying else { return }

        // Already where the user wants to be — nothing to do.
        if wantsProxy, proxyState == .connected || proxyState == .connecting { return }
        if !wantsProxy, proxyState == .disconnected || proxyState == .disconnecting { return }

        isApplying = true
        defer { isApplying = false }

        if wantsProxy {
            await start()
        } else {
            await stop()
        }
    }

    private func start() async {
        guard let fileName = activeConfigFileName else {
            wantsProxy = false
            proxyErrorMessage = "请先选择一个配置"
            return
        }
        guard MihomoSharedPaths.ensureDirectory() else {
            wantsProxy = false
            proxyErrorMessage = "无法创建运行目录"
            return
        }

        // The source list can be newer than what is on disk (e.g. right after an
        // import), so re-write the selected file before starting.
        if let source = selectedSource ?? configSources.first, let yaml = source.yamlConfig {
            try? MihomoConfigFileStore.save(yaml, as: fileName)
        }
        MihomoConfigFileStore.activeFileName = fileName

        guard MihomoConfigFileStore.fileExists(forFileName: fileName) else {
            proxyState = .failed("找不到配置文件: \(fileName)")
            wantsProxy = false
            proxyErrorMessage = "找不到配置文件: \(fileName)"
            return
        }

        proxyState = .connecting
        do {
            try LocalProxyHost.shared.start(configFileName: fileName)
            proxyState = .connected
            syncRuntimeSelection()
        } catch {
            proxyState = .failed(error.localizedDescription)
            wantsProxy = false
            proxyErrorMessage = error.localizedDescription
        }
    }

    private func stop() async {
        proxyState = .disconnecting
        LocalProxyHost.shared.stop()
        proxyState = .disconnected
        lastSyncedNodeID = nil
    }

    func refreshProxyState() async {
        guard !isPreviewMode else { return }

        let isRunning = LocalProxyHost.shared.isRunning
        proxyState = isRunning ? .connected : .disconnected
        wantsProxy = isRunning
        if isRunning {
            syncRuntimeSelection()
        }
    }

    /// Applies the UI's selected node to the core once it is running, so the
    /// selector left over in the YAML does not decide for the user.
    private func syncRuntimeSelection() {
        guard let node = selectedNode, node.id != lastSyncedNodeID else { return }
        Task { await switchRuntimeNode(to: node, restoring: nil) }
    }

    // MARK: - Connectivity test

    /// Measures TCP reachability of each node's own endpoint.
    ///
    /// This is a plain TCP handshake from the device, so it is only meaningful as a
    /// pre-flight check; routing latency should come from the core's own
    /// `/proxies/{name}/delay` endpoint instead. The concurrency is capped because a
    /// subscription can carry hundreds of nodes.
    func runConnectivityTest() {
        guard !isTesting else { return }
        isTesting = true

        Task {
            let currentNodes = nodes
            let limit = 8
            var latencyMap: [UUID: Int] = [:]

            await withTaskGroup(of: (UUID, Int).self) { group in
                var index = 0
                func addNext() {
                    guard index < currentNodes.count else { return }
                    let node = currentNodes[index]
                    index += 1
                    group.addTask {
                        let latency = await NodeLatencyService.measure(host: node.host, port: node.port)
                        return (node.id, latency)
                    }
                }

                for _ in 0..<min(limit, currentNodes.count) { addNext() }

                while let (id, latency) = await group.next() {
                    latencyMap[id] = latency
                    addNext()
                }
            }

            nodes = currentNodes.map { node in
                var updated = node
                updated.latency = latencyMap[node.id] ?? -1
                return updated
            }
            syncSelectedSourceNodes(with: nodes)
            isTesting = false
        }
    }

    // MARK: - Source / node mutation

    func deleteSource(_ source: ConfigSourceModel) {
        guard let sourceIndex = configSources.firstIndex(where: { $0.id == source.id }) else {
            return
        }

        configSources.remove(at: sourceIndex)

        if selectedSourceID == source.id {
            selectedSourceID = configSources.first?.id
            nodes = configSources.first?.nodes ?? []
            selectedNodeID = nodes.first?.id
        } else if let selectedSourceID,
                  let selectedIndex = configSources.firstIndex(where: { $0.id == selectedSourceID }) {
            nodes = configSources[selectedIndex].nodes
            if selectedNodeID == nil || !nodes.contains(where: { $0.id == selectedNodeID }) {
                selectedNodeID = nodes.first?.id
            }
        } else {
            nodes = []
            selectedNodeID = nil
        }

        if let fileName = source.fileName {
            try? FileManager.default.removeItem(at: MihomoSharedPaths.configFileURL(forFileName: fileName))
        }
        persistSourceState()
    }

    func deleteNode(_ node: ServerNode, from source: ConfigSourceModel) {
        guard let sourceIndex = configSources.firstIndex(where: { $0.id == source.id }) else {
            return
        }
        guard let nodeIndex = configSources[sourceIndex].nodes.firstIndex(where: { $0.id == node.id }) else {
            return
        }

        configSources[sourceIndex].nodes.remove(at: nodeIndex)
        configSources[sourceIndex].updatedAt = Date()

        if selectedSourceID == source.id {
            nodes = configSources[sourceIndex].nodes
            if selectedNodeID == node.id || !nodes.contains(where: { $0.id == selectedNodeID }) {
                selectedNodeID = nodes.first?.id
            }
        }

        persistSourceState()
    }

    // MARK: - Loading

    private func loadConfigSourcesFromStore() {
        var saved = store.load([ConfigSourceModel].self, forKey: configSourcesKey) ?? []
        if saved.repairLegacyYAMLConfigIfNeeded() {
            try? store.save(saved, forKey: configSourcesKey)
        }
        configSources = saved
    }

    private func ensureSelectedSourceAndNode() {
        if selectedSourceID == nil, configSources.count == 1 {
            selectedSourceID = configSources.first?.id
        }

        if let selectedSource {
            if nodes != selectedSource.nodes {
                nodes = selectedSource.nodes
            }
        } else {
            nodes = []
        }

        if selectedNodeID == nil || !nodes.contains(where: { $0.id == selectedNodeID }) {
            selectedNodeID = nodes.first?.id
        }
    }

    private func syncSelectedSourceNodes(with updatedNodes: [ServerNode]) {
        guard let selectedSourceID,
              let index = configSources.firstIndex(where: { $0.id == selectedSourceID }) else {
            return
        }

        configSources[index].nodes = updatedNodes
        configSources[index].updatedAt = Date()
        try? store.save(configSources, forKey: configSourcesKey)
    }

    private func persistSourceState() {
        try? store.save(configSources, forKey: configSourcesKey)
    }

    private func loadRouteModeFromSettings() -> RouteMode {
        let rawValue = store.loadString(forKey: store.routeModeKey, default: RouteMode.configuration.rawValue)
        return RouteMode(rawValue: rawValue) ?? .configuration
    }
}

extension HomeViewModel {
    static func previewMock() -> HomeViewModel {
        let viewModel = HomeViewModel(isPreviewMode: true)
        let hkNodes: [ServerNode] = [
            .init(name: "🇭🇰 香港 01", host: "hk.example.com", port: 443, password: "demo", nodeType: "vless", sni: "cdn.example.com", latency: 72),
            .init(name: "🇯🇵 日本 01", host: "jp.example.com", port: 443, password: "demo", nodeType: "vless", sni: "cdn.example.com", latency: 124),
            .init(name: "🇺🇸 美国 01", host: "us.example.com", port: 443, password: "demo", nodeType: "anytls", sni: "cdn.example.com", latency: -1)
        ]
        let sgNodes: [ServerNode] = [
            .init(name: "🇸🇬 新加坡 01", host: "sg1.example.com", port: 443, password: "demo", nodeType: "vless", sni: "cdn.example.com", latency: 38),
            .init(name: "🇸🇬 新加坡 02", host: "sg2.example.com", port: 443, password: "demo", nodeType: "anytls", sni: "cdn.example.com", latency: 42)
        ]
        viewModel.configSources = [
            ConfigSourceModel(name: "XFLTD", url: "https://example.com/a.yaml", nodes: hkNodes),
            ConfigSourceModel(name: "备用订阅", url: "https://example.com/b.yaml", nodes: sgNodes)
        ]
        viewModel.selectedSourceID = viewModel.configSources.first?.id
        viewModel.nodes = hkNodes
        viewModel.selectedNodeID = viewModel.nodes.first?.id
        viewModel.routeMode = .proxy
        viewModel.wantsProxy = true
        viewModel.proxyState = .connected
        return viewModel
    }
}
