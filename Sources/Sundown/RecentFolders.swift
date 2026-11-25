import Foundation

/// The folders most recently opened in Sundown, newest first.
enum RecentFolders {
    private static let key = "recentFolders"
    private static let limit = 8

    static var all: [URL] {
        (UserDefaults.standard.stringArray(forKey: key) ?? [])
            .filter { path in
                var isDirectory: ObjCBool = false
                return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
            }
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    static func remove(_ folder: URL) {
        let path = folder.standardizedFileURL.path
        var paths = UserDefaults.standard.stringArray(forKey: key) ?? []
        paths.removeAll { $0 == path }
        UserDefaults.standard.set(paths, forKey: key)
    }

    static func add(_ folder: URL) {
        let path = folder.standardizedFileURL.path
        var paths = UserDefaults.standard.stringArray(forKey: key) ?? []
        paths.removeAll { $0 == path }
        paths.insert(path, at: 0)
        UserDefaults.standard.set(Array(paths.prefix(limit)), forKey: key)
    }
}

extension URL {
    /// The path with the home folder shortened to `~`.
    var tildePath: String {
        let home = NSHomeDirectory()
        let path = standardizedFileURL.path
        if path == home { return "~" }
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}
