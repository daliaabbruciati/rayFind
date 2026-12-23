import SwiftUI
import AppKit

struct SettingsView: View {
    @ObservedObject var settings: Settings
    @ObservedObject var state: AppState
    let onReindex: () -> Void
    let onOpenPreferences: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            section("Indexing") {
                Text("RayFind indexes Downloads, Documents, Desktop, the Applications folders (/Applications, /System/Applications and ~/Applications) and mounted external volumes. Applications are indexed as single entries: their internal contents are never read.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Toggle("Index external volumes (USB sticks, external disks)", isOn: $settings.indexExternalVolumes)
                    .toggleStyle(.checkbox)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Excluded folder names")
                        .font(.system(size: 12, weight: .medium))
                    TextField("", text: $settings.exclusionText)
                        .textFieldStyle(.roundedBorder)
                    Text("Comma-separated. Changes take effect after “Reindex everything”.\nHidden files and folders, internal app data (all of ~/Library except iCloud Drive and cloud-synced folders) and the contents of .app bundles are always excluded.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            section("Permissions") {
                HStack(spacing: 10) {
                    Image(systemName: state.hasFDA ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(state.hasFDA ? Color.green : Color.orange)
                    Text(state.hasFDA ? "Full Disk Access granted" : "Full Disk Access missing")
                    Spacer()
                    Button("Open Settings…") { onOpenPreferences() }
                }
            }

            section("Index") {
                HStack {
                    Text("\(state.indexCount.formatted()) files indexed")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Reindex everything") { onReindex() }
                }
                if let progress = state.progress {
                    Text("Scanning: \(progress.volumeName) — \(progress.scanned) files")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(22)
        .frame(width: 500, height: 420)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 10) {
                content()
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
        }
    }
}

final class SettingsWindowController: NSWindowController {
    init(state: AppState, settings: Settings, onReindex: @escaping () -> Void) {
        let view = SettingsView(
            settings: settings,
            state: state,
            onReindex: onReindex,
            onOpenPreferences: { Permissions.openFullDiskAccessSettings() }
        )
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: hosting)
        window.title = "RayFind — Settings"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.makeKeyAndOrderFront(nil)
    }
}
