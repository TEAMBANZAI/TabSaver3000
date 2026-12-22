import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private var store = BackupStore.standard()   // replaced when the plan changes
    private var planEditor: PlanEditor?
    var backups: [Backup] = []
    private var watcher: DispatchSourceFileSystemObject?
    private var restoring = false { didSet { updateControls() } }
    private var backingUp = false { didSet { updateControls() } }
    var busy: Bool { restoring || backingUp }

    var statusItem: NSStatusItem!
    var window: NSWindow!   // made the first time it's opened
    let table = NSTableView()
    let status = NSTextField(labelWithString: "")
    let problem = NSTextField(wrappingLabelWithString: "")
    private lazy var automatic = NSButton(checkboxWithTitle: "Back up automatically",
                                          target: self, action: #selector(toggleAutomatic))
    private let times = NSTextField(labelWithString: "")
    private let keep = NSTextField(labelWithString: "")
    private lazy var changeButton = NSButton(title: "Change…", target: self, action: #selector(changePlan))
    private lazy var second = NSButton(checkboxWithTitle: "Also copy to:", target: self, action: #selector(toggleSecond))
    private let secondPath = NSTextField(labelWithString: "")
    private lazy var chooseButton = NSButton(title: "Choose…", target: self, action: #selector(chooseSecond))
    lazy var backUpButton = NSButton(title: "Back Up Now", target: self, action: #selector(backUpNow))
    private lazy var restoreButton = NSButton(title: "Restore…", target: self, action: #selector(restoreSelected))
    private lazy var finderButton = NSButton(title: "Show in Finder", target: self, action: #selector(showInFinder))

    private let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .full
        f.timeStyle = .short
        return f
    }()
    let shortFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return f
    }()

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMenu()   // never visible, but gives the window its keyboard shortcuts
        makeStatusItem()
        try? FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        watchBackups()
        watchProblems()
        refresh()
        if !CommandLine.arguments.contains(LoginItem.argument) { openWindow() }
        DispatchQueue.main.async { self.setUpSchedule() }
    }

    /// Opening the app again while it's in the menu bar brings up its window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openWindow()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // An interrupted backup or copy is harmless and resumes next time; a restore must finish.
        restoring ? .terminateCancel : .terminateNow
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        refresh()
    }

    /// Automatic backups are the point of the app, so they start on first launch.
    private func setUpSchedule() {
        do {
            if UserDefaults.standard.bool(forKey: "scheduleWasSetUp") {
                try Schedule.repairIfNeeded()
            } else {
                try Schedule.enable()
                UserDefaults.standard.set(true, forKey: "scheduleWasSetUp")
            }
            if LoginItem.isEnabled || !UserDefaults.standard.bool(forKey: "loginWasSetUp") {
                try LoginItem.enable()   // also corrects the path if the app has moved
                UserDefaults.standard.set(true, forKey: "loginWasSetUp")
            }
        } catch {
            show("Automatic backups are off", error.localizedDescription)
        }
        refresh()
        if Settings.secondFolder != nil { run(backUp: false) }   // catch up if its drive was away
    }

    private func watchBackups() {
        let fd = open(store.root.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in self?.refresh() }
        source.setCancelHandler { close(fd) }
        source.resume()
        watcher = source
    }

    /// Scheduled backups run in a separate process; this notices when one records a problem.
    private func watchProblems() {
        for key in ["backupProblem", "copyProblem"] {
            UserDefaults.standard.addObserver(self, forKeyPath: key, options: [], context: nil)
        }
    }

    override func observeValue(forKeyPath keyPath: String?, of object: Any?,
                               change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        DispatchQueue.main.async { self.refresh() }
    }

    // MARK: State

    private var selected: Backup? {
        backups.indices.contains(table.selectedRow) ? backups[table.selectedRow] : nil
    }

    func refresh() {
        let selectedURL = selected?.url
        backups = store.list(including: Settings.secondFolder)
        table.reloadData()
        if let row = backups.firstIndex(where: { $0.url == selectedURL }) {
            table.selectRowIndexes([row], byExtendingSelection: false)
        }

        let last = backups.first.map { "Last backup: " + shortFormatter.string(from: $0.date) } ?? "No backups yet"
        if Schedule.isEnabled {
            status.stringValue = last + "  ·  Next: " + shortFormatter.string(from: store.plan.nextSlot(after: Date()))
        } else {
            status.stringValue = last + "  ·  Automatic backups are off"
        }
        problem.stringValue = [
            Settings.backupProblem.map { "The last backup failed. " + $0 },
            Settings.copyProblem.map { "The second folder isn't up to date. " + $0 },
        ].compactMap { $0 }.joined(separator: "\n")
        problem.isHidden = problem.stringValue.isEmpty
        updateStatusIcon()
        updateControls()
    }

    private func updateControls() {
        automatic.state = Schedule.isEnabled ? .on : .off
        automatic.isEnabled = !busy
        changeButton.isEnabled = !busy
        times.stringValue = store.plan.timesSummary
        times.toolTip = store.plan.timesList
        keep.stringValue = store.plan.keepSummary
        let folder = Settings.secondFolder
        second.state = folder == nil ? .off : .on
        secondPath.stringValue = folder.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? "a second folder"
        secondPath.toolTip = folder?.path
        second.isEnabled = !busy
        chooseButton.isEnabled = !busy
        backUpButton.isEnabled = !busy
        backUpButton.title = backingUp ? "Backing Up…" : "Back Up Now"
        restoreButton.isEnabled = !busy && selected != nil
    }

    // MARK: Actions

    @objc func toggleAutomatic() {
        do {
            if Schedule.isEnabled { try Schedule.disable() } else { try Schedule.enable() }
            UserDefaults.standard.set(true, forKey: "scheduleWasSetUp")
        } catch {
            show("Couldn't change automatic backups", error.localizedDescription)
        }
        refresh()
    }

    @objc func backUpNow() {
        run(backUp: true)
    }

    /// Runs off the main thread because the second folder may be on a slow drive.
    private func run(backUp: Bool) {
        guard !busy else { return }
        backingUp = true
        let store = self.store
        DispatchQueue.global(qos: .userInitiated).async {
            store.run(backUp: backUp)
            DispatchQueue.main.async {
                self.backingUp = false
                self.refresh()
            }
        }
    }

    @objc func changePlan() {
        openWindow()
        guard window.attachedSheet == nil else { return }
        let editor = PlanEditor(plan: store.plan, backups: store.list()) { [weak self] plan in
            self?.planEditor = nil
            if let plan = plan { self?.setPlan(plan) }
        }
        planEditor = editor
        window.beginSheet(editor.sheet)
    }

    private func setPlan(_ plan: Plan) {
        Settings.plan = plan
        store = BackupStore.standard()
        do {
            if Schedule.isEnabled { try Schedule.enable() }   // hands launchd the new times
        } catch {
            show("Automatic backups are off", error.localizedDescription)
        }
        refresh()
    }

    @objc private func toggleSecond() {
        if second.state == .on {
            chooseSecond()
        } else {
            setSecondFolder(nil)
        }
    }

    @objc private func chooseSecond() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = Settings.secondFolder
        panel.prompt = "Choose"
        panel.message = "Every backup will also be copied here, in a folder called “\(BackupStore.copiesFolderName)”."
        panel.beginSheetModal(for: window) { response in
            if response == .OK, let url = panel.url { self.setSecondFolder(url) }
            self.updateControls()   // puts the checkbox back if this was cancelled
        }
    }

    /// Turning this off, or changing folder, leaves copies already made where they are.
    private func setSecondFolder(_ url: URL?) {
        Settings.secondFolder = url
        refresh()
        run(backUp: false)
    }

    @objc private func showInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([selected?.url ?? store.root])
    }

    @objc func restoreSelected() {
        guard !busy, let backup = selected else { return }
        let wasRunning = Chrome.isRunning
        let alert = NSAlert()
        alert.messageText = "Restore tabs from \(shortFormatter.string(from: backup.date))?"
        alert.informativeText = "This replaces the windows and tabs Chrome has now. "
            + "They'll be backed up first, so you can switch back.\n\n"
            + (wasRunning ? "Chrome has to quit and will reopen with the restored tabs. Finish any downloads or unsaved forms first."
                          : "Chrome will open with the restored tabs.")
        alert.addButton(withTitle: wasRunning ? "Quit Chrome and Restore" : "Restore")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn, !self.busy else { return }
            self.restoring = true
            Chrome.quit { didQuit in
                if didQuit {
                    self.performRestore(backup)
                } else {
                    self.restoring = false
                    self.show("Chrome didn't quit",
                              "Nothing was changed. Chrome may be waiting for an answer about a download or an unsaved page. Quit it yourself, then try again.")
                }
            }
        }
    }

    private func performRestore(_ backup: Backup) {
        defer {
            restoring = false
            refresh()
        }
        do {
            try store.restore(backup)
        } catch {
            show("Couldn't restore", error.localizedDescription)
            return
        }
        Chrome.openRestoringTabs { error in
            guard let error = error else { return }
            self.show("Tabs restored, but Chrome didn't open",
                      "Open Chrome, then choose History > Recently Closed to get the tabs back. (\(error.localizedDescription))")
        }
    }

    func show(_ title: String, _ text: String) {
        openWindow()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.beginSheetModal(for: window)
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { backups.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let column = column else { return nil }
        let cell = tableView.makeView(withIdentifier: column.identifier, owner: nil) as? NSTableCellView
            ?? makeCell(column.identifier)
        let backup = backups[row]
        switch column.identifier.rawValue {
        case "date": cell.textField?.stringValue = dateFormatter.string(from: backup.date)
        case "files": cell.textField?.stringValue = "\(backup.fileCount)"
        default: cell.textField?.stringValue = ByteCountFormatter.string(fromByteCount: backup.bytes, countStyle: .file)
        }
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updateControls() }

    private func makeCell(_ id: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = id
        let text = NSTextField(labelWithString: "")
        text.lineBreakMode = .byTruncatingTail
        text.alignment = id.rawValue == "date" ? .left : .right
        if id.rawValue != "date" {
            text.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            text.textColor = .secondaryLabelColor
        }
        text.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(text)
        cell.textField = text
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    // MARK: Building the window

    @objc func openWindow() {
        let isNew = window == nil
        if isNew { makeWindow() }
        refresh()
        window.makeKeyAndOrderFront(nil)
        if isNew {
            window.layoutIfNeeded()
            table.scrollRowToVisible(0)   // otherwise a long list opens with the newest under the header
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private func makeWindow() {
        for (id, title, width) in [("date", "Backup", 330.0), ("files", "Files", 50.0), ("size", "Size", 80.0)] {
            let column = NSTableColumn(identifier: .init(id))
            column.title = title
            column.width = width
            column.minWidth = width * 0.8
            if id != "date" { column.headerCell.alignment = .right }
            table.addTableColumn(column)
        }
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 24
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(restoreSelected)

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        let name = NSTextField(labelWithString: "TabSaver3000")
        name.font = .systemFont(ofSize: 20, weight: .bold)
        status.textColor = .secondaryLabelColor
        problem.textColor = .systemRed
        let titles = NSStackView(views: [name, status, problem])
        titles.orientation = .vertical
        titles.alignment = .leading
        titles.spacing = 3
        let header = NSStackView(views: [icon, titles])
        header.spacing = 14

        restoreButton.keyEquivalent = "\r"
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [finderButton, spacer, backUpButton, restoreButton])

        keep.textColor = .secondaryLabelColor
        keep.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        secondPath.textColor = .secondaryLabelColor
        secondPath.lineBreakMode = .byTruncatingMiddle
        secondPath.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        times.textColor = .secondaryLabelColor
        times.lineBreakMode = .byTruncatingTail
        times.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let timesRow = NSStackView(views: [automatic, times, changeButton])
        let copyRow = NSStackView(views: [second, secondPath, chooseButton])
        let options = NSStackView(views: [timesRow, copyRow, keep])
        options.orientation = .vertical
        options.alignment = .leading
        options.spacing = 6

        let main = NSStackView(views: [header, scroll, options, buttons])
        main.orientation = .vertical
        main.alignment = .leading
        main.spacing = 14
        main.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 480),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "TabSaver3000"
        window.isReleasedWhenClosed = false
        window.contentView = main
        window.contentMinSize = NSSize(width: 480, height: 360)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 64),
            icon.heightAnchor.constraint(equalToConstant: 64),
            timesRow.widthAnchor.constraint(lessThanOrEqualTo: options.widthAnchor),
            copyRow.widthAnchor.constraint(lessThanOrEqualTo: options.widthAnchor),
        ] + [header, scroll, options, buttons].map { $0.widthAnchor.constraint(equalTo: main.widthAnchor, constant: -40) })
        window.setContentSize(NSSize(width: 540, height: 480))
        window.center()
        window.setFrameAutosaveName("Main")
    }

    private func makeMenu() -> NSMenu {
        let app = NSMenu()
        app.addItem(withTitle: "About TabSaver3000",
                    action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Hide TabSaver3000", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit TabSaver3000", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let file = NSMenu(title: "File")
        file.addItem(withTitle: "Back Up Now", action: #selector(backUpNow), keyEquivalent: "b").target = self
        file.addItem(withTitle: "Show in Finder", action: #selector(showInFinder), keyEquivalent: "r").target = self
        file.addItem(.separator())
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        let bar = NSMenu()
        for menu in [app, file] {
            let item = NSMenuItem()
            item.submenu = menu
            bar.addItem(item)
        }
        return bar
    }
}
