import AppKit
import FreefallClient
import FreefallCore
import SwiftUI

/// Resolve the same shared colors the views draw for contrast checks.
@MainActor
enum SetupTheme {
    struct Pair: Equatable {
        let light: UInt32
        let dark: UInt32

        init(_ color: Color) {
            func hex(_ scheme: ColorScheme) -> UInt32 {
                var environment = EnvironmentValues()
                environment.colorScheme = scheme
                let rgb = color.resolve(in: environment)
                func byte(_ value: Float) -> UInt32 {
                    UInt32((min(1, max(0, value)) * 255).rounded())
                }
                return byte(rgb.red) << 16 | byte(rgb.green) << 8 | byte(rgb.blue)
            }
            light = hex(.light)
            dark = hex(.dark)
        }
    }

    static let inkHex = Pair(P.ink)
    static let ink2Hex = Pair(P.ink2)
    static let surfaceHex = Pair(P.surface)
    static let cardHex = Pair(P.surfaceSunken)
    static let cardOnHex = Pair(P.tint)
    static let action = Color(.sRGB, red: 0, green: 121.0 / 255, blue: 148.0 / 255)
    static let actionHex = Pair(action)
    static let actionTextHex = Pair(.white)
    static let accentTextHex = Pair(P.accent)
    static let okHex = Pair(P.success)
    static let heroInkHex = inkHex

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

    // Flat index background, also checked by the existing contrast tests.
    static let skyLight = [cardHex.light]
    static let skyDark = [cardHex.dark]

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

struct SetupTextButton: ButtonStyle {
    var accent = false
    func makeBody(configuration: Configuration) -> some View {
        SeedActionLink(color: accent ? P.accent : P.ink2).makeBody(configuration: configuration)
            .padding(.vertical, 7).contentShape(Rectangle())
    }
}

struct SetupPrimaryButton: ButtonStyle {
    var large = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: large ? 14 : 13, weight: .semibold))
            .padding(.horizontal, large ? 20 : 14).frame(minHeight: large ? 40 : 34)
            .foregroundStyle(.white)
            .background(SetupTheme.action, in: RoundedRectangle(cornerRadius: large ? 10 : 8))
            .brightness(configuration.isPressed ? -0.1 : 0)
            .opacity(enabled ? 1 : 0.46)
            .contentShape(Rectangle())
    }
}

struct SetupChoice: View {
    let title: String
    let line: String
    let selected: Bool
    var enabled = true
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {

                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 15,weight:.semibold)).foregroundStyle(P.ink)
                    Text(line).font(T.callout).foregroundStyle(P.ink2).fixedSize(horizontal:false,vertical:true)
                }
                Spacer(minLength: 4)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 19)).foregroundStyle(selected ? P.accent : P.ink3)
            }
            .padding(12)
            .background(selected ? P.tint : P.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? P.accent : P.hairline, lineWidth: 1))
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
            .background(on ? P.tint : P.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? P.accent : P.hairline, lineWidth: on ? 1.2 : 0.8))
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
