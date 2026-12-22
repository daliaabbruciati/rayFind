import Foundation
import Combine

/// User preferences, persisted in UserDefaults.
final class Settings: ObservableObject {
    static let shared = Settings()

    static let defaultExclusions = ".git, node_modules, .Trash, Caches, DerivedData, .Spotlight-V100, .fseventsd, .TemporaryItems, .DocumentRevisions-V100"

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

    /// Specific paths skipped inside the home folder.
    var excludedSubpaths: [String] {
        let home = NSHomeDirectory()
        return [
            "\(home)/Library/Developer",
            "\(home)/Library/Logs",
            "\(home)/Library/Application Support/RayFind"
        ]
    }

    func isExcluded(path: String) -> Bool {
        let names = excludedNames
        let components = path.split(separator: "/")
        if components.contains(where: { names.contains(String($0)) }) {
            return true
        }
        return excludedSubpaths.contains { path == $0 || path.hasPrefix($0 + "/") }
    }
}
