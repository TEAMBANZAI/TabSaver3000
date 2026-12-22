import AppKit

enum Chrome {
    private static let bundleID = "com.google.Chrome"

    private static var running: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter { !$0.isTerminated }
    }

    static var isRunning: Bool { !running.isEmpty }

    /// Asks Chrome to quit normally and waits. Never force quits.
    static func quit(timeout: TimeInterval = 30, completion: @escaping (Bool) -> Void) {
        running.forEach { $0.terminate() }
        let deadline = Date().addingTimeInterval(timeout)
        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { timer in
            if !isRunning {
                timer.invalidate()
                completion(true)
            } else if Date() > deadline {
                timer.invalidate()
                completion(false)
            }
        }
    }

    /// Opens Chrome with the restored tabs, whatever its "On startup" setting says.
    static func openRestoringTabs(completion: @escaping (Error?) -> Void) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return completion(CocoaError(.fileNoSuchFile))
        }
        let config = NSWorkspace.OpenConfiguration()
        config.arguments = ["--restore-last-session"]
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
            DispatchQueue.main.async { completion(error) }
        }
    }
}
