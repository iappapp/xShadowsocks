import Foundation

/// Locations owned by the app process that hosts the mihomo core.
///
/// The app writes the user's subscription YAML here and starts the core against this
/// directory. Everything stays inside the app sandbox, so no entitlement is needed.
public enum MihomoSharedPaths {
    /// Folder handed to the core as its working directory.
    public static var directoryURL: URL {
        privateDirectoryURL
    }

    private static var privateDirectoryURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return base.appendingPathComponent("mihomo", isDirectory: true)
    }

    /// `Country.mmdb` for GeoIP rule matching; the core reads it from the workdir.
    public static var mmdbURL: URL {
        directoryURL.appendingPathComponent("Country.mmdb", isDirectory: false)
    }

    public static func configFileURL(forFileName fileName: String) -> URL {
        directoryURL.appendingPathComponent(fileName, isDirectory: false)
    }

    public static func fileExists(forFileName fileName: String) -> Bool {
        FileManager.default.fileExists(atPath: configFileURL(forFileName: fileName).path)
    }

    /// Creates the working directory if needed. Safe to call from either process.
    @discardableResult
    public static func ensureDirectory() -> Bool {
        let url = directoryURL
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) {
            return isDirectory.boolValue
        }
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return true
        } catch {
            return false
        }
    }

}
