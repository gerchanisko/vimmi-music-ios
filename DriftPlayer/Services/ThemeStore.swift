import SwiftUI

/// One colour theme: the signal colour and the dark grounds under it.
struct Palette: Identifiable, Equatable {
    let id: String
    let name: String
    let accent: Color
    let accentDeep: Color
    let accentDark: Color
    let onAccent: Color
    let background: Color
    let surface: Color
    let elevated: Color

    init(_ id: String, _ name: String, accent: UInt32, deep: UInt32, dark: UInt32,
         background: UInt32, surface: UInt32, elevated: UInt32, onAccent: Color = .white) {
        self.id = id
        self.name = name
        self.accent = Color(hex: accent)
        self.accentDeep = Color(hex: deep)
        self.accentDark = Color(hex: dark)
        self.onAccent = onAccent
        self.background = Color(hex: background)
        self.surface = Color(hex: surface)
        self.elevated = Color(hex: elevated)
    }

    static let all: [Palette] = [
        Palette("plakat", "Plakát", accent: 0xFF3B2A, deep: 0xE8200F, dark: 0x730A05,
                background: 0x0A0A0A, surface: 0x121212, elevated: 0x1C1C1C),
        Palette("pulnoc", "Půlnoc", accent: 0x4D8DFF, deep: 0x2563EB, dark: 0x0B2A6B,
                background: 0x060912, surface: 0x0C1220, elevated: 0x151D30),
        Palette("mech", "Mech", accent: 0x2FD67A, deep: 0x16A34A, dark: 0x0A4A24,
                background: 0x050D08, surface: 0x0B1610, elevated: 0x14231A, onAccent: .black),
        Palette("safran", "Šafrán", accent: 0xFFB020, deep: 0xE88A00, dark: 0x6B3D00,
                background: 0x0D0A04, surface: 0x17120A, elevated: 0x221B10, onAccent: .black),
        Palette("ruze", "Růže", accent: 0xFF4F8B, deep: 0xE11D63, dark: 0x6B0A2C,
                background: 0x10060A, surface: 0x1A0C12, elevated: 0x26141C),
        Palette("led", "Led", accent: 0x22D3EE, deep: 0x0891B2, dark: 0x064E5F,
                background: 0x040D10, surface: 0x09171B, elevated: 0x112328, onAccent: .black),
        Palette("mono", "Mono", accent: 0xF2F2F2, deep: 0xA3A3A3, dark: 0x3A3A3A,
                background: 0x000000, surface: 0x101010, elevated: 0x1A1A1A, onAccent: .black),
    ]

    static let key = "theme"

    static var saved: Palette {
        let id = UserDefaults.standard.string(forKey: key)
        return all.first { $0.id == id } ?? all[0]
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255,
                  green: Double(hex >> 8 & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

/// The picked palette, saved on the phone.
@MainActor
final class ThemeStore: ObservableObject {
    @Published private(set) var palette = Theme.current

    func pick(_ p: Palette) {
        guard p != palette else { return }
        Theme.current = p
        UserDefaults.standard.set(p.id, forKey: Palette.key)
        withAnimation(.easeInOut(duration: 0.35)) { palette = p }
    }
}

/// Swatches for Settings: tap one and the whole app repaints.
struct ThemePicker: View {
    @EnvironmentObject private var theme: ThemeStore

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 12)], spacing: 14) {
            ForEach(Palette.all) { p in
                let picked = p == theme.palette
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    theme.pick(p)
                } label: {
                    VStack(spacing: 8) {
                        ZStack(alignment: .bottomTrailing) {
                            Rectangle().fill(p.background)
                            Rectangle().fill(p.accent)
                                .frame(width: 30, height: 30)
                                .offset(x: -8, y: -8)
                            Rectangle().fill(p.accentDark)
                                .frame(width: 14, height: 14)
                                .offset(x: -42, y: -8)
                        }
                        .frame(height: 64)
                        .overlay(Rectangle().stroke(picked ? p.accent : .white.opacity(0.15), lineWidth: picked ? 3 : 1))
                        .background(Rectangle().fill(p.accent).offset(x: picked ? 5 : 0, y: picked ? 5 : 0))
                        .scaleEffect(picked ? 1 : 0.94)
                        Text(p.name)
                            .font(.caption.weight(picked ? .heavy : .medium))
                            .foregroundStyle(picked ? .white : Theme.secondaryText)
                    }
                    .animation(.spring(duration: 0.35, bounce: 0.4), value: picked)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Motiv \(p.name)")
                .accessibilityAddTraits(picked ? .isSelected : [])
            }
        }
        .padding(.vertical, 8)
    }
}
