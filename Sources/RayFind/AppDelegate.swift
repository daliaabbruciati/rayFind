import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var state: AppState!
    private var panelController: PanelController!
    private var settingsWindow: SettingsWindowController?
    private var hotKey: GlobalHotKey!
    private var statusItem: NSStatusItem!
    private let watcher = FSEventsWatcher()
    private var isIndexingStarted = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let settings = Settings.shared

        let env = ProcessInfo.processInfo.environment
        let dataDir: URL
        if let override = env["RAYFIND_DATA_DIR"], !override.isEmpty {
            dataDir = URL(fileURLWithPath: override, isDirectory: true)
        } else {
            dataDir = URL(fileURLWithPath: "\(NSHomeDirectory())/Library/Application Support/RayFind", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        let db = Database(path: dataDir.appendingPathComponent("index.sqlite3").path)
        let indexer = Indexer(db: db, settings: settings)
        let engine = SearchEngine(db: db)
        state = AppState(db: db, engine: engine, indexer: indexer, settings: settings)

        indexer.onProgress = { [weak self] progress in
            self?.state.updateProgress(progress)
        }
        indexer.onFinished = { [weak self] count in
            self?.state.indexDidFinish(count: count)
        }
        indexer.onRootsChanged = { [weak self] in
            self?.restartWatcher()
        }

        panelController = PanelController(state: state)
        panelController.onRecheckPermissions = { [weak self] in
            self?.recheckPermissions()
        }

        setupStatusItem()
        setupHotKey()
        setupWorkspaceObservers()

        // A second launch attempt (e.g. double-click while already running) forwards here.
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleShowPanelNotification(_:)),
            name: .rayFindShowPanel,
            object: nil
        )

        state.refreshCount()
        checkPermissionsAndStart()

        if env["RAYFIND_SHOW_PANEL"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.panelController.show()
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Dock icon click (or reopening the app) brings the panel back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        panelController.show()
        return false
    }

    /// Coming back to RayFind via ⌘Tab, Dock, Mission Control or App Exposé
    /// restores the panel with the previous search.
    func applicationDidBecomeActive(_ notification: Notification) {
        guard let panelController else { return }
        if panelController.hasBeenShown && !panelController.panel.isVisible {
            panelController.show()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        watcher.stop()
    }

    // MARK: - Indexing / permissions

    private func checkPermissionsAndStart() {
        let granted = Permissions.hasFullDiskAccess()
        state.hasFDA = granted
        if granted && !isIndexingStarted {
            isIndexingStarted = true
            state.indexer.indexEverything()
        }
    }

    private func recheckPermissions() {
        let granted = Permissions.hasFullDiskAccess()
        state.hasFDA = granted
        if granted && !isIndexingStarted {
            isIndexingStarted = true
            state.indexer.indexEverything()
        } else if granted {
            state.refreshCount()
        }
    }

    private func restartWatcher() {
        watcher.start(paths: state.indexer.watchRoots())
    }

    // MARK: - Volume events

    private func setupWorkspaceObservers() {
        watcher.onChanges = { [weak self] paths in
            self?.state.indexer.updatePaths(paths)
        }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(volumeDidMount(_:)), name: NSWorkspace.didMountNotification, object: nil)
        center.addObserver(self, selector: #selector(volumeDidUnmount(_:)), name: NSWorkspace.didUnmountNotification, object: nil)
    }

    @objc private func volumeDidMount(_ notification: Notification) {
        guard let url = notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
        guard let target = state.indexer.targetForMountedVolume(url: url) else { return }
        // Give the volume a moment to settle before scanning it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            self?.state.indexer.indexVolume(target)
        }
    }

    @objc private func volumeDidUnmount(_ notification: Notification) {
        guard let url = notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
        state.indexer.removeVolume(path: url.standardizedFileURL.path)
    }

    // MARK: - Hot key

    private func setupHotKey() {
        hotKey = GlobalHotKey()
        hotKey.onPressed = { [weak self] in
            guard let self else { return }
            let panel = self.panelController.panel
            if panel.isVisible && panel.isKeyWindow {
                self.panelController.hide()
            } else {
                self.panelController.show()
            }
        }
        if !hotKey.register() {
            NSLog("RayFind: shortcut ⌥⌘Space could not be registered, use the menu bar icon.")
        }
    }

    // MARK: - Status bar

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "magnifyingglass.circle", accessibilityDescription: "RayFind")
            button.toolTip = "RayFind — ⌥⌘Space"
        }

        let menu = NSMenu()
        let openItem = NSMenuItem(title: "Apri RayFind", action: #selector(showPanelAction), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        menu.addItem(.separator())

        let reindexItem = NSMenuItem(title: "Reindicizza tutto", action: #selector(reindexAction), keyEquivalent: "")
        reindexItem.target = self
        menu.addItem(reindexItem)

        let settingsItem = NSMenuItem(title: "Impostazioni…", action: #selector(settingsAction), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Esci da RayFind", action: #selector(quitAction), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    @objc private func handleShowPanelNotification(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.panelController.show()
        }
    }

    @objc private func showPanelAction() {
        panelController.show()
    }

    @objc private func reindexAction() {
        state.indexer.indexEverything()
    }

    @objc private func settingsAction() {
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(
                state: state,
                settings: state.settings,
                onReindex: { [weak self] in self?.state.indexer.indexEverything() }
            )
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.showWindow(nil)
    }

    @objc private func quitAction() {
        NSApp.terminate(nil)
    }
}
