import AppKit

extension Plan {
    static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        f.timeZone = TimeZone(identifier: "GMT")
        return f
    }()

    /// A clock time as a date in GMT, where no hour is ever skipped or repeated.
    static func date(minutes: Int) -> Date { Date(timeIntervalSinceReferenceDate: Double(minutes) * 60) }

    var timesList: String {
        let names = times.map { Self.timeFormatter.string(from: Self.date(minutes: $0)) }
        return ListFormatter().string(from: names) ?? names.joined(separator: ", ")
    }

    /// Short enough for one line; the full list is in the tooltip.
    var timesSummary: String {
        if times.count <= 3 { return "at " + timesList }
        let gap = 24 * 60 / times.count
        let even = gap % 60 == 0 && zip(times, times.dropFirst()).allSatisfy { $1 - $0 == gap }
            && times[0] + 24 * 60 - times.last! == gap
        if even { return gap == 60 ? "every hour" : "every \(gap / 60) hours" }
        return "\(times.count) times a day"
    }

    var keepSummary: String {
        switch unit {
        case .days: return keep == 1 ? "Backups are kept for 1 day." : "Backups are kept for \(keep) days."
        case .backups: return keep == 1 ? "Only the newest backup is kept." : "The newest \(keep) backups are kept."
        }
    }
}

/// The sheet for choosing backup times and how much to keep.
final class PlanEditor: NSObject, NSTextFieldDelegate {
    let sheet = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
    private let backups: [Backup]
    private let completion: (Plan?) -> Void
    private var minutes: [Int]
    private var unit: Plan.Unit

    private let grid = NSStackView()
    private let main = NSStackView()
    private let amount = NSTextField(string: "")
    private let hint = NSTextField(wrappingLabelWithString: "")
    private let presets = NSPopUpButton(frame: .zero, pullsDown: true)
    private lazy var units: NSPopUpButton = {
        let b = NSPopUpButton()
        b.addItems(withTitles: ["days", "backups"])
        b.target = self
        b.action = #selector(unitChanged)
        return b
    }()
    private lazy var addButton = NSButton(title: "Add Time", target: self, action: #selector(addTime))
    private lazy var defaultsButton = NSButton(title: "Use Defaults", target: self, action: #selector(useDefaults))
    private lazy var cancelButton = NSButton(title: "Cancel", target: self, action: #selector(cancel))
    private lazy var saveButton = NSButton(title: "Save", target: self, action: #selector(save))

    init(plan: Plan, backups: [Backup], completion: @escaping (Plan?) -> Void) {
        self.backups = backups
        self.completion = completion
        minutes = plan.times
        unit = plan.unit
        super.init()
        build()
        load(plan)
    }

    private var plan: Plan? {
        guard let keep = Int(amount.stringValue.trimmingCharacters(in: .whitespaces)),
              (1...Plan.maximumKeep).contains(keep) else { return nil }
        return Plan(times: minutes, keep: keep, unit: unit)
    }

    private func load(_ plan: Plan) {
        minutes = plan.times
        unit = plan.unit
        amount.stringValue = "\(plan.keep)"
        units.selectItem(at: unit == .days ? 0 : 1)
        rebuildTimes()
    }

    // MARK: Actions

    @objc private func timeChanged(_ picker: NSDatePicker) {
        minutes[picker.tag] = Int(picker.dateValue.timeIntervalSinceReferenceDate / 60)
        updateHint()
    }

    @objc private func removeTime(_ button: NSButton) {
        minutes.remove(at: button.tag)
        rebuildTimes()
    }

    @objc private func addTime() {
        var new = minutes.last ?? 0
        repeat { new = (new + 60) % (24 * 60) } while minutes.contains(new)
        minutes.append(new)
        rebuildTimes()
    }

    @objc private func usePreset() {
        guard let hours = presets.selectedItem?.representedObject as? Int else { return }
        minutes = Array(stride(from: 0, to: 24 * 60, by: hours * 60))
        rebuildTimes()
    }

    /// Converts the number too, so switching from 14 days doesn't quietly mean only 14 backups.
    @objc private func unitChanged() {
        let new: Plan.Unit = units.indexOfSelectedItem == 0 ? .days : .backups
        if new != unit, let current = plan {
            let perDay = current.times.count
            let converted = new == .backups ? current.keep * perDay : (current.keep + perDay - 1) / perDay
            amount.stringValue = "\(min(converted, Plan.maximumKeep))"
        }
        unit = new
        updateHint()
    }

    func controlTextDidChange(_ notification: Notification) { updateHint() }

    @objc private func useDefaults() { load(.standard) }
    @objc private func cancel() { finish(nil) }

    @objc private func save() {
        sheet.makeFirstResponder(nil)   // commits a time that's still being typed
        if let plan = plan { finish(plan) }
    }

    private func finish(_ plan: Plan?) {
        sheet.sheetParent?.endSheet(sheet)
        completion(plan)
    }

    // MARK: Layout

    private func updateHint() {
        saveButton.isEnabled = plan != nil
        guard let plan = plan else {
            hint.stringValue = "Enter a number from 1 to \(Plan.maximumKeep)."
            hint.textColor = .systemRed
            return
        }
        let count = plan.unit == .days ? plan.keep * plan.times.count : plan.keep
        var text = count == 1 ? "1 backup" : "About \(count) backups"
        if let size = backups.first?.bytes {
            text += ", using up to " + ByteCountFormatter.string(fromByteCount: size * Int64(count), countStyle: .file)
        }
        text += "."
        let doomed = plan.expired(backups, now: Date()).count
        if doomed > 0 {
            text += doomed == 1 ? " 1 backup you have now will be deleted after the next backup."
                : " \(doomed) backups you have now will be deleted after the next backup."
        }
        hint.stringValue = text
        hint.textColor = doomed > 0 ? .systemOrange : .secondaryLabelColor
    }

    private func rebuildTimes() {
        grid.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let cells = minutes.enumerated().map { index, value -> NSView in
            let picker = NSDatePicker()
            picker.datePickerStyle = .textFieldAndStepper
            picker.datePickerElements = .hourMinute
            picker.timeZone = TimeZone(identifier: "GMT")
            picker.dateValue = Plan.date(minutes: value)
            picker.tag = index
            picker.target = self
            picker.action = #selector(timeChanged)
            let remove = NSButton(image: NSImage(systemSymbolName: "minus.circle", accessibilityDescription: "Remove this time")!,
                                  target: self, action: #selector(removeTime))
            remove.isBordered = false
            remove.tag = index
            remove.isEnabled = minutes.count > 1
            let cell = NSStackView(views: [picker, remove])
            cell.spacing = 4
            return cell
        }
        for start in stride(from: 0, to: cells.count, by: 4) {
            let row = NSStackView(views: Array(cells[start..<min(start + 4, cells.count)]))
            row.spacing = 14
            grid.addArrangedSubview(row)
        }
        addButton.isEnabled = minutes.count < Plan.maximumTimes
        updateHint()
        sheet.setContentSize(main.fittingSize)
    }

    private func build() {
        func heading(_ text: String) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
            return label
        }
        presets.addItem(withTitle: "Evenly Spaced")
        for hours in [1, 2, 3, 4, 6, 8, 12, 24] {
            presets.addItem(withTitle: hours == 1 ? "Every hour" : hours == 24 ? "Once a day" : "Every \(hours) hours")
            presets.lastItem?.representedObject = hours
        }
        presets.target = self
        presets.action = #selector(usePreset)

        grid.orientation = .vertical
        grid.alignment = .leading
        grid.spacing = 8
        amount.alignment = .right
        amount.delegate = self
        saveButton.keyEquivalent = "\r"
        cancelButton.keyEquivalent = "\u{1b}"

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [defaultsButton, spacer, cancelButton, saveButton])
        let keepRow = NSStackView(views: [NSTextField(labelWithString: "Keep"), amount, units])
        for view in [heading("Back up every day at"), grid, NSStackView(views: [addButton, presets]),
                     heading("How much to keep"), keepRow, hint, buttons] {
            main.addArrangedSubview(view)
        }
        main.orientation = .vertical
        main.alignment = .leading
        main.spacing = 10
        main.setCustomSpacing(20, after: main.arrangedSubviews[2])
        main.setCustomSpacing(20, after: hint)
        main.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        sheet.contentView = main
        NSLayoutConstraint.activate([
            main.widthAnchor.constraint(equalToConstant: 520),
            amount.widthAnchor.constraint(equalToConstant: 60),
            hint.widthAnchor.constraint(equalToConstant: 480),
            hint.heightAnchor.constraint(greaterThanOrEqualToConstant: 32),
            buttons.widthAnchor.constraint(equalToConstant: 480),
        ])
    }
}
