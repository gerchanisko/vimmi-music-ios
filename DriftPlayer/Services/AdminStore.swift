import CryptoKit
import SwiftUI

/// "Admin a experimenty" in Settings, unlocked by a password. Only a hash of
/// the password is in the code (the sources are public), never the password.
@MainActor
final class AdminStore: ObservableObject {
    private static let hash = "d2b8906c97328340b035505fc5da42942d1024e7696c9b22d9b8de10e7f087e7"
    private static let unlockedKey = "adminUnlocked"
    private static let bannerKey = "adminRecapBanner"

    @Published private(set) var unlocked = UserDefaults.standard.bool(forKey: unlockedKey)
    /// Show the Tvůj rok banner on Home outside December too.
    @Published var bannerAlways = UserDefaults.standard.bool(forKey: bannerKey) {
        didSet { UserDefaults.standard.set(bannerAlways, forKey: Self.bannerKey) }
    }

    func unlock(_ password: String) -> Bool {
        let digest = SHA256.hash(data: Data(("vimmi-admin:" + password).utf8))
        guard digest.map({ String(format: "%02x", $0) }).joined() == Self.hash else { return false }
        unlocked = true
        UserDefaults.standard.set(true, forKey: Self.unlockedKey)
        return true
    }

    func lock() {
        unlocked = false
        bannerAlways = false
        UserDefaults.standard.set(false, forKey: Self.unlockedKey)
    }
}

/// The Settings section: a password field, then the experiments.
struct AdminSection: View {
    @EnvironmentObject private var admin: AdminStore
    @EnvironmentObject private var stats: ListeningStats
    @EnvironmentObject private var recents: RecentsStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var api: APIClient

    @State private var password = ""
    @State private var wrong = false
    @State private var recap: RecapSheet?
    @State private var statsURL: URL?
    @State private var note: String?

    private struct RecapSheet: Identifiable {
        let id = UUID()
        let demo: Recap?
    }

    var body: some View {
        Section {
            if admin.unlocked {
                Button("Tvůj rok \(String(ListeningStats.recapYear)) kdykoli") { recap = RecapSheet(demo: nil) }
                Button("Tvůj rok s ukázkovými daty") { Task { await openDemo() } }
                Toggle("Pruh Tvůj rok na Domů celý rok", isOn: $admin.bannerAlways)
                if let statsURL {
                    ShareLink("Exportovat stats.json", item: statsURL)
                }
                if let note {
                    Text(note).font(.footnote).foregroundStyle(Theme.secondaryText)
                }
                Button("Zamknout admin", role: .destructive) { admin.lock() }
            } else {
                SecureField("Heslo", text: $password)
                    .textContentType(.password)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit(tryUnlock)
                Button("Odemknout", action: tryUnlock)
                    .disabled(password.isEmpty)
                if wrong {
                    Text("Špatné heslo.").font(.footnote).foregroundStyle(Theme.accent)
                }
            }
        } header: {
            Text("Admin a experimenty")
        } footer: {
            Text(admin.unlocked
                 ? "Ukázková data jsou jen pro náhled, do statistik se neuloží."
                 : "Věci, které se teprve zkoušejí. Potřebuješ heslo.")
        }
        .task(id: admin.unlocked) { writeStats() }
        .fullScreenCover(item: $recap) { sheet in
            RecapView(year: ListeningStats.recapYear, demo: sheet.demo)
        }
    }

    private func tryUnlock() {
        withAnimation(.spring(duration: 0.3)) {
            wrong = !admin.unlock(password)
        }
        if !wrong {
            password = ""
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } else {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    /// Made-up numbers on songs from this phone, to try the screens out.
    private func openDemo() async {
        var tracks = recents.tracks
        if tracks.count < 5, let liked = try? await api.playlist(likedSongsName) {
            tracks += liked.tracks.filter { t in !tracks.contains { $0.id == t.id } }
        }
        guard let demo = ListeningStats.demo(from: tracks, year: ListeningStats.recapYear) else {
            note = "Na ukázku potřebuju aspoň jednu skladbu v Naposledy hraných nebo v Oblíbených."
            return
        }
        note = nil
        recap = RecapSheet(demo: demo)
    }

    private func writeStats() {
        guard admin.unlocked else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("stats.json")
        statsURL = (try? stats.exportData().write(to: url, options: .atomic)) != nil ? url : nil
    }
}
