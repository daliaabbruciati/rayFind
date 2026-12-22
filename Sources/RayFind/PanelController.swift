import AppKit
import SwiftUI
import Quartz

final class SearchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Owns the Spotlight-style floating panel and QuickLook preview.
final class PanelController: NSObject, NSWindowDelegate, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    let panel: SearchPanel
    let state: AppState

    /// Set by AppDelegate: rechecks Full Disk Access and starts indexing when granted.
    var onRecheckPermissions: (() -> Void)?

    private var keyMonitor: Any?
    private var quickLookURL: URL?

    init(state: AppState) {
        self.state = state
        let rect = NSRect(x: 0, y: 0, width: 760, height: 460)
        panel = SearchPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()

        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.delegate = self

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
        hosting.frame = NSRect(origin: .zero, size: rect.size)
        panel.contentView = hosting
    }

    // MARK: - Show / hide

    /// Shows the panel without discarding the previous search. The query and
    /// results stay visible, the text is selected so typing starts a new search
    /// only when the user actually types.
    func show() {
        state.prepareForShow()
        positionPanel()
        installMonitorsIfNeeded()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [weak self] in
            self?.state.focusSearchField(selectAll: true)
        }
    }

    /// Hides the panel (Esc, hot key, after opening a file). The current search
    /// is preserved and restored the next time the panel is shown.
    func hide() {
        if let preview = QLPreviewPanel.shared(), preview.isVisible {
            preview.orderOut(nil)
        }
        panel.orderOut(nil)
    }

    /// Clicking the panel while another app is active must give the keyboard
    /// back to the search field without losing the current query.
    func windowDidBecomeKey(_ notification: Notification) {
        state.focusSearchField(selectAll: false)
    }

    private func positionPanel() {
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

    // MARK: - Global / local event monitors

    private func installMonitorsIfNeeded() {
        if keyMonitor == nil {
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
        // No global click monitor: clicking another app does NOT hide the panel
        // and does NOT reset the search. Esc or the hot key hides it.
    }

    // MARK: - QLPreviewPanelDataSource / Delegate

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        quickLookURL == nil ? 0 : 1
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        (quickLookURL ?? URL(fileURLWithPath: "/")) as NSURL
    }
}
