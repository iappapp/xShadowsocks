import Foundation

/// Persisted app state: the active config filename, runtime settings and traffic
/// counters. The name predates the extension removal; the store is app-local now.
public final class AppGroupStore {
    public static let shared = AppGroupStore()

    // Which YAML file the core should load as its user config.
    public let activeConfigFileNameKey = "active_config_filename"
    // Settings the app needs in order to build the runtime config.
    public let routeModeKey = "settings.routing.mode"
    public let proxyPortKey = "settings.proxy.port"
    public let lanAccessKey = "settings.network.allowLan"
    public let ipv6Key = "settings.network.preferIPv6"

    public let trafficDayStartKey = "traffic_day_start"
    public let trafficUploadBytesKey = "traffic_upload_bytes"
    public let trafficDownloadBytesKey = "traffic_download_bytes"

    private let defaults = UserDefaults.standard

    public init() {}

    // MARK: - Codable values

    public func save<T: Encodable>(_ value: T, forKey key: String) throws {
        let data = try JSONEncoder().encode(value)
        defaults.set(data, forKey: key)
    }

    public func load<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
        guard let data = defaults.data(forKey: key),
              let value = try? JSONDecoder().decode(type, from: data) else {
            return nil
        }
        return value
    }

    // MARK: - Scalars

    public func saveValue(_ value: Any?, forKey key: String) {
        defaults.setValue(value, forKey: key)
    }

    public func loadString(forKey key: String, default defaultValue: String = "") -> String {
        defaults.string(forKey: key) ?? defaultValue
    }

    public func loadBool(forKey key: String, default defaultValue: Bool) -> Bool {
        guard defaults.object(forKey: key) != nil else { return defaultValue }
        return defaults.bool(forKey: key)
    }

    public func loadDouble(forKey key: String, default defaultValue: Double) -> Double {
        guard defaults.object(forKey: key) != nil else { return defaultValue }
        return defaults.double(forKey: key)
    }

    public func loadInt(forKey key: String, default defaultValue: Int) -> Int {
        guard defaults.object(forKey: key) != nil else { return defaultValue }
        return defaults.integer(forKey: key)
    }

    public func removeValue(forKey key: String) {
        defaults.removeObject(forKey: key)
    }

    // MARK: - Daily traffic counters

    public func loadTodayTrafficBytes() -> (upload: Double, download: Double) {
        ensureTrafficDayCurrent()
        let upload = defaults.double(forKey: trafficUploadBytesKey)
        let download = defaults.double(forKey: trafficDownloadBytesKey)
        return (upload, download)
    }

    public func addTodayTrafficBytes(upload: Double, download: Double) {
        guard upload > 0 || download > 0 else { return }
        ensureTrafficDayCurrent()
        let currentUpload = defaults.double(forKey: trafficUploadBytesKey)
        let currentDownload = defaults.double(forKey: trafficDownloadBytesKey)
        defaults.set(currentUpload + upload, forKey: trafficUploadBytesKey)
        defaults.set(currentDownload + download, forKey: trafficDownloadBytesKey)
    }

    public func saveTodayTrafficBytes(upload: Double, download: Double) {
        ensureTrafficDayCurrent()
        defaults.set(upload, forKey: trafficUploadBytesKey)
        defaults.set(download, forKey: trafficDownloadBytesKey)
    }

    public func resetTodayTrafficBytes() {
        defaults.set(currentDayStartTimestamp(), forKey: trafficDayStartKey)
        defaults.set(0, forKey: trafficUploadBytesKey)
        defaults.set(0, forKey: trafficDownloadBytesKey)
    }

    private func ensureTrafficDayCurrent() {
        let todayStart = currentDayStartTimestamp()
        guard defaults.double(forKey: trafficDayStartKey) != todayStart else { return }
        defaults.set(todayStart, forKey: trafficDayStartKey)
        defaults.set(0, forKey: trafficUploadBytesKey)
        defaults.set(0, forKey: trafficDownloadBytesKey)
    }

    private func currentDayStartTimestamp() -> TimeInterval {
        Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
    }
}
