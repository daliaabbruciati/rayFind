import Foundation
import Combine

/// User preferences, persisted in UserDefaults.
final class Settings: ObservableObject {
    static let shared = Settings()

    static let defaultExclusions = ".git, node_modules, .Trash, Caches, DerivedData, .Spotlight-V100, .fseventsd, .TemporaryItems, .DocumentRevisions-V100"

    /// Bump when the built-in indexing scope or exclusion rules change so
    /// existing indexes are rebuilt once in the background.
    static let exclusionPolicyVersion = 4
    private static let policyVersionKey = "exclusionPolicyVersion"

    private let defaults: UserDefaults

    @Published var indexExternalVolumes: Bool {
        didSet { defaults.set(indexExternalVolumes, forKey: Keys.indexExternalVolumes) }
    }

    @Published var exclusionText: String {
        didSet { defaults.set(exclusionText, forKey: Keys.exclusionText) }
    }

    private enum Keys {
        static let indexExternalVolumes = "indexExternalVolumes"
        static let exclusionText = "exclusionText"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // External volumes are part of the default scope; older builds that
        // turned them off are migrated back on once. Users can still opt out
        // from Settings afterwards.
        if defaults.integer(forKey: Self.policyVersionKey) < Self.exclusionPolicyVersion {
            defaults.set(true, forKey: Keys.indexExternalVolumes)
        }
        if defaults.object(forKey: Keys.indexExternalVolumes) == nil {
            defaults.set(true, forKey: Keys.indexExternalVolumes)
        }
        if defaults.object(forKey: Keys.exclusionText) == nil {
            defaults.set(Settings.defaultExclusions, forKey: Keys.exclusionText)
        }
        indexExternalVolumes = defaults.bool(forKey: Keys.indexExternalVolumes)
        exclusionText = defaults.string(forKey: Keys.exclusionText) ?? Settings.defaultExclusions
    }

    /// Folder names skipped anywhere in the tree (case-sensitive, like the filesystem).
    var excludedNames: Set<String> {
        Set(
            exclusionText
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        )
    }

    /// Inside `~/Library` everything is app/system internal data (WhatsApp media,
    /// browser databases, app caches, plugins, pnpm/npm stores, …) and is skipped.
    /// Only actual user-file locations kept inside Library stay searchable:
    /// iCloud Drive (`Mobile Documents`) and cloud sync folders (`CloudStorage`).
    static let libraryContentFolders: Set<String> = ["Mobile Documents", "CloudStorage"]

    var needsPolicyReindex: Bool {
        defaults.integer(forKey: Self.policyVersionKey) < Self.exclusionPolicyVersion
    }

    func markPolicyReindexDone() {
        defaults.set(Self.exclusionPolicyVersion, forKey: Self.policyVersionKey)
    }

    /// True for paths inside `~/Library` that are not user-file locations.
    func isExcludedSubpath(_ path: String) -> Bool {
        let library = "\(NSHomeDirectory())/Library"
        if path == library { return false }
        guard path.hasPrefix(library + "/") else { return false }
        let top = path.dropFirst(library.count + 1).split(separator: "/").first.map(String.init) ?? ""
        return !Self.libraryContentFolders.contains(top)
    }

    func isExcluded(path: String) -> Bool {
        let names = excludedNames
        let components = path.split(separator: "/")
        if components.contains(where: { names.contains(String($0)) }) {
            return true
        }
        return isExcludedSubpath(path)
    }
}
