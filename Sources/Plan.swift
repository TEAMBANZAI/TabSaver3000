import Foundation

/// When to back up and how much to keep.
struct Plan: Equatable {
    enum Unit: String { case days, backups }

    static let standard = Plan(times: [0, 6 * 60, 12 * 60, 18 * 60], keep: 14, unit: .days)
    static let maximumTimes = 24
    static let maximumKeep = 9999
    /// When keeping by age, never go below this many, so that returning after a long
    /// break doesn't wipe out every older backup.
    static let minimumKept = 4

    let times: [Int]   // minutes after midnight, sorted, at least one
    let keep: Int
    let unit: Unit

    /// Tidies whatever it's given, so a damaged setting can't stop backups or delete them all.
    init(times: [Int], keep: Int, unit: Unit) {
        let valid = Set(times.filter { (0..<24 * 60).contains($0) }).sorted().prefix(Self.maximumTimes)
        self.times = valid.isEmpty ? [0, 6 * 60, 12 * 60, 18 * 60] : Array(valid)
        self.keep = min(max(keep, 1), Self.maximumKeep)
        self.unit = unit
    }

    /// Which of these backups, given newest first, are past the limit.
    func expired(_ backups: [Backup], now: Date) -> [Backup] {
        switch unit {
        case .backups:
            return Array(backups.dropFirst(keep))
        case .days:
            let cutoff = now.addingTimeInterval(-Double(keep) * 24 * 3600)
            return backups.dropFirst(Self.minimumKept).filter { $0.date < cutoff }
        }
    }

    /// The latest scheduled time that has already come.
    func currentSlot(at now: Date) -> Date { slots(around: now).last { $0 <= now }! }

    func nextSlot(after now: Date) -> Date { slots(around: now).first { $0 > now }! }

    private func slots(around now: Date) -> [Date] {
        let cal = Calendar.current
        return (-1...2).flatMap { offset -> [Date] in
            let day = cal.date(byAdding: .day, value: offset, to: now)!
            return times.compactMap { cal.date(bySettingHour: $0 / 60, minute: $0 % 60, second: 0, of: day) }
        }.sorted()
    }
}
