import Foundation

enum Settings {
    /// Folder that also receives a copy of every backup, or nil when that's turned off.
    static var secondFolder: URL? {
        get {
            let path = ProcessInfo.processInfo.environment["TABSAVER_SECOND"]
                ?? UserDefaults.standard.string(forKey: "secondFolder")
            return path.map { URL(fileURLWithPath: $0, isDirectory: true) }
        }
        set { UserDefaults.standard.set(newValue?.path, forKey: "secondFolder") }
    }

    static var plan: Plan {
        get {
            let d = UserDefaults.standard
            let standard = Plan.standard
            return Plan(times: d.array(forKey: "backupTimes") as? [Int] ?? standard.times,
                        keep: d.object(forKey: "keepAmount") as? Int ?? standard.keep,
                        unit: d.string(forKey: "keepUnit").flatMap(Plan.Unit.init) ?? standard.unit)
        }
        set {
            UserDefaults.standard.set(newValue.times, forKey: "backupTimes")
            UserDefaults.standard.set(newValue.keep, forKey: "keepAmount")
            UserDefaults.standard.set(newValue.unit.rawValue, forKey: "keepUnit")
        }
    }

    /// Why the last backup failed, kept so an unattended failure shows up in the window.
    static var backupProblem: String? {
        get { UserDefaults.standard.string(forKey: "backupProblem") }
        set { UserDefaults.standard.set(newValue, forKey: "backupProblem") }
    }

    /// Why the second folder isn't up to date.
    static var copyProblem: String? {
        get { UserDefaults.standard.string(forKey: "copyProblem") }
        set { UserDefaults.standard.set(newValue, forKey: "copyProblem") }
    }
}

extension BackupStore {
    /// Standard locations and the user's plan. The environment overrides exist for testing.
    static func standard() -> BackupStore {
        let env = ProcessInfo.processInfo.environment
        let support = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support")
        let source = env["TABSAVER_SOURCE"].map { URL(fileURLWithPath: $0) }
            ?? support.appendingPathComponent("Google/Chrome/Default/Sessions")
        let root = env["TABSAVER_BACKUPS"].map { URL(fileURLWithPath: $0) }
            ?? support.appendingPathComponent("TabSaver3000/Backups")
        return BackupStore(source: source, root: root, plan: Settings.plan)
    }

    /// Makes a backup if asked, then brings the second folder up to date. The copy in
    /// Application Support comes first and never depends on the second folder working.
    /// Failures are recorded in Settings. Returns whether everything worked.
    @discardableResult
    func run(backUp wanted: Bool, waitForSecondFolder: TimeInterval = 0) -> Bool {
        var worked = true
        if wanted {
            do {
                try backUp()
                Settings.backupProblem = nil
            } catch {
                Settings.backupProblem = error.localizedDescription
                worked = false
            }
        }
        guard let folder = Settings.secondFolder else {
            Settings.copyProblem = nil
            return worked
        }
        // External and network drives can take a while to appear after login.
        let deadline = Date().addingTimeInterval(waitForSecondFolder)
        while !FileManager.default.fileExists(atPath: folder.path) && Date() < deadline {
            Thread.sleep(forTimeInterval: 2)
        }
        do {
            try copyAll(to: folder)
            Settings.copyProblem = nil
        } catch {
            Settings.copyProblem = error.localizedDescription
            worked = false
        }
        return worked
    }
}
