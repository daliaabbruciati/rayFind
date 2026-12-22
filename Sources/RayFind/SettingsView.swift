import SwiftUI
import AppKit

struct SettingsView: View {
    @ObservedObject var settings: Settings
    @ObservedObject var state: AppState
    let onReindex: () -> Void
    let onOpenPreferences: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            section("Indicizzazione") {
                Text("RayFind indicizza Download, Documenti, Desktop, le cartelle Applicazioni (/Applications, /System/Applications e ~/Applications) e i volumi esterni collegati. Le applicazioni sono voci singole: il loro contenuto interno non viene mai letto.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Toggle("Indicizza i volumi esterni (pennette, dischi USB)", isOn: $settings.indexExternalVolumes)
                    .toggleStyle(.checkbox)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Nomi di cartelle esclusi")
                        .font(.system(size: 12, weight: .medium))
                    TextField("", text: $settings.exclusionText)
                        .textFieldStyle(.roundedBorder)
                    Text("Separati da virgola. Le modifiche hanno effetto dopo «Reindicizza tutto».\nSono sempre esclusi i file e le cartelle nascosti, i dati interni delle app (tutta ~/Library tranne iCloud Drive e le cartelle cloud sincronizzate) e il contenuto dei bundle .app.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            section("Permessi") {
                HStack(spacing: 10) {
                    Image(systemName: state.hasFDA ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(state.hasFDA ? Color.green : Color.orange)
                    Text(state.hasFDA ? "Accesso completo al disco concesso" : "Accesso completo al disco mancante")
                    Spacer()
                    Button("Apri Impostazioni…") { onOpenPreferences() }
                }
            }

            section("Indice") {
                HStack {
                    Text("\(state.indexCount.formatted()) file indicizzati")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Reindicizza tutto") { onReindex() }
                }
                if let progress = state.progress {
                    Text("Scansione in corso: \(progress.volumeName) — \(progress.scanned) file")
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
        window.title = "RayFind — Impostazioni"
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
