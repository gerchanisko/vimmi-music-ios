import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var api: APIClient
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var updates: UpdateChecker
    @Environment(\.dismiss) private var dismiss

    @State private var importing = false
    @State private var exportURL: URL?
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                Button("Importovat playlists.json z driftu") { importing = true }
                if let exportURL {
                    ShareLink("Exportovat playlists.json", item: exportURL)
                }
                if let message {
                    Text(message).font(.footnote).foregroundStyle(Theme.secondaryText)
                }
            } header: {
                Text("Knihovna")
            } footer: {
                Text("Playlisty a oblíbené skladby jsou uložené v tomhle telefonu. Playlisty z driftu v počítači přeneseš importem souboru ~/.config/drift/playlists.json; skladby, které už tu máš, zůstanou.")
            }

            Section("O aplikaci") {
                LabeledContent("Verze", value: UpdateChecker.version)
                if updates.release != nil {
                    UpdateBanner().listRowInsets(EdgeInsets())
                } else {
                    Button(updates.checking ? "Hledá se…" : "Zkontrolovat aktualizace") {
                        Task { await updates.check() }
                    }
                    .disabled(updates.checking)
                    if let text = updates.message {
                        Text(text).font(.footnote).foregroundStyle(Theme.secondaryText)
                    }
                }
                Text("Hudba jde přímo z YouTube Music. Postaveno na driftu (GPL-3.0).")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .navigationTitle("Nastavení")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Zavřít") { dismiss() } }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            Task { await importFile(result) }
        }
        .task { writeExport() }
    }

    private func importFile(_ result: Result<URL, Error>) async {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let changed = try api.library.importData(Data(contentsOf: url))
            message = "Importováno playlistů: \(changed)"
            await library.refresh()
            writeExport()
        } catch {
            message = error.localizedDescription
        }
    }

    /// A fresh copy in the temp folder for the share sheet.
    private func writeExport() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("playlists.json")
        do {
            try api.library.exportData().write(to: url, options: .atomic)
            exportURL = url
        } catch {
            exportURL = nil
        }
    }
}
