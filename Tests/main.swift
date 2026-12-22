// Plain executable test for BackupStore; run with ./test.sh
import Foundation

let fm = FileManager.default
let tmp = fm.temporaryDirectory.appendingPathComponent("tabsaver-tests-\(UUID().uuidString)")
var failures = 0

func check(_ ok: Bool, _ what: String) {
    print(ok ? "  ok    \(what)" : "  FAIL  \(what)")
    if !ok { failures += 1 }
}
func contents(_ dir: URL) -> [String: String] {
    var out: [String: String] = [:]
    for name in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] {
        out[name] = try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8)
    }
    return out
}
func write(_ files: [String: String], to dir: URL) {
    try? fm.removeItem(at: dir)
    try! fm.createDirectory(at: dir, withIntermediateDirectories: true)
    for (name, text) in files {
        try! text.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
}
func at(_ s: String) -> Date { BackupStore.folderFormat.date(from: s)! }

var clock = at("2026-12-21 13.00.00")
func fresh(_ name: String, plan: Plan = .standard) -> BackupStore {
    let base = tmp.appendingPathComponent(name)
    try! fm.createDirectory(at: base.appendingPathComponent("Default"), withIntermediateDirectories: true)
    return BackupStore(source: base.appendingPathComponent("Default/Sessions"),
                       root: base.appendingPathComponent("Backups"), plan: plan, now: { clock })
}
let sessionA = ["Session_1": "a", "Tabs_1": "ta"]
let sessionB = ["Session_2": "b", "Session_3": "bb", "Tabs_2": "tb"]

print("backup")
do {
    let s = fresh("backup")
    check((try? s.backUp()) == nil, "missing Sessions folder is an error")
    write([:], to: s.source)
    check((try? s.backUp()) == nil, "empty Sessions folder is an error")
    check(s.list().isEmpty && contents(s.root).isEmpty, "failed backup leaves nothing behind")
    write(sessionA.merging([".DS_Store": "x"]) { a, _ in a }, to: s.source)
    let b = try! s.backUp()
    check(b.url.lastPathComponent == "2026-12-21 13.00.00", "folder is named by date and time")
    check(contents(b.url) == sessionA, "file names and contents unchanged, .DS_Store skipped")
    let b2 = try! s.backUp()
    check(b2.url != b.url && s.list().count == 2, "second backup in the same second gets its own folder")
}

print("schedule")
do {
    let s = fresh("schedule")
    write(sessionA, to: s.source)
    check(s.isDue(), "due when there are no backups")
    clock = at("2026-12-21 12.00.01"); try! s.backUp()
    clock = at("2026-12-21 17.59.59"); check(!s.isDue(), "not due again within the same 6 hour slot")
    clock = at("2026-12-21 18.00.00"); check(s.isDue(), "due at the next slot")
    clock = at("2026-12-22 00.00.00"); check(s.plan.currentSlot(at: clock) == clock, "midnight is a slot")
}

print("retention")
do {
    let s = fresh("retention")
    write(sessionA, to: s.source)
    clock = at("2026-11-01 00.00.00")
    for _ in 0..<(30 * 4) { try! s.backUp(); clock += 6 * 3600 }
    clock -= 6 * 3600
    let kept = s.list()
    check(kept.count == 57, "30 days of backups prunes to 14 days (\(kept.count) kept)")
    check(clock.timeIntervalSince(kept.last!.date) == 14 * 24 * 3600, "oldest kept is exactly 14 days old")
    clock += 60 * 24 * 3600
    try! s.backUp()
    check(s.list().count == Plan.minimumKept, "after a long break the newest few survive")
    let stray = s.root.appendingPathComponent("my notes")
    try! fm.createDirectory(at: stray, withIntermediateDirectories: true)
    s.prune()
    check(fm.fileExists(atPath: stray.path), "folders the app didn't make are left alone")
}

print("custom plan")
do {
    let p = Plan(times: [22 * 60 + 15, 9 * 60 + 30, 9 * 60 + 30], keep: 3, unit: .backups)
    check(p.times == [570, 1335], "times are sorted and duplicates dropped")
    check(p.currentSlot(at: at("2026-12-21 09.29.59")) == at("2026-12-20 22.15.00"), "before the first time, yesterday's last one counts")
    check(p.currentSlot(at: at("2026-12-21 09.30.00")) == at("2026-12-21 09.30.00"), "a slot starts on the minute")
    check(p.nextSlot(after: at("2026-12-21 09.30.00")) == at("2026-12-21 22.15.00"), "next time today")
    check(p.nextSlot(after: at("2026-12-31 23.00.00")) == at("2027-01-01 09.30.00"), "next time tomorrow, across a year end")
    let s = fresh("custom", plan: p)
    let folder = tmp.appendingPathComponent("custom/copy")
    write(sessionA, to: s.source); write([:], to: folder)
    clock = at("2026-12-01 10.00.00")
    for _ in 0..<6 { try! s.backUp(); try! s.copyAll(to: folder); clock += 40 * 24 * 3600 }
    check(s.list().count == 3, "keeps exactly the chosen number, whatever their age")
    check(try! fm.contentsOfDirectory(atPath: folder.appendingPathComponent(BackupStore.copiesFolderName).path).count == 3, "same in the second folder")
    let week = Plan(times: [0], keep: 7, unit: .days)
    let daily = (0..<20).map { Backup(url: tmp, date: clock.addingTimeInterval(-Double($0) * 86400), fileCount: 1, bytes: 1) }
    check(week.expired(daily, now: clock).count == 12, "keeping 7 days drops anything older")
    check(Plan(times: [], keep: 0, unit: .days) == Plan(times: Plan.standard.times, keep: 1, unit: .days)
          && Plan(times: [-5, 1440], keep: 1, unit: .days).times == Plan.standard.times, "nonsense settings fall back safely")
}

print("restore")
do {
    let s = fresh("restore")
    clock = at("2026-12-01 00.00.00")
    write(sessionA, to: s.source)
    let old = try! s.backUp()
    write(sessionB, to: s.source)
    clock = at("2026-12-21 13.00.00")
    let safety = try! s.restore(old)
    check(contents(s.source) == sessionA, "Sessions folder matches the backup exactly, newer files gone")
    check(safety.map { contents($0.url) } == sessionB, "replaced session was backed up first")
    check(fm.fileExists(atPath: old.url.path), "restoring an old backup doesn't delete it")
    try! s.restore(safety!)
    check(contents(s.source) == sessionB, "restore can be undone")
    let leftovers = try! fm.contentsOfDirectory(atPath: s.source.deletingLastPathComponent().path)
    check(leftovers == ["Sessions"], "no temporary folders left in the Chrome profile")

    let empty = s.root.appendingPathComponent("2026-12-02 00.00.00")
    try! fm.createDirectory(at: empty, withIntermediateDirectories: true)
    let bad = s.list().first { $0.url.lastPathComponent == empty.lastPathComponent }!
    check((try? s.restore(bad)) == nil && contents(s.source) == sessionB, "empty backup is refused, session untouched")

    try! fm.removeItem(at: s.source)
    let nothingToSave = try! s.restore(old)
    check(nothingToSave == nil && contents(s.source) == sessionA, "works when Sessions folder is missing")
}

print("second folder")
do {
    let s = fresh("second")
    let folder = tmp.appendingPathComponent("second/My Folder")
    let copies = folder.appendingPathComponent(BackupStore.copiesFolderName)
    func names(_ dir: URL) -> [String] { ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).sorted() }
    write(sessionA, to: s.source)
    clock = at("2026-12-01 00.00.00")
    let first = try! s.backUp()
    check((try? s.copyAll(to: folder)) == nil && !fm.fileExists(atPath: folder.path),
          "missing folder is an error and isn't created")
    write(["2026-01-01 00.00.00": "mine"], to: folder)
    try! fm.createDirectory(at: folder.appendingPathComponent("2025-01-01 00.00.00"), withIntermediateDirectories: false)
    let mine = names(folder)

    for _ in 0..<3 { clock += 6 * 3600; try! s.backUp() }
    try! s.copyAll(to: folder)
    check(names(copies) == names(s.root) && names(copies).count == 4, "catches up on every backup it missed")
    check(contents(copies.appendingPathComponent(first.url.lastPathComponent)) == sessionA, "copied files are identical")
    try! s.copyAll(to: copies)
    check(names(copies) == names(s.root), "picking the copies folder itself doesn't nest another")

    for _ in 0..<(20 * 4) { clock += 6 * 3600; try! s.backUp(); try! s.copyAll(to: folder) }
    check(names(copies) == names(s.root) && names(copies).count == 57, "two week limit applies there too")
    check(names(folder) == (mine + [BackupStore.copiesFolderName]).sorted(), "nothing else in the folder is touched")

    check(s.list(including: folder) == s.list(), "backups in both places are listed once")
    let count = s.list().count
    try! fm.removeItem(at: s.root)
    let survivors = s.list(including: folder)
    check(survivors.count == count, "copies are still listed if Application Support is wiped")
    write(sessionB, to: s.source)
    try! s.restore(survivors.last!)
    check(contents(s.source) == sessionA, "and can be restored from")
}

print("encrypted copy (newer Chrome)")
do {
    let s = fresh("encrypted")
    let encrypted = s.source.deletingLastPathComponent().appendingPathComponent("Sessions_Encrypted")
    clock = at("2026-12-01 00.00.00")
    write(sessionA, to: s.source)
    let old = try! s.backUp()
    write(["Session_9": "secret"], to: encrypted)
    clock += 3600
    let both = try! s.backUp()
    check(both.fileCount == 3 && contents(both.url.appendingPathComponent("Sessions_Encrypted")) == ["Session_9": "secret"],
          "both folders are backed up")
    let folder = tmp.appendingPathComponent("encrypted/copy"); write([:], to: folder)
    try! s.copyAll(to: folder)
    try! s.restore(old)
    check(contents(s.source) == sessionA && !fm.fileExists(atPath: encrypted.path), "an older backup removes the newer encrypted copy")
    try! fm.removeItem(at: s.root)
    let copy = s.list(including: folder).first { $0.url.lastPathComponent == both.url.lastPathComponent }!
    try! s.restore(copy)
    check(contents(s.source) == sessionA && contents(encrypted) == ["Session_9": "secret"], "both are restored, even from the second folder")
    check(try! Set(fm.contentsOfDirectory(atPath: s.source.deletingLastPathComponent().path)) == ["Sessions", "Sessions_Encrypted"],
          "nothing else is left behind")
    try! fm.removeItem(at: s.source)
    clock += 3600
    check((try? s.backUp())?.fileCount == 1, "works if Chrome ever keeps only the encrypted folder")
}

try? fm.removeItem(at: tmp)
print(failures == 0 ? "All tests passed." : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
