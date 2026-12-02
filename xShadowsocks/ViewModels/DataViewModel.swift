import Foundation

@MainActor
final class DataViewModel: ObservableObject {
    @Published var uploadToday = 0.0
    @Published var downloadToday = 0.0
    @Published var liveUpload = 0.0
    @Published var liveDownload = 0.0
    @Published var isConnected = false

    private let isPreviewMode: Bool
    private let store = AppGroupStore.shared
    private var refreshTimer: Timer?

    init(isPreviewMode: Bool = false) {
        self.isPreviewMode = isPreviewMode
    }

    var totalToday: Double {
        uploadToday + downloadToday
    }

    deinit {
        refreshTimer?.invalidate()
    }

    func onAppear() {
        guard !isPreviewMode else { return }
        refresh()
        startTimerIfNeeded()
    }

    func onDisappear() {
        guard !isPreviewMode else { return }
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    func reset() {
        store.resetTodayTrafficBytes()
        refresh()
    }

    private func startTimerIfNeeded() {
        guard refreshTimer == nil else { return }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.refresh()
                await self.syncLiveState()
            }
        }
    }

    /// Today's counters are persisted in the app's own defaults.
    private func refresh() {
        guard !isPreviewMode else { return }
        let today = store.loadTodayTrafficBytes()
        uploadToday = bytesToMB(today.upload)
        downloadToday = bytesToMB(today.download)
    }

    /// Per-session totals come straight from the in-process mihomo API.
    private func syncLiveState() async {
        guard !isPreviewMode else { return }

        isConnected = LocalProxyHost.shared.isRunning
        guard isConnected else {
            liveUpload = 0
            liveDownload = 0
            return
        }

        await MihomoCoreHost.shared.pollTraffic()
        let totals = MihomoCoreHost.shared.currentSessionTotals()
        liveUpload = bytesToMB(totals.upload)
        liveDownload = bytesToMB(totals.download)
        refresh()
    }

    private func bytesToMB(_ value: Double) -> Double {
        value / (1024 * 1024)
    }
}

extension DataViewModel {
    static func previewMock() -> DataViewModel {
        let viewModel = DataViewModel(isPreviewMode: true)
        viewModel.uploadToday = 128.4
        viewModel.downloadToday = 512.7
        viewModel.liveUpload = 132.1
        viewModel.liveDownload = 540.9
        viewModel.isConnected = true
        return viewModel
    }
}
