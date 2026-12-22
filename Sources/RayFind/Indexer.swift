import Foundation
import Darwin

struct IndexProgress {
    let volumeName: String
    let scanned: Int
    let currentPath: String
}

struct VolumeTarget {
    let path: String
    let name: String
    let isRemovable: Bool
}

/// Scans the configured index roots (Downloads, Documents, Desktop, Applications
/// and opt-in external volumes) into the SQLite index.
///
/// All operations run serially on a private utility queue. A single scan uses
/// several worker threads that walk directories with POSIX `opendir`/`lstat`
/// (much lighter than `FileManager.enumerator`) and flush batches to SQLite.
final class Indexer {
    private let db: Database
    private let settings: Settings
    private let queue = DispatchQueue(label: "rayfind.indexer", qos: .utility)
    let homePath: String

    /// Called on the main thread; nil means "scan finished".
    var onProgress: ((IndexProgress?) -> Void)?
    /// Called on the main thread with the total number of indexed files.
    var onFinished: ((Int64) -> Void)?
    /// Called on the main thread when the set of indexed roots changed
    /// (useful to restart FSEvents).
    var onRootsChanged: (() -> Void)?

    init(db: Database, settings: Settings) {
        self.db = db
        self.settings = settings
        self.homePath = Indexer.normalize(NSHomeDirectory())
    }

    // MARK: - Volume discovery

    /// Folders RayFind indexes: the user's Downloads, Documents and Desktop plus
    /// the Applications folders, so installed and built-in apps can be found.
    /// Application bundles are indexed as single entries (never entered).
    func userTargets() -> [VolumeTarget] {
        let home = homePath
        var specs: [(path: String, name: String)] = [
            ("\(home)/Downloads", "Download"),
            ("\(home)/Documents", "Documenti"),
            ("\(home)/Desktop", "Desktop"),
            ("/Applications", "Applicazioni"),
            ("/System/Applications", "Applicazioni di sistema")
        ]
        let userApps = "\(home)/Applications"
        if FileManager.default.fileExists(atPath: userApps) {
            specs.append((userApps, "Applicazioni utente"))
        }

        var out: [VolumeTarget] = []
        for spec in specs {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: spec.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else { continue }
            let normalized = Indexer.normalize(spec.path)
            guard !out.contains(where: { $0.path == normalized }) else { continue }
            out.append(VolumeTarget(path: normalized, name: spec.name, isRemovable: false))
        }
        return out
    }

    /// All roots for the current settings: the four standard locations, plus
    /// external volumes only if the user opted in.
    func indexTargets() -> [VolumeTarget] {
        var targets = userTargets()
        if settings.indexExternalVolumes {
            let existing = Set(targets.map(\.path))
            targets += externalTargets().filter { !existing.contains($0.path) }
        }
        return targets
    }

    func externalTargets() -> [VolumeTarget] {
        let keys: [URLResourceKey] = [.volumeIsRemovableKey, .volumeIsInternalKey, .volumeIsLocalKey, .volumeNameKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        var out: [VolumeTarget] = []
        for url in urls {
            if let target = target(for: url, prefetched: (try? url.resourceValues(forKeys: Set(keys)))) {
                out.append(target)
            }
        }
        return out
    }

    /// Returns a target only for volumes RayFind should index (external/local disks).
    func target(for url: URL, prefetched: URLResourceValues? = nil) -> VolumeTarget? {
        let path = Indexer.normalize(url.path)
        guard path != "/", path != homePath else { return nil }
        let keys: Set<URLResourceKey> = [.volumeIsRemovableKey, .volumeIsInternalKey, .volumeIsLocalKey, .volumeNameKey]
        guard let values = prefetched ?? (try? url.resourceValues(forKeys: keys)) else { return nil }
        if values.volumeIsLocal == false { return nil }
        let removable = values.volumeIsRemovable ?? false
        let internalDisk = values.volumeIsInternal ?? true
        if !removable && internalDisk { return nil }
        return VolumeTarget(path: path, name: values.volumeName ?? url.lastPathComponent, isRemovable: removable)
    }

    func targetForMountedVolume(url: URL) -> VolumeTarget? {
        guard settings.indexExternalVolumes else { return nil }
        return target(for: url)
    }

    func watchRoots() -> [String] {
        indexTargets().map(\.path)
    }

    // MARK: - Public operations

    /// Called at launch. Reuses the persisted index for all current roots so
    /// starting RayFind never wipes the data the user is about to search. Only
    /// missing roots are scanned; a full rebuild happens on first run, after a
    /// scope change, or when explicitly requested.
    func startup() {
        queue.async { [weak self] in
            guard let self else { return }

            // After an update that changed indexing scope or exclusion rules,
            // rebuild once off to the side so old entries disappear without
            // interrupting searching.
            if self.settings.needsPolicyReindex {
                self.performFullReindex()
                self.settings.markPolicyReindexDone()
                return
            }

            let targets = self.indexTargets()
            let existingVolumes = Set(self.db.allVolumePaths())
            let active = Set(targets.map(\.path))
            for existing in existingVolumes where !active.contains(existing) {
                self.db.removeVolume(path: existing)
            }

            for target in targets where !existingVolumes.contains(target.path) {
                let volumeId = self.db.upsertVolume(path: target.path, name: target.name, isRemovable: target.isRemovable)
                self.scan(root: target.path, volumeId: volumeId, volumeName: target.name, reset: true, insertRoot: false, store: self.db)
            }

            self.report(nil)
            self.notifyFinished()
            DispatchQueue.main.async { self.onRootsChanged?() }
        }
    }

    /// Full reindex of all current roots, built off to the side and swapped in
    /// atomically so search stays usable while it runs.
    func indexEverything() {
        queue.async { [weak self] in
            self?.performFullReindex()
        }
    }

    private func performFullReindex() {
        let targets = indexTargets()

        var build: Database? = db.makeBuildDatabase()
        if let staging = build {
            staging.beginBulk()
            for target in targets {
                let volumeId = staging.upsertVolume(path: target.path, name: target.name, isRemovable: target.isRemovable)
                scan(root: target.path, volumeId: volumeId, volumeName: target.name, reset: false, insertRoot: false, store: staging)
            }
            staging.endBulk()
            staging.prepareForSwap()
        }
        // Release the staging connections so its file can replace the live index.
        build = nil
        db.adoptBuildDatabase()

        report(nil)
        notifyFinished()
        DispatchQueue.main.async { self.onRootsChanged?() }
    }

    /// Indexes a single external volume (e.g. after it has been mounted).
    /// The live indexes are kept in place so search stays fast during the scan.
    func indexVolume(_ target: VolumeTarget) {
        queue.async { [weak self] in
            guard let self else { return }
            let path = Indexer.normalize(target.path)
            let volumeId = self.db.upsertVolume(path: path, name: target.name, isRemovable: target.isRemovable)
            self.scan(root: path, volumeId: volumeId, volumeName: target.name, reset: true, insertRoot: false, store: self.db)
            self.report(nil)
            self.notifyFinished()
            DispatchQueue.main.async { self.onRootsChanged?() }
        }
    }

    /// Removes a volume and all its files from the index.
    func removeVolume(path: String) {
        let normalized = Indexer.normalize(path)
        queue.async { [weak self] in
            guard let self else { return }
            self.db.removeVolume(path: normalized)
            self.notifyFinished()
            DispatchQueue.main.async { self.onRootsChanged?() }
        }
    }

    /// Applies incremental changes reported by FSEvents.
    func updatePaths(_ paths: [String]) {
        let normalized = paths.map(Indexer.normalize)
        queue.async { [weak self] in
            guard let self else { return }
            let filtered = normalized.filter { !self.settings.isExcluded(path: $0) && !Indexer.isIgnoredPath($0) }
            let sorted = Array(Set(filtered)).sorted { $0.count < $1.count }
            var roots: [String] = []
            for path in sorted where !roots.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) {
                roots.append(path)
            }

            var changed = false
            let fm = FileManager.default
            let volumeRoots = Set(self.db.allVolumePaths())
            for path in roots {
                guard let volumeId = self.db.volumeId(forPath: path) else { continue }
                // An app bundle itself is indexed as one entry, never entered.
                let name = (path as NSString).lastPathComponent
                let isBundle = Indexer.isPackageBundle(name: name)
                var isDirectory: ObjCBool = false
                if fm.fileExists(atPath: path, isDirectory: &isDirectory) {
                    if isDirectory.boolValue && !isBundle {
                        let insertRoot = !volumeRoots.contains(path)
                        self.scan(root: path, volumeId: volumeId, volumeName: "", reset: true, insertRoot: insertRoot, store: self.db)
                    } else {
                        self.db.deletePrefix(path: path)
                        if let file = self.fileInfo(path: path) {
                            self.db.insertBatch([file], volumeId: volumeId)
                        }
                    }
                } else {
                    self.db.deletePrefix(path: path)
                }
                changed = true
            }

            if changed {
                self.notifyFinished()
            }
        }
    }

    // MARK: - Path helpers

    /// Canonicalizes a path with realpath so stored and incoming paths always match,
    /// even when the path no longer exists (e.g. a deleted file).
    static func normalize(_ path: String) -> String {
        var current = path
        var suffix: [String] = []
        while current != "/" && !current.isEmpty {
            if let resolved = realpath(current, nil) {
                var result = String(cString: resolved)
                free(resolved)
                for component in suffix.reversed() {
                    result = (result as NSString).appendingPathComponent(component)
                }
                return result
            }
            suffix.append((current as NSString).lastPathComponent)
            current = (current as NSString).deletingLastPathComponent
        }
        return "/"
    }

    static func fileExtension(of name: String) -> String {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return "" }
        let ext = name[name.index(after: dot)...]
        return ext.isEmpty ? "" : ext.lowercased()
    }

    /// Application/executable bundles: indexed as a single folder, never entered.
    private static let packageExtensions: Set<String> = [
        "app", "appex", "bundle", "framework", "kext", "plugin",
        "prefpane", "qlgenerator", "saver", "service", "xpc"
    ]

    static func isPackageBundle(name: String) -> Bool {
        packageExtensions.contains(fileExtension(of: name))
    }

    /// Hidden (dot) entries and paths *inside* an app bundle are app/system
    /// internals, not user files, so incremental FSEvents updates skip them too.
    /// The bundle folder itself stays allowed: apps are indexed as single entries.
    static func isIgnoredPath(_ path: String) -> Bool {
        let components = path.split(separator: "/").map(String.init)
        if components.contains(where: { $0.hasPrefix(".") }) { return true }
        return components.dropLast().contains(where: { isPackageBundle(name: $0) })
    }

    // MARK: - Concurrent scanning

    private final class ScanState {
        let volumeId: Int64
        let excludedNames: Set<String>
        let settings: Settings
        let condition = NSCondition()

        var stack: [String] = []
        var activeWorkers = 0
        var scanned = 0

        init(volumeId: Int64, settings: Settings, scanned: Int = 0) {
            self.volumeId = volumeId
            self.excludedNames = settings.excludedNames
            self.settings = settings
            self.scanned = scanned
        }

        func addScanned(_ count: Int) {
            condition.lock()
            scanned += count
            condition.unlock()
        }

        var scannedCount: Int {
            condition.lock()
            defer { condition.unlock() }
            return scanned
        }
    }

    private func scan(root: String, volumeId: Int64, volumeName: String, reset: Bool, insertRoot: Bool, store: Database) {
        let fm = FileManager.default
        if reset {
            store.deletePrefix(path: root)
        }

        var initialScanned = 0
        if insertRoot {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: root, isDirectory: &isDirectory), let file = fileInfo(path: root) else { return }
            store.insertBatch([file], volumeId: volumeId)
            initialScanned = 1
            if !isDirectory.boolValue {
                report(IndexProgress(volumeName: volumeName, scanned: 1, currentPath: root))
                return
            }
        }

        var rootIsDirectory: ObjCBool = false
        guard fm.fileExists(atPath: root, isDirectory: &rootIsDirectory), rootIsDirectory.boolValue else {
            report(IndexProgress(volumeName: volumeName, scanned: initialScanned, currentPath: root))
            return
        }

        let state = ScanState(
            volumeId: volumeId,
            settings: settings,
            scanned: initialScanned
        )
        state.stack = [root]

        let workerCount = min(6, max(2, ProcessInfo.processInfo.activeProcessorCount - 1))
        let group = DispatchGroup()
        for _ in 0..<workerCount {
            group.enter()
            DispatchQueue.global(qos: .utility).async { [weak self] in
                self?.workerLoop(state, store: store)
                group.leave()
            }
        }

        while group.wait(timeout: .now() + 0.15) == .timedOut {
            report(IndexProgress(volumeName: volumeName, scanned: state.scannedCount, currentPath: root))
        }
        report(IndexProgress(volumeName: volumeName, scanned: state.scannedCount, currentPath: root))
    }

    private func workerLoop(_ state: ScanState, store: Database) {
        var batch: [IndexedFile] = []
        batch.reserveCapacity(2500)
        let db = store

        while true {
            state.condition.lock()
            while state.stack.isEmpty && state.activeWorkers > 0 {
                state.condition.wait()
            }
            if state.stack.isEmpty && state.activeWorkers == 0 {
                state.condition.unlock()
                break
            }
            let directory = state.stack.removeLast()
            state.activeWorkers += 1
            state.condition.unlock()

            let (subdirectories, count) = readDirectory(directory, state: state, batch: &batch)
            if count > 0 {
                state.addScanned(count)
            }
            if batch.count >= 2500 {
                db.insertBatch(batch, volumeId: state.volumeId)
                batch.removeAll(keepingCapacity: true)
            }

            state.condition.lock()
            state.activeWorkers -= 1
            if !subdirectories.isEmpty {
                state.stack.append(contentsOf: subdirectories)
            }
            if state.activeWorkers == 0 || !subdirectories.isEmpty {
                state.condition.broadcast()
            }
            state.condition.unlock()
        }

        if !batch.isEmpty {
            db.insertBatch(batch, volumeId: state.volumeId)
        }
    }

    /// Reads a single directory with POSIX calls. Subdirectories are returned
    /// to the worker pool; every file/folder entry is appended to `batch`.
    private func readDirectory(_ directory: String, state: ScanState, batch: inout [IndexedFile]) -> (subdirectories: [String], count: Int) {
        guard let handle = opendir(directory) else { return ([], 0) }
        defer { closedir(handle) }

        var subdirectories: [String] = []
        var count = 0
        let excludedNames = state.excludedNames
        let directoryPrefix = directory == "/" ? "/" : directory + "/"

        while let entry = readdir(handle) {
            let name = Indexer.entryName(entry)
            if name == "." || name == ".." { continue }
            // Hidden files/folders (caches, app state, dotfiles) are system/app internals.
            if name.hasPrefix(".") { continue }
            if excludedNames.contains(name) { continue }

            let fullPath = directoryPrefix + name
            if state.settings.isExcludedSubpath(fullPath) { continue }

            var info = Darwin.stat()
            if lstat(fullPath, &info) != 0 { continue }

            let mode = info.st_mode & 0o170000
            if mode == 0o120000 { continue } // symbolic link
            let isDirectory = mode == 0o040000
            if !isDirectory && mode != 0o100000 { continue } // only regular files

            // Show an .app/.bundle as a folder, but never index the app's internals.
            if isDirectory && !Indexer.isPackageBundle(name: name) {
                subdirectories.append(fullPath)
            }

            let modified = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1_000_000_000
            batch.append(IndexedFile(
                path: fullPath,
                name: name,
                isDirectory: isDirectory,
                ext: isDirectory ? "" : Indexer.fileExtension(of: name),
                size: isDirectory ? 0 : Int64(info.st_size),
                modifiedAt: modified
            ))
            count += 1
        }
        return (subdirectories, count)
    }

    private static func entryName(_ entry: UnsafeMutablePointer<dirent>) -> String {
        var rawName = entry.pointee.d_name
        let length = Int(entry.pointee.d_namlen)
        let capacity = min(length + 1, MemoryLayout.size(ofValue: rawName))
        return withUnsafePointer(to: &rawName) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: capacity) { cString in
                String(cString: cString)
            }
        }
    }

    private func fileInfo(path: String) -> IndexedFile? {
        var info = Darwin.stat()
        guard lstat(path, &info) == 0 else { return nil }
        let mode = info.st_mode & 0o170000
        if mode == 0o120000 { return nil }
        let isDirectory = mode == 0o040000
        if !isDirectory && mode != 0o100000 { return nil }
        let name = (path as NSString).lastPathComponent
        let modified = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1_000_000_000
        return IndexedFile(
            path: path,
            name: name,
            isDirectory: isDirectory,
            ext: isDirectory ? "" : Indexer.fileExtension(of: name),
            size: isDirectory ? 0 : Int64(info.st_size),
            modifiedAt: modified
        )
    }

    // MARK: - Notifications to the UI (always on main thread)

    private func report(_ progress: IndexProgress?) {
        DispatchQueue.main.async { [weak self] in
            self?.onProgress?(progress)
        }
    }

    private func notifyFinished() {
        let count = db.totalCount()
        DispatchQueue.main.async { [weak self] in
            self?.onFinished?(count)
        }
    }
}
