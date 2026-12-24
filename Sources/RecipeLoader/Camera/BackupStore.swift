import Foundation

/// Keeps a copy of the camera's settings on this Mac before every send.
enum BackupStore {
    static var folder: URL {
        URL.applicationSupportDirectory.appending(path: "Recipe Loader/Backups", directoryHint: .isDirectory)
    }

    /// Writes `data` and returns where it went. A send is refused if this fails.
    static func save(_ data: Data, label: String, fileExtension: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let url = folder.appending(path: "\(formatter.string(from: Date())) \(label).\(fileExtension)")
        try data.write(to: url, options: .atomic)
        return url
    }
}
