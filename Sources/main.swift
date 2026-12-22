import AppKit

if CommandLine.arguments.contains("--scheduled") {
    // Run by launchd: back up if the latest scheduled time hasn't been covered, then exit.
    let store = BackupStore.standard()
    exit(store.run(backUp: store.isDue(), waitForSecondFolder: 60) ? 0 : 1)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)   // menu bar only, no Dock icon
app.run()
