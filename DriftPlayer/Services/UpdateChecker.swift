import SwiftUI
import UIKit

/// Asks the Vimmi Music website whether a newer version is out. iOS doesn't let
/// a sideloaded app replace itself, so the install happens in SideStore (which
/// reads `source` below) or over a cable with `xtool dev`.
@MainActor
final class UpdateChecker: ObservableObject {
    struct Release: Decodable {
        let version: String
        let notes: String?
    }

    private struct Feed: Decodable { let ios: Release }

    static let site = "https://gerchanisko.github.io/vimmi-music/"
    static let source = site + "apps.json"

    /// Set only when the website has a newer version than this one.
    @Published private(set) var release: Release?
    @Published private(set) var checking = false
    @Published private(set) var message: String?
    private var lastCheck: Date?

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// xtool signs with an `XTL-<team>.` prefix; those copies are updated from the computer.
    static var installedByCable: Bool { Bundle.main.bundleIdentifier?.hasPrefix("XTL-") == true }

    /// When the app comes to the front, at most every six hours; stays silent on errors.
    func checkQuietly() async {
        if let lastCheck, Date().timeIntervalSince(lastCheck) < 6 * 3600 { return }
        await check(quiet: true)
    }

    func check(quiet: Bool = false) async {
        guard !checking else { return }
        checking = true
        message = nil
        defer { checking = false }
        do {
            var request = URLRequest(url: URL(string: Self.site + "version.json")!)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let latest = try JSONDecoder().decode(Feed.self, from: data).ios
            lastCheck = Date()
            let newer = latest.version.compare(Self.version, options: .numeric) == .orderedDescending
            release = newer ? latest : nil
            if !newer, !quiet { message = "Máš nejnovější verzi." }
        } catch {
            if !quiet { message = "Nepodařilo se to zjistit. Zkontroluj připojení." }
        }
    }

    /// Adds our source to SideStore (or shows it, if it is there already).
    /// Without SideStore it opens the website instead.
    func openSideStore() {
        var link = URLComponents(string: "sidestore://source")!
        link.queryItems = [URLQueryItem(name: "url", value: Self.source)]
        UIApplication.shared.open(link.url!) { opened in
            if !opened { UIApplication.shared.open(URL(string: Self.site + "#instalace")!) }
        }
    }
}

/// Red strip about a new version; nothing when the app is up to date.
struct UpdateBanner: View {
    @EnvironmentObject private var updates: UpdateChecker

    var body: some View {
        if let release = updates.release {
            VStack(alignment: .leading, spacing: 6) {
                Text("NOVÁ VERZE \(release.version)")
                    .font(Theme.display(18, relativeTo: .headline))
                if let notes = release.notes, !notes.isEmpty {
                    Text(notes).font(.footnote)
                }
                if UpdateChecker.installedByCable {
                    Text("Tuhle appku máš nahranou kabelem, novou verzi nahraješ zase z počítače. Playlisty zůstanou.")
                        .font(.footnote)
                } else {
                    Text("Nainstaluješ ji v SideStore tlačítkem Update. Playlisty zůstanou.")
                        .font(.footnote)
                    Button { updates.openSideStore() } label: {
                        Text("Otevřít SideStore")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .frame(minHeight: 44)
                            .background(Theme.background)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
            }
            .foregroundStyle(Theme.background)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.accent)
        }
    }
}
