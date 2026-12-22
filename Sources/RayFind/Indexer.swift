import Foundation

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

/// Scans the home folder and external volumes into the SQLite index.
/// All work happens serially on a private utility queue.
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
        self.homePath = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path
    }

    // MARK: - Volume discovery

    func homeTarget() -> VolumeTarget {
        let volumeName = (try? URL(fileURLWithPath: homePath).resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? "Macintosh HD"
        return VolumeTarget(path: homePath, name: volumeName, isRemovable: false)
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
        var roots = [homePath]
        if settings.indexExternalVolumes {
            roots += externalTargets().map(\.path)
        }
        return roots
    }

    // MARK: - Public operations

    /// Full reindex of the home folder and all eligible external volumes.
    func indexEverything() {
        queue.async { [weak self] in
            guard let self else { return }
            var targets = [self.homeTarget()]
            if self.settings.indexExternalVolumes {
                targets += self.externalTargets()
            }

            // Forget volumes that are no longer mounted / enabled.
            let active = Set(targets.map(\.path))
            for existing in self.db.allVolumePaths() where !active.contains(existing) {
                self.db.removeVolume(path: existing)
            }

            for target in targets {
                let volumeId = self.db.upsertVolume(path: target.path, name: target.name, isRemovable: target.isRemovable)
                self.scan(root: target.path, volumeId: volumeId, volumeName: target.name, reset: true, insertRoot: false)
            }

            self.report(nil)
            self.notifyFinished()
            DispatchQueue.main.async { self.onRootsChanged?() }
        }
    }

    /// Indexes a single external volume (e.g. after it has been mounted).
    func indexVolume(_ target: VolumeTarget) {
        queue.async { [weak self] in
            guard let self else { return }
            let volumeId = self.db.upsertVolume(path: target.path, name: target.name, isRemovable: target.isRemovable)
            self.scan(root: target.path, volumeId: volumeId, volumeName: target.name, reset: true, insertRoot: false)
            self.report(nil)
            self.notifyFinished()
            DispatchQueue.main.async { self.onRootsChanged?() }
        }
    }

    /// Removes a volume and all its files from the index.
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
            let filtered = normalized.filter { !self.settings.isExcluded(path: $0) }
            let sorted = Array(Set(filtered)).sorted { $0.count < $1.count }
            var roots: [String] = []
            for path in sorted where !roots.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) {
                roots.append(path)
            }

            var changed = false
            let fm = FileManager.default
            for path in roots {
                guard let volumeId = self.db.volumeId(forPath: path) else { continue }
                var isDirectory: ObjCBool = false
                if fm.fileExists(atPath: path, isDirectory: &isDirectory) {
                    if isDirectory.boolValue {
                        self.scan(root: path, volumeId: volumeId, volumeName: "", reset: true, insertRoot: path != self.homePath)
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

    // MARK: - Scanning

    private func scan(root: String, volumeId: Int64, volumeName: String, reset: Bool, insertRoot: Bool) {
        let fm = FileManager.default
        let rootURL = URL(fileURLWithPath: root)

        if reset {
            db.deletePrefix(path: root)
        }

        var batch: [IndexedFile] = []
        batch.reserveCapacity(3000)
        var scanned = 0
        var lastReport = Date.distantPast

        if insertRoot {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: root, isDirectory: &isDirectory) else { return }
            if let file = fileInfo(path: root) {
                batch.append(file)
                scanned += 1
                if !isDirectory.boolValue {
                    db.insertBatch(batch, volumeId: volumeId)
                    report(IndexProgress(volumeName: volumeName, scanned: scanned, currentPath: root))
                    return
                }
            }
        }

        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsPackageDescendants],
            errorHandler: { _, _ in true }
        ) else { return }

        let excludedNames = settings.excludedNames
        let excludedSubpaths = settings.excludedSubpaths

        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            let path = url.path

            if excludedNames.contains(name) || excludedSubpaths.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) {
                enumerator.skipDescendants()
                continue
            }

            guard let values = try? url.resourceValues(forKeys: keys) else { continue }
            if values.isSymbolicLink == true {
                if values.isDirectory == true { enumerator.skipDescendants() }
                continue
            }

            let isDirectory = values.isDirectory ?? false
            let file = IndexedFile(
                path: path,
                name: name,
                isDirectory: isDirectory,
                ext: isDirectory ? "" : url.pathExtension.lowercased(),
                size: Int64(values.fileSize ?? 0),
                modifiedAt: values.contentModificationDate?.timeIntervalSince1970 ?? 0
            )
            batch.append(file)
            scanned += 1

            if batch.count >= 3000 {
                db.insertBatch(batch, volumeId: volumeId)
                batch.removeAll(keepingCapacity: true)
            }

            if scanned % 300 == 0 {
                let now = Date()
                if now.timeIntervalSince(lastReport) > 0.2 {
                    lastReport = now
                    report(IndexProgress(volumeName: volumeName, scanned: scanned, currentPath: path))
                }
            }
        }

        if !batch.isEmpty {
            db.insertBatch(batch, volumeId: volumeId)
        }
        report(IndexProgress(volumeName: volumeName, scanned: scanned, currentPath: root))
    }

    private func fileInfo(path: String) -> IndexedFile? {
        let url = URL(fileURLWithPath: path)
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        let isDirectory = values.isDirectory ?? false
        return IndexedFile(
            path: path,
            name: url.lastPathComponent,
            isDirectory: isDirectory,
            ext: isDirectory ? "" : url.pathExtension.lowercased(),
            size: Int64(values.fileSize ?? 0),
            modifiedAt: values.contentModificationDate?.timeIntervalSince1970 ?? 0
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
