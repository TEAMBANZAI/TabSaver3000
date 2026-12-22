import AppKit

/// The menu bar icon and its menu.
extension AppDelegate: NSMenuDelegate {
    func makeStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        updateStatusIcon()
    }

    func updateStatusIcon() {
        let failed = !problem.stringValue.isEmpty
        statusItem.button?.image = failed
            ? NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "TabSaver3000 needs attention")
            : Self.floppy
        statusItem.button?.toolTip = "TabSaver3000\n" + (failed ? problem.stringValue : status.stringValue)
    }

    /// Drawn as a template so macOS recolors it for light, dark and highlighted menu bars.
    private static let floppy: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.set()
            let body = NSBezierPath()
            body.move(to: NSPoint(x: 2.75, y: 2.75))
            body.line(to: NSPoint(x: 15.25, y: 2.75))
            body.line(to: NSPoint(x: 15.25, y: 12))
            body.line(to: NSPoint(x: 12, y: 15.25))
            body.line(to: NSPoint(x: 2.75, y: 15.25))
            body.close()
            body.lineWidth = 1.5
            body.lineJoinStyle = .round
            body.stroke()
            NSBezierPath(rect: NSRect(x: 5.5, y: 10.5, width: 5.5, height: 4)).fill()
            NSBezierPath(rect: NSRect(x: 5.5, y: 3, width: 7, height: 4.5)).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "TabSaver3000"
        return image
    }()

    /// Rebuilt each time it opens, so it's always current.
    func menuNeedsUpdate(_ menu: NSMenu) {
        refresh()
        menu.removeAllItems()

        func add(_ title: String, _ action: Selector?, to target: NSMenu? = nil, enabled: Bool = true) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled
            (target ?? menu).addItem(item)
            return item
        }

        for line in status.stringValue.components(separatedBy: "  ·  ") { _ = add(line, nil, enabled: false) }
        if !problem.stringValue.isEmpty { _ = add("⚠️ Something needs attention…", #selector(openWindow)) }
        menu.addItem(.separator())

        _ = add(backUpButton.title, #selector(backUpNow), enabled: !busy)
        let restore = add("Restore Tabs", nil, enabled: !busy && !backups.isEmpty)
        let recent = NSMenu()
        recent.autoenablesItems = false
        for backup in backups.prefix(8) {
            add(shortFormatter.string(from: backup.date) + "…", #selector(restoreFromMenu(_:)), to: recent)
                .representedObject = backup.url
        }
        recent.addItem(.separator())
        _ = add("All Backups…", #selector(openWindow), to: recent)
        restore.submenu = recent
        _ = add("Open TabSaver3000…", #selector(openWindow))
        menu.addItem(.separator())

        add("Back Up Automatically", #selector(toggleAutomatic), enabled: !busy).state = Schedule.isEnabled ? .on : .off
        _ = add("Schedule…", #selector(changePlan), enabled: !busy)
        add("Open at Login", #selector(toggleLogin)).state = LoginItem.isEnabled ? .on : .off
        menu.addItem(.separator())
        add("Quit TabSaver3000", #selector(NSApplication.terminate(_:))).target = NSApp
    }

    /// Opens the window with that backup selected and asks before doing anything.
    @objc func restoreFromMenu(_ item: NSMenuItem) {
        openWindow()
        guard window.attachedSheet == nil,
              let row = backups.firstIndex(where: { $0.url == item.representedObject as? URL }) else { return }
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
        restoreSelected()
    }

    @objc func toggleLogin() {
        do {
            if LoginItem.isEnabled { try LoginItem.disable() } else { try LoginItem.enable() }
        } catch {
            show("Couldn't change Open at Login", error.localizedDescription)
        }
    }
}
