import AppKit

extension Notification.Name {
    /// Distributed notification: ask the running instance to show its panel.
    static let rayFindShowPanel = Notification.Name("com.rayfind.showPanel")
}

// Single-instance guard: if another instance is already running, ask it to
// show the panel and exit immediately (no second icon is created).
let bundleID = Bundle.main.bundleIdentifier ?? "com.rayfind.app"
let allowMultiple = ProcessInfo.processInfo.environment["RAYFIND_ALLOW_MULTIPLE"] == "1"
let otherInstances = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
    .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated }

if !otherInstances.isEmpty && !allowMultiple {
    DistributedNotificationCenter.default().postNotificationName(
        .rayFindShowPanel,
        object: nil,
        userInfo: nil,
        deliverImmediately: true
    )
    usleep(100_000)
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
// Regular app: RayFind stays among open apps (Dock, ⌘Tab, Mission Control / App Exposé)
// so the panel can be brought back with the usual macOS gestures.
app.setActivationPolicy(.regular)
app.run()
