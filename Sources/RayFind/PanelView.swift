import SwiftUI
import AppKit

struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct PanelRootView: View {
    @ObservedObject var state: AppState
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onSubmit: () -> Void
    let onCancel: () -> Void
    let onSelect: (Int) -> Void
    let onOpenSettings: () -> Void
    let onRecheck: () -> Void

    private var trimmedQuery: String {
        state.query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        Group {
            if state.hasFDA {
                searchArea
            } else {
                onboarding
            }
        }
        .frame(width: 760, height: 460)
        .background(
            VisualEffectBackground(material: .hudWindow)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        )
        .overlay(alignment: .top) {
            WindowDragArea()
                .frame(height: 18)
                .frame(maxWidth: .infinity)
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Search area

    private var searchArea: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.secondary)

                SearchFieldRepresentable(
                    state: state,
                    onSubmit: onSubmit,
                    onCancel: onCancel,
                    onMoveUp: onMoveUp,
                    onMoveDown: onMoveDown
                )
                .frame(height: 34)

                if state.isScanning {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 16, height: 16)
                } else if !state.results.isEmpty {
                    Text("\(state.results.count)")
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)
            .padding(.bottom, 16)

            Rectangle()
                .fill(Color.white.opacity(0.10))
                .frame(height: 1)

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            footer
        }
    }

    @ViewBuilder
    private var content: some View {
        if !state.results.isEmpty {
            resultsList
        } else if state.isScanning {
            scanningView
        } else if trimmedQuery.isEmpty {
            hintView
        } else {
            noResultsView
        }
    }

    private var resultsList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // At most 60 results: a plain VStack keeps every row realized so
                // scrollTo() lands on the selected row immediately (no LazyVStack
                // estimate lag while holding the arrow keys).
                VStack(spacing: 2) {
                    ForEach(Array(state.results.enumerated()), id: \.element.id) { index, result in
                        ResultRow(result: result, selected: index == state.selectedIndex)
                            .id(index)
                            .onTapGesture { onSelect(index) }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
            }
            .scrollIndicators(.never)
            .onChange(of: state.selectedIndex) { _, newValue in
                scrollInstantly(proxy, to: newValue)
            }
            .onChange(of: state.results.map(\.path)) { _, _ in
                scrollInstantly(proxy, to: state.selectedIndex)
            }
        }
    }

    /// Keeps the selected row on screen without animation: overlapping eased
    /// scroll animations made the list trail behind fast arrow-key repeats.
    private func scrollInstantly(_ proxy: ScrollViewProxy, to index: Int) {
        guard state.results.indices.contains(index) else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            proxy.scrollTo(index, anchor: .center)
        }
    }

    private var scanningView: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
            Text("Indexing \(state.progress?.volumeName ?? "…")…")
                .font(.system(size: 15, weight: .medium))
            Text("\(state.progress?.scanned ?? 0) files found so far")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Text("You can start typing: results appear as soon as indexing is ready.")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var hintView: some View {
        VStack(spacing: 10) {
            Image(systemName: "sparkle.magnifyingglass")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(.tertiary)
            Text("Type to search all your files")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
            if state.indexCount > 0 {
                Text("\(state.indexCount.formatted()) files indexed")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
            } else {
                Text("No files indexed: open settings or reindex.")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var noResultsView: some View {
        VStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.tertiary)
            Text("No files found for “\(trimmedQuery)”")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            if let progress = state.progress, !state.results.isEmpty {
                Text("Indexing… \(progress.scanned) files")
                    .foregroundStyle(.secondary)
            } else {
                Text("\(state.indexCount.formatted()) files indexed")
                    .foregroundStyle(.secondary)
            }

            Spacer()

            hint("↑↓", "navigate")
            hint("⏎", "open")
            hint("⌘⏎", "Finder")
            hint("⌘Y", "preview")
            hint("esc", "close")
        }
        .font(.system(size: 11))
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Rectangle().fill(Color.white.opacity(0.04)))
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.10)))
            Text(label).foregroundStyle(.secondary)
        }
    }

    // MARK: - Permissions onboarding

    private var onboarding: some View {
        VStack(spacing: 18) {
            Image(systemName: "externaldrive.badge.checkmark")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(Color.accentColor)

            Text("RayFind requires Full Disk Access")
                .font(.system(size: 20, weight: .semibold))

            Text("To search all files on your Mac and external volumes, grant RayFind access in:\nSystem Settings › Privacy & Security › Full Disk Access")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 12) {
                Button("Open System Settings") { onOpenSettings() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                Button("Check Again") { onRecheck() }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
            }
            .padding(.top, 6)

            Text("After enabling the switch for RayFind, click “Check Again”.")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Window drag handle

/// Invisible strip across the top edge of the panel: dragging it moves the
/// window like a regular macOS title bar. Also draws a subtle grabber pill.
final class DragHandleView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let width: CGFloat = 38
        let height: CGFloat = 4
        let rect = NSRect(
            x: (bounds.width - width) / 2,
            y: bounds.height - height - 6,
            width: width,
            height: height
        )
        NSColor.white.withAlphaComponent(0.25).setFill()
        NSBezierPath(roundedRect: rect, xRadius: height / 2, yRadius: height / 2).fill()
    }
}

struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> DragHandleView {
        DragHandleView()
    }

    func updateNSView(_ nsView: DragHandleView, context: Context) {}
}

// MARK: - Result row

struct ResultRow: View {
    let result: SearchResult
    let selected: Bool

    private var displayPath: String {
        let parent = (result.path as NSString).deletingLastPathComponent
        let home = NSHomeDirectory()
        if parent == home { return "~" }
        if parent.hasPrefix(home + "/") { return "~" + parent.dropFirst(home.count) }
        return parent
    }

    private var detail: String {
        if result.isDirectory { return "Folder" }
        let size = ByteCountFormatter.string(fromByteCount: result.size, countStyle: .file)
        return result.ext.isEmpty ? size : "\(result.ext.uppercased()) · \(size)"
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: result.isDirectory ? "folder.fill" : "doc.fill")
                .font(.system(size: 16))
                .foregroundStyle(result.isDirectory ? Color.accentColor : Color(white: 0.65))
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text(result.name)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(displayPath)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 12)

            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.45) : Color.clear)
        )
        .contentShape(Rectangle())
    }
}

// MARK: - Search field

struct SearchFieldRepresentable: NSViewRepresentable {
    @ObservedObject var state: AppState
    let onSubmit: () -> Void
    let onCancel: () -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 24, weight: .regular)
        field.textColor = .white
        field.placeholderAttributedString = NSAttributedString(
            string: "Search files anywhere…",
            attributes: [
                .font: NSFont.systemFont(ofSize: 24, weight: .regular),
                .foregroundColor: NSColor.white.withAlphaComponent(0.35)
            ]
        )
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.cell?.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.delegate = context.coordinator
        state.searchField = field
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self

        if field.stringValue != state.query {
            field.stringValue = state.query
        }

        if context.coordinator.lastFocusToken != state.focusToken {
            context.coordinator.lastFocusToken = state.focusToken
            let state = self.state
            DispatchQueue.main.async {
                state.focusSearchField(selectAll: true)
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SearchFieldRepresentable
        var lastFocusToken = -1

        init(_ parent: SearchFieldRepresentable) {
            self.parent = parent
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            parent.state.setQuery(field.stringValue)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            switch commandSelector {
            case #selector(NSResponder.moveUp(_:)):
                parent.onMoveUp()
                return true
            case #selector(NSResponder.moveDown(_:)):
                parent.onMoveDown()
                return true
            case #selector(NSResponder.insertNewline(_:)):
                parent.onSubmit()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onCancel()
                return true
            default:
                return false
            }
        }
    }
}
