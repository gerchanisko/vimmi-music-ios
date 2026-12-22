import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var api: APIClient
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var updates: UpdateChecker
    @EnvironmentObject private var stats: ListeningStats
    @EnvironmentObject private var theme: ThemeStore
    @Environment(\.dismiss) private var dismiss

    @State private var importing = false
    @State private var exportURL: URL?
    @State private var message: String?
    /// Tvůj rok over Settings; set here, not in a Form row, or SwiftUI
    /// may drop the cover when it rebuilds the row.
    @State private var recapCover: RecapCover?
    @State private var confirmClear = false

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

            Section {
                ThemePicker()
            } header: {
                Text("Vzhled")
            } footer: {
                Text("Barva celé appky. Klepni a hned se přebarví.")
            }

            Section {
                let year = ListeningStats.recapYear
                if let recap = stats.recap(year) {
                    LabeledContent("Poslech v roce \(String(year))", value: minuteCount(recap.minutes))
                    LabeledContent("Přehrání", value: recap.plays.formatted())
                }
                if ListeningStats.recapSeason {
                    Button("Tvůj rok \(String(year))") { recapCover = RecapCover(demo: nil) }
                }
                Button("Smazat statistiky", role: .destructive) { confirmClear = true }
                    .disabled(stats.years.isEmpty)
            } header: {
                Text("Statistiky poslechu")
            } footer: {
                Text("Vimmi si pamatuje, co a kdy posloucháš, a v prosinci ti z toho poskládá Tvůj rok (k vidění od 1. prosince do 15. ledna). Ukládá se jen v tomhle telefonu, nikam se neposílá.")
            }

            AdminSection { recapCover = RecapCover(demo: $0) }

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
        .fullScreenCover(item: $recapCover) { cover in
            RecapView(year: ListeningStats.recapYear, demo: cover.demo)
        }
        .confirmationDialog("Smazat všechny statistiky poslechu?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Smazat statistiky", role: .destructive) { stats.clear() }
        } message: {
            Text("Tvůj rok pak začne od nuly. Playlisty zůstanou.")
        }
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
