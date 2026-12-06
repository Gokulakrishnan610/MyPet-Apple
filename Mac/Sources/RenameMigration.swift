import Foundation

/// Rova was called NOVA until December 2026. On the first launch after the rename, this moves the old
/// settings and data so nothing is lost. Saved API keys move the first time each one is read (see Keys.read).
enum RenameMigration {
    static let oldDomain = "local.nova.pet"
    static let oldKeychainService = "local.nova.pet"
    private static let doneKey = "migratedFromNOVA"

    static func run() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: doneKey) else { return }
        if let old = defaults.persistentDomain(forName: oldDomain) {
            for (key, value) in old where defaults.object(forKey: key) == nil {
                defaults.set(value, forKey: key)
            }
        }
        let files = FileManager.default
        let oldFolder = URL.applicationSupportDirectory.appending(path: "NOVA", directoryHint: .isDirectory)
        let newFolder = URL.applicationSupportDirectory.appending(path: "Rova", directoryHint: .isDirectory)
        if !files.fileExists(atPath: newFolder.path) {
            try? files.moveItem(at: oldFolder, to: newFolder)
        } else if let items = try? files.contentsOfDirectory(atPath: oldFolder.path) {
            // Something already made the new folder: bring over whatever it doesn't have yet.
            for name in items where !files.fileExists(atPath: newFolder.appending(path: name).path) {
                try? files.moveItem(at: oldFolder.appending(path: name), to: newFolder.appending(path: name))
            }
            if (try? files.contentsOfDirectory(atPath: oldFolder.path))?.allSatisfy({ $0 == ".DS_Store" }) == true {
                try? files.removeItem(at: oldFolder)
            }
        }
        defaults.set(true, forKey: doneKey)
    }
}
