import Foundation

struct Backup: Equatable {
    let url: URL
    let date: Date
    let fileCount: Int
    let bytes: Int64
}

enum BackupError: LocalizedError {
    case noSessionFiles(String)
    case damagedBackup(String)
    case rollbackFailed(String)
    case secondFolderMissing(String)

    var errorDescription: String? {
        switch self {
        case .noSessionFiles(let path):
            return "No Chrome session files were found in \(path)."
        case .damagedBackup(let name):
            return "The backup “\(name)” has no Chrome session files in it, so it can't be restored."
        case .rollbackFailed(let path):
            return "The restore was interrupted. Your previous session files are safe in \(path)."
        case .secondFolderMissing(let path):
            return "\(path) can't be found. If it's on an external or network drive, connect it. Copying will catch up by itself."
        }
    }
}

/// Copies Chrome's Sessions folder into dated folders and back again.
/// File names are never changed; only the enclosing folder carries the date.
final class BackupStore {
    let source: URL
    let root: URL
    let plan: Plan
    private let now: () -> Date
    private let fm = FileManager.default
    private let partialPrefix = ".partial-"

    init(source: URL, root: URL, plan: Plan = .standard, now: @escaping () -> Date = Date.init) {
        self.source = source
        self.root = root
        self.plan = plan
        self.now = now
    }

    static let folderFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        f.isLenient = false
        return f
    }()

    // MARK: Listing

    /// All backups, newest first.
    func list(skipping skipped: Set<String> = []) -> [Backup] {
        let folders = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                   options: .skipsHiddenFiles)) ?? []
        return folders.compactMap { url -> Backup? in
            guard !skipped.contains(url.lastPathComponent),
                  let date = Self.folderFormat.date(from: url.lastPathComponent),
                  let files = try? sessionFiles(in: url) else { return nil }
            let bytes = files.reduce(Int64(0)) {
                $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
            return Backup(url: url, date: date, fileCount: files.count, bytes: bytes)
        }
        .sorted { $0.date > $1.date }
    }

    /// Backups here, plus any that only exist in the second folder.
    func list(including folder: URL?) -> [Backup] {
        let own = list()
        guard let folder = folder else { return own }
        let extra = copies(in: folder).list(skipping: Set(own.map { $0.url.lastPathComponent }))
        return (own + extra).sorted { $0.date > $1.date }
    }

    private func sessionFiles(in folder: URL) throws -> [URL] {
        try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                                   options: .skipsHiddenFiles)
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
    }

    // MARK: Backing up

    func isDue() -> Bool {
        guard let newest = list().first else { return true }
        return newest.date < plan.currentSlot(at: now())
    }

    @discardableResult
    func backUp(prune shouldPrune: Bool = true) throws -> Backup {
        try fm.createDirectory(at: root, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        removeStalePartials()

        let partial = root.appendingPathComponent(partialPrefix + UUID().uuidString)
        defer { try? fm.removeItem(at: partial) }

        // Chrome may swap a file out mid-copy, so start over if one vanishes.
        var attempt = 1
        while true {
            do {
                try copySession(from: source, to: partial)
                break
            } catch let error as CocoaError where error.isMissingFile && attempt < 3 {
                attempt += 1
                Thread.sleep(forTimeInterval: 0.5)
            }
        }

        // The folder only gets its dated name once the copy is complete.
        var date = now()
        var final = folder(for: date)
        while fm.fileExists(atPath: final.path) {
            date += 1
            final = folder(for: date)
        }
        try fm.moveItem(at: partial, to: final)

        if shouldPrune { prune() }
        guard let made = list().first(where: { $0.url.lastPathComponent == final.lastPathComponent }) else {
            throw BackupError.damagedBackup(final.lastPathComponent)
        }
        return made
    }

    private func folder(for date: Date) -> URL {
        root.appendingPathComponent(Self.folderFormat.string(from: date), isDirectory: true)
    }

    /// Copies are APFS clones where possible: instant, consistent, and free until a file changes.
    private func copySession(from: URL, to: URL) throws {
        let files = try sessionFiles(in: from)
        guard files.contains(where: { $0.lastPathComponent.hasPrefix("Session_") }) else {
            throw BackupError.noSessionFiles(from.path)
        }
        try? fm.removeItem(at: to)
        try fm.createDirectory(at: to, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        for file in files {
            try fm.copyItem(at: file, to: to.appendingPathComponent(file.lastPathComponent))
        }
    }

    func prune() {
        for old in plan.expired(list(), now: now()) {
            try? fm.removeItem(at: old.url)
        }
    }

    // MARK: Second folder

    static let copiesFolderName = "TabSaver3000 Backups"

    /// Copies live in their own subfolder so pruning can't touch anything else in the chosen folder.
    private func copies(in folder: URL) -> BackupStore {
        let root = folder.lastPathComponent == Self.copiesFolderName
            ? folder : folder.appendingPathComponent(Self.copiesFolderName, isDirectory: true)
        return BackupStore(source: source, root: root, plan: plan, now: now)
    }

    /// Copies every backup the folder doesn't have yet, then applies the same limit there.
    func copyAll(to folder: URL) throws {
        // Never create the chosen folder: if its drive is unplugged, that would fill up the wrong disk.
        var isFolder: ObjCBool = false
        guard fm.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else {
            throw BackupError.secondFolderMissing(folder.path)
        }
        let target = copies(in: folder)
        try fm.createDirectory(at: target.root, withIntermediateDirectories: true)
        target.removeStalePartials()

        let present = Set(try fm.contentsOfDirectory(atPath: target.root.path))
        for backup in list() where !present.contains(backup.url.lastPathComponent) {
            let partial = target.root.appendingPathComponent(partialPrefix + UUID().uuidString)
            defer { try? fm.removeItem(at: partial) }
            do {
                try copySession(from: backup.url, to: partial)
            } catch BackupError.noSessionFiles {
                continue   // emptied by hand; nothing to copy
            }
            let final = target.root.appendingPathComponent(backup.url.lastPathComponent, isDirectory: true)
            do {
                try fm.moveItem(at: partial, to: final)
            } catch where fm.fileExists(atPath: final.path) {
                // A scheduled run copied the same backup at the same moment.
            }
        }
        target.prune()
    }

    private func removeStalePartials() {
        let items = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for item in items where item.lastPathComponent.hasPrefix(partialPrefix) {
            let created = (try? item.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            if Date().timeIntervalSince(created) > 3600 { try? fm.removeItem(at: item) }
        }
    }

    // MARK: Restoring

    /// Replaces Chrome's Sessions folder with the backup's contents. Chrome must not be running.
    /// Returns the backup taken of the session being replaced, or nil if there was nothing to save.
    @discardableResult
    func restore(_ backup: Backup) throws -> Backup? {
        let parent = source.deletingLastPathComponent()
        let staged = parent.appendingPathComponent("Sessions.tabsaver-new")
        let previous = parent.appendingPathComponent("Sessions.tabsaver-old")
        defer { try? fm.removeItem(at: staged) }

        do {
            try copySession(from: backup.url, to: staged)
        } catch BackupError.noSessionFiles {
            throw BackupError.damagedBackup(backup.url.lastPathComponent)
        }

        var safety: Backup?
        let hadSource = fm.fileExists(atPath: source.path)
        if hadSource {
            do {
                safety = try backUp(prune: false)
            } catch BackupError.noSessionFiles {
                safety = nil   // nothing worth saving
            }
            try? fm.removeItem(at: previous)
            try fm.moveItem(at: source, to: previous)
        }
        do {
            try fm.moveItem(at: staged, to: source)
        } catch {
            if hadSource {
                do { try fm.moveItem(at: previous, to: source) }
                catch { throw BackupError.rollbackFailed(previous.path) }
            }
            throw error
        }
        try? fm.removeItem(at: previous)
        return safety
    }
}

private extension CocoaError {
    var isMissingFile: Bool { code == .fileNoSuchFile || code == .fileReadNoSuchFile }
}
