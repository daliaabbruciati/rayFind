import AppKit
import SwiftUI
import Quartz

/// Normal window used as the search panel: it behaves like any app window
/// (Mission Control, App Exposé, ⌘Tab, Dock) but hides itself as soon as the
/// user switches to another app.
final class SearchWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Owns the search window and QuickLook preview.
final class PanelController: NSObject, NSWindowDelegate, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    let panel: SearchWindow
    let state: AppState

    /// Set by AppDelegate: rechecks Full Disk Access and starts indexing when granted.
    var onRecheckPermissions: (() -> Void)?

    /// True once the panel has been shown at least once, so reactivating the
    /// app (Dock, ⌘Tab, Mission Control) brings the search back.
    private(set) var hasBeenShown = false

    private var keyMonitor: Any?
    private var quickLookURL: URL?

    init(state: AppState) {
        self.state = state
        let rect = NSRect(x: 0, y: 0, width: 760, height: 460)
        panel = SearchWindow(contentRect: rect, styleMask: [.titled, .fullSizeContentView, .closable], backing: .buffered, defer: false)
        super.init()

        // Looks borderless, but behaves like a real macOS window.
        panel.title = "RayFind"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = true
        panel.collectionBehavior = [.managed, .participatesInCycle, .fullScreenAuxiliary]
        panel.level = .normal
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.delegate = self
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(button)?.isHidden = true
        }

        let root = PanelRootView(
            state: state,
            onMoveUp: { [weak self] in self?.state.moveSelection(by: -1) },
            onMoveDown: { [weak self] in self?.state.moveSelection(by: 1) },
            onSubmit: { [weak self] in self?.openSelected() },
            onCancel: { [weak self] in self?.hide() },
            onSelect: { [weak self] index in
                self?.state.selectedIndex = index
                self?.openSelected()
            },
            onOpenSettings: { Permissions.openFullDiskAccessSettings() },
            onRecheck: { [weak self] in self?.onRecheckPermissions?() }
        )

        let hosting = NSHostingView(rootView: root)
        hosting.safeAreaRegions = []
        panel.contentView = hosting
        panel.setFrame(NSRect(origin: .zero, size: rect.size), display: false)
        hosting.frame = NSRect(origin: .zero, size: rect.size)
    }

    // MARK: - Show / hide

    /// Shows the window without discarding the previous search. The query and
    /// results stay visible, the text is selected so typing starts a new search
    /// only when the user actually types.
    func show() {
        hasBeenShown = true
        state.prepareForShow()
        positionPanel()
        installKeyMonitorIfNeeded()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [weak self] in
            self?.state.focusSearchField(selectAll: true)
        }
    }

    /// Hides the window (Esc, hot key, after opening a file, or when another
    /// app becomes active). The search is preserved and restored next time.
    func hide() {
        if let preview = QLPreviewPanel.shared(), preview.isVisible {
            preview.orderOut(nil)
        }
        panel.orderOut(nil)
    }

    // MARK: - NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hide()
        return false
    }

    /// Clicking the panel while another app was active gives the keyboard back
    /// to the search field without losing the current query.
    func windowDidBecomeKey(_ notification: Notification) {
        state.focusSearchField(selectAll: false)
    }

    private func positionPanel() {
        // Keep the window where the user dragged it on subsequent openings.
        if panel.frame.origin != .zero {
            let screen = NSScreen.screens.first(where: { NSIntersectsRect($0.visibleFrame, panel.frame) })
            if screen != nil { return }
        }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let size = panel.frame.size
        let x = visible.midX - size.width / 2
        let y = visible.maxY - size.height - max(60, visible.height * 0.16)
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    // MARK: - Actions

    private func openSelected() {
        guard let result = state.selectedResult else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: result.path))
        hide()
    }

    private func revealSelected() {
        guard let result = state.selectedResult else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: result.path)])
        hide()
    }

    private func toggleQuickLook() {
        guard let preview = QLPreviewPanel.shared() else { return }
        if preview.isVisible {
            preview.orderOut(nil)
            return
        }
        guard let result = state.selectedResult else { return }
        quickLookURL = URL(fileURLWithPath: result.path)
        preview.dataSource = self
        preview.delegate = self
        preview.reloadData()
        preview.makeKeyAndOrderFront(nil)
    }

    // MARK: - Key monitor

    private func installKeyMonitorIfNeeded() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isVisible else { return event }
            let flags = event.modifierFlags

            if flags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "y" {
                self.toggleQuickLook()
                return nil
            }
            if flags.contains(.command), event.keyCode == 36 || event.keyCode == 76 {
                self.revealSelected()
                return nil
            }
            if event.keyCode == 53 { // Escape
                if let preview = QLPreviewPanel.shared(), preview.isVisible {
                    preview.orderOut(nil)
                } else {
                    self.hide()
                }
                return nil
            }
            return event
        }
    }

    // MARK: - QLPreviewPanelDataSource / Delegate

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        quickLookURL == nil ? 0 : 1
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        (quickLookURL ?? URL(fileURLWithPath: "/")) as NSURL
    }
}
