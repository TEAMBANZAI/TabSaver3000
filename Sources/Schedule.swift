import Foundation

enum ScheduleError: LocalizedError {
    case badLocation
    case launchctl(String)

    var errorDescription: String? {
        switch self {
        case .badLocation:
            return "Move TabSaver3000 to your Applications folder and open it from there. "
                + "Automatic backups need the app to stay in one place on this Mac's own disk."
        case .launchctl(let output):
            return "macOS refused to start the backup schedule. \(output)"
        }
    }
}

/// Registers a per-user LaunchAgent, so launchd starts the app at each chosen time and
/// nothing has to stay running in between. A time missed while asleep runs on wake;
/// one missed while logged out or shut down is caught up at the next login.
enum Schedule {
    private static let overrides = ProcessInfo.processInfo.environment.filter { $0.key.hasPrefix("TABSAVER_") }
    private static let label = overrides["TABSAVER_LABEL"] ?? "com.tabsaver3000.backup"
    private static let domain = "gui/\(getuid())"
    private static let plistURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/\(label).plist")

    static var isEnabled: Bool { FileManager.default.fileExists(atPath: plistURL.path) }

    fileprivate static func checkLocation() throws {
        let app = Bundle.main.bundlePath
        guard !app.hasPrefix("/Volumes/"), !app.contains("/AppTranslocation/") else {
            throw ScheduleError.badLocation
        }
    }

    static func enable() throws {
        try checkLocation()
        try FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try plistData().write(to: plistURL, options: .atomic)
        launchctl("bootout", "\(domain)/\(label)")
        // Unloading finishes in the background, so loading again can briefly be refused.
        var result = launchctl("bootstrap", domain, plistURL.path)
        for _ in 0..<5 where result.status != 0 {
            Thread.sleep(forTimeInterval: 0.3)
            result = launchctl("bootstrap", domain, plistURL.path)
        }
        guard result.status == 0 else {
            try? FileManager.default.removeItem(at: plistURL)
            throw ScheduleError.launchctl(result.output)
        }
    }

    static func disable() throws {
        launchctl("bootout", "\(domain)/\(label)")
        if isEnabled { try FileManager.default.removeItem(at: plistURL) }
    }

    /// Re-registers if the app has moved or the agent was unloaded.
    static func repairIfNeeded() throws {
        guard isEnabled else { return }
        let current = try? Data(contentsOf: plistURL)
        let expected = try plistData()
        // Also picks up a plan saved while the agent was out of date.
        if current != expected || launchctl("print", "\(domain)/\(label)").status != 0 {
            try enable()
        }
    }

    private static func plistData() throws -> Data {
        var plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [Bundle.main.executablePath!, "--scheduled"],
            "StartCalendarInterval": Settings.plan.times.map { ["Hour": $0 / 60, "Minute": $0 % 60] },
            "RunAtLoad": true,
            "ProcessType": "Background",
            "AssociatedBundleIdentifiers": [Bundle.main.bundleIdentifier ?? "com.tabsaver3000.app"],
        ]
        if !overrides.isEmpty { plist["EnvironmentVariables"] = overrides }
        return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    }

    @discardableResult
    private static func launchctl(_ args: String...) -> (status: Int32, output: String) {
        let p = Process()
        let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return (-1, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}

/// Puts the menu bar icon back at each login. Backups don't depend on it.
enum LoginItem {
    static let argument = "--login"
    private static let label = ProcessInfo.processInfo.environment["TABSAVER_LABEL"].map { $0 + ".login" }
        ?? "com.tabsaver3000.login"
    private static let plistURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/\(label).plist")

    static var isEnabled: Bool { FileManager.default.fileExists(atPath: plistURL.path) }

    /// Only writes the file, which macOS reads at the next login. Loading it now would
    /// try to open the app a second time.
    static func enable() throws {
        try Schedule.checkLocation()
        try FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": ["/usr/bin/open", "-g", "-a", Bundle.main.bundlePath, "--args", argument],
            "RunAtLoad": true,
            "AssociatedBundleIdentifiers": [Bundle.main.bundleIdentifier ?? "com.tabsaver3000.app"],
        ]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: plistURL, options: .atomic)
    }

    static func disable() throws {
        if isEnabled { try FileManager.default.removeItem(at: plistURL) }
    }
}
