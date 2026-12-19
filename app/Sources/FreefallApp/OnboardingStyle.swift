import AppKit
import FreefallClient
import FreefallCore
import SwiftUI

/// Onboarding look: big type, few colours, every text pair at least WCAG AA
/// (4.5:1) in light and dark. The colours are hex pairs so the contrast test
/// can check the exact values drawn.
enum SetupTheme {
    struct Pair: Equatable { let light: UInt32, dark: UInt32 }

    // Text and surfaces
    static let inkHex = Pair(light: 0x182139, dark: 0xF3F6FF)
    static let ink2Hex = Pair(light: 0x485977, dark: 0xB7C5E0)
    static let surfaceHex = Pair(light: 0xFFFFFF, dark: 0x101729)
    static let cardHex = Pair(light: 0xF5F8FF, dark: 0x161E31)
    static let cardOnHex = Pair(light: 0xEAF1FF, dark: 0x223254)
    /// Buttons and the selected border. White text on it passes AA in both modes.
    static let actionHex = Pair(light: 0x2253E5, dark: 0x3F60E5)
    static let actionTextHex = Pair(light: 0xFFFFFF, dark: 0xFFFFFF)
    /// Accent text (links, "Selected"): on surface and card.
    static let accentTextHex = Pair(light: 0x153EC6, dark: 0x99BBFF)
    /// Granted.
    static let okHex = Pair(light: 0x00745F, dark: 0x4ADFC6)
    static let lineHex = Pair(light: 0xDCE4F2, dark: 0x324360)
    /// Hero text on the sky band.
    static let heroInkHex = Pair(light: 0x182139, dark: 0xF3F6FF)

    static func color(_ p: Pair) -> Color {
        Color(nsColor: NSColor(name: nil) { app in
            let dark = app.bestMatch(from: [.darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua]) != nil
            return NSColor(hex: dark ? p.dark : p.light)
        })
    }

    static let ink = color(inkHex)
    static let ink2 = color(ink2Hex)
    static let surface = color(surfaceHex)
    static let card = color(cardHex)
    static let cardOn = color(cardOnHex)
    static let action = color(actionHex)
    static let actionText = color(actionTextHex)
    static let accentText = color(accentTextHex)
    static let ok = color(okHex)
    static let line = color(lineHex)
    static let heroInk = color(heroInkHex)

    /// Text drawn on a background; the contrast test walks this list.
    static let textPairs: [(name: String, text: Pair, on: Pair)] = [
        ("ink on surface", inkHex, surfaceHex), ("ink2 on surface", ink2Hex, surfaceHex),
        ("ink on card", inkHex, cardHex), ("ink2 on card", ink2Hex, cardHex),
        ("ink on selected card", inkHex, cardOnHex), ("ink2 on selected card", ink2Hex, cardOnHex),
        ("accent on surface", accentTextHex, surfaceHex), ("accent on card", accentTextHex, cardHex),
        ("accent on selected card", accentTextHex, cardOnHex),
        ("ok on card", okHex, cardHex), ("ok on surface", okHex, surfaceHex),
        ("button text", actionTextHex, actionHex),
    ]

    /// The sky band: day in light mode, dusk in dark mode. Hero text sits on
    /// its lightest (light) or darkest (dark) stop; both are checked.
    static let skyLight: [UInt32] = [0xF3F8FF, 0xE4EFFF, 0xE3ECFF, 0xF3F4FF]
    static let skyDark: [UInt32] = [0x16243D, 0x1B2E53, 0x1C2C52, 0x121A31]

    static func sky(_ scheme: ColorScheme) -> LinearGradient {
        LinearGradient(colors: (scheme == .dark ? skyDark : skyLight).map { Color(nsColor: NSColor(hex: $0)) },
                       startPoint: .top, endPoint: .bottom)
    }

    // MARK: - WCAG

    static func luminance(_ hex: UInt32) -> Double {
        func ch(_ v: UInt32) -> Double {
            let c = Double(v) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * ch((hex >> 16) & 0xFF) + 0.7152 * ch((hex >> 8) & 0xFF) + 0.0722 * ch(hex & 0xFF)
    }

    static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

// MARK: - VoiceOver

/// What the onboarding views gave VoiceOver while rendering. Tests turn it on,
/// render each screen and check that every control has a label and a hint.
@MainActor
enum OBAccessibilityLog {
    struct Entry: Equatable { let label: String; let hint: String?; let control: Bool }
    static var recording = false
    static var entries: [Entry] = []
}

extension View {
    /// A control: label and hint for VoiceOver (and the onboarding accessibility test).
    @MainActor
    func obControl(_ label: String, hint: String, value: String? = nil) -> some View {
        if OBAccessibilityLog.recording { OBAccessibilityLog.entries.append(.init(label: label, hint: hint, control: true)) }
        return accessibilityLabel(label).accessibilityHint(hint).accessibilityValue(value ?? "")
    }

    /// Something VoiceOver reads that is not a control (a heading, a status).
    @MainActor
    func obLabel(_ label: String) -> some View {
        if OBAccessibilityLog.recording { OBAccessibilityLog.entries.append(.init(label: label, hint: nil, control: false)) }
        return accessibilityLabel(label)
    }
}

// MARK: - Buttons

struct SetupPrimaryButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SeedPrimaryButton(large: true).makeBody(configuration: configuration)
    }
}

struct SetupSecondaryButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SeedSecondaryButton().makeBody(configuration: configuration)
    }
}

struct SetupTextButton: ButtonStyle {
    var accent = false
    func makeBody(configuration: Configuration) -> some View {
        SeedActionLink(color: accent ? P.accent : P.ink2).makeBody(configuration: configuration)
            .padding(.vertical, 7).contentShape(Rectangle())
    }
}

struct SetupChoice: View {
    let icon: String
    let title: String
    let line: String
    var footnote: String?
    let selected: Bool
    var enabled = true
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 13) {
                SeedMark(size: 30).padding(6).background(P.surface, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 15,weight:.semibold)).foregroundStyle(P.ink)
                    Text(line).font(T.callout).foregroundStyle(P.ink2).fixedSize(horizontal:false,vertical:true)
                    if let footnote { Text(footnote).font(T.caption).foregroundStyle(P.ink2) }
                }
                Spacer(minLength: 4)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 19)).foregroundStyle(selected ? P.accent : P.ink3)
            }
            .padding(14)
            .background(selected ? P.tint : P.surfaceSunken, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(selected ? P.accent : P.hairline, lineWidth: selected ? 1.35 : 0.8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!enabled)
        .accessibilityElement(children: .ignore)
        .obControl(title, hint: line, value: selected ? tr("已选择", "Selected") : tr("未选择", "Not selected"))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

struct SetupSegments<V: Hashable>: View {
    let label: String
    let options: [(value: V, title: String)]
    @Binding var selection: V
    var enabled = true

    var body: some View {
        let columns = min(4, max(1, options.count))
        let count = (options.count + columns - 1) / columns
        VStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(0..<columns, id: \.self) { col in
                        let i = row * columns + col
                        if i < options.count { choice(options[i]) }
                        else { Color.clear.frame(maxWidth: .infinity, minHeight: 30) }
                    }
                }
            }
        }.disabled(!enabled).opacity(enabled ? 1 : 0.5)
    }

    func choice(_ item: (value: V, title: String)) -> some View {
        let on = item.value == selection
        return Button { selection = item.value } label: {
            HStack(spacing: 4) {
                if on && options.count <= 3 { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)) }
                Text(item.title).font(.system(size: 12.5, weight: on ? .semibold : .regular))
                    .lineLimit(2).minimumScaleFactor(0.88)
            }
            .foregroundStyle(on ? P.accent : P.ink)
            .padding(.horizontal, 5).frame(maxWidth: .infinity, minHeight: 32)
            .background(on ? P.tint : P.surface, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(on ? P.accent : P.hairline, lineWidth: on ? 1.2 : 0.8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .obControl("\(label): \(item.title)", hint: tr("将\(label)设为\(item.title)", "Choose \(item.title) for \(label.lowercased())"),
                   value: on ? tr("已选择","Selected") : tr("未选择","Not selected"))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

struct SetupSwitch: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool
    var hint: String
    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(T.headline).foregroundStyle(P.ink)
                if let detail { Text(detail).font(T.callout).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .toggleStyle(SeedSwitch())
        .obControl(title, hint: hint, value: isOn ? tr("开","On") : tr("关","Off"))
    }
}

struct SetupStatus: View {
    let on: Bool
    var onText = tr("已开启","On")
    var offText = tr("未开启","Off")
    var body: some View {
        StatusTag(text: on ? onText : offText, color: on ? P.success : P.ink2,
                  symbol: on ? "checkmark" : "circle")
    }
}
