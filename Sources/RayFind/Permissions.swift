import AppKit

enum Permissions {
    /// Best-effort check for Full Disk Access: without it, protected folders
    /// like ~/Library/Safari cannot be listed.
    static func hasFullDiskAccess() -> Bool {
        // Development hook: lets contributors preview the UI without granting the permission.
        if ProcessInfo.processInfo.environment["RAYFIND_ASSUME_FDA"] == "1" {
            return true
        }
        let fm = FileManager.default
        let home = NSHomeDirectory()
        let probes = [
            "\(home)/Library/Safari",
            "\(home)/Library/Mail",
            "\(home)/Library/Messages",
            "\(home)/Library/Cookies",
            "\(home)/Library/Application Support/com.apple.TCC"
        ]

        for probe in probes {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: probe, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
            do {
                _ = try fm.contentsOfDirectory(atPath: probe)
            } catch {
                return false
            }
        }
        return true
    }

    static func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }
}
