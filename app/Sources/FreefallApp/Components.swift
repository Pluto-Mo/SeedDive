import FreefallClient
import FreefallCore
import SwiftUI

typealias P = Theme.Palette
typealias T = Theme.Typography

struct SeedKeycap: View {
    let text: String
    var lit = false
    var small = false
    var body: some View {
        Text(text)
            .font(.system(size: small ? 10 : 11.5, weight: .medium, design: .monospaced))
            .foregroundStyle(lit ? P.accent : P.ink2)
            .padding(.horizontal, small ? 5 : 7)
            .frame(minHeight: small ? 18 : 22)
            .background(lit ? P.tint : P.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.keycap))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.keycap)
                .stroke(lit ? P.accent : P.hairlineStrong, lineWidth: 0.8))
            .shadow(color: P.shadow, radius: 0.4, y: 1)
            .fixedSize()
    }
}

extension InputMode {
    var title: String {
        switch self {
        case .dryRun: return tr("预演", "Dry run")
        case .background: return tr("后台", "Background")
        case .drive: return tr("前台", "Drive")
        case .guide: return tr("指导", "Guide")
        }
    }
    var note: String {
        switch self {
        case .dryRun: return tr("先看模拟步骤，不会实际点击或输入。", "Preview the steps without sending input.")
        case .background: return tr("在共享应用内操作，鼠标留给你。", "Acts in the shared app without moving your pointer.")
        case .drive: return tr("使用实际键鼠，你可以随时移动鼠标接管。", "Uses real input. Move the pointer to take over.")
        case .guide: return tr("只做说明和标注，点击由你完成。", "Shows where to go. You do the clicking.")
        }
    }
    var icon: String {
        switch self {
        case .dryRun: return "play.rectangle"
        case .background: return "square.on.square"
        case .drive: return "cursorarrow"
        case .guide: return "scope"
        }
    }
}

/// The same four modes appear on the floating command strip, popover and Settings.
struct ModeRail: View {
    @Binding var mode: InputMode
    var driveAllowed: Bool
    var lockedAction: (() -> Void)? = nil
    var compact = false
    @ViewState private var hovered: InputMode?

    var body: some View {
        HStack(spacing: 3) {
            ForEach(InputMode.allCases, id: \.self) { m in
                let locked = m == .drive && !driveAllowed
                let active = mode == m && !locked
                Button {
                    if locked { lockedAction?() }
                    else if mode != m { mode = m }
                } label: {
                    HStack(spacing: compact ? 4 : 6) {
                        if SeedLanguage.chinese || !compact || locked {
                            Image(systemName: locked ? "lock" : m.icon)
                                .font(.system(size: compact ? 11 : 12, weight: .medium))
                        }
                        Text(m.title).font(.system(size: compact ? 11.5 : 12.5, weight: active ? .semibold : .medium))
                            .lineLimit(1).minimumScaleFactor(0.82)
                    }
                    .frame(maxWidth: .infinity, minHeight: compact ? 28 : 32)
                    .foregroundStyle(active ? P.accent : locked ? P.ink3 : P.ink2)
                    .background {
                        let shape = RoundedRectangle(cornerRadius: Theme.Radius.segment, style: .continuous)
                        if active {
                            shape.fill(P.surface).shadow(color: P.shadow, radius: 2.5, y: 1)
                            shape.stroke(P.accent.opacity(0.20), lineWidth: 0.8)
                        } else if hovered == m { shape.fill(P.surface.opacity(0.62)) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(locked && lockedAction == nil)
                .onHover { hovered = $0 ? m : nil }
                .help(locked ? tr("请先在安全设置中允许前台控制", "Enable Drive in Safety settings first") : m.note)
                .accessibilityLabel(locked ? tr("前台已锁定", "Drive is locked") : m.title)
                .accessibilityHint(m.note)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(3)
        .background(P.quiet, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .animation(Theme.Motion.snappy, value: mode)
    }
}

struct ActionGlyph: View {
    let status: Step.Status
    var time: Double = 0
    var icon: String {
        switch status {
        case .done: return "checkmark"
        case .active: return "ellipsis"
        case .waiting: return "pause.fill"
        case .todo: return "clock"
        case .failed: return "xmark"
        }
    }
    var hue: Color {
        switch status {
        case .done: return P.success
        case .active: return P.accent
        case .waiting: return P.hold
        case .todo: return P.ink3
        case .failed: return P.danger
        }
    }
    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(hue)
            .frame(width: 18, height: 18)
            .background(hue.opacity(0.11), in: RoundedRectangle(cornerRadius: 6))
            .opacity(status == .active && !Theme.Motion.reduce ? 0.8 + 0.2 * cos(time * 4) : 1)
            .accessibilityHidden(true)
    }
}

struct SectionTitle: View {
    let text: String
    var trailing: AnyView? = nil
    var body: some View {
        HStack {
            Text(text).font(T.headline).foregroundStyle(P.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            trailing
        }
    }
}

struct SeedPrimaryButton: ButtonStyle {
    var large = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: large ? 14 : 13, weight: .semibold))
            .padding(.horizontal, large ? 20 : 14).frame(minHeight: large ? 40 : 34)
            .foregroundStyle(Color.white)
            .background(P.primaryFill, in: RoundedRectangle(cornerRadius: large ? 11 : 9, style: .continuous))
            .brightness(configuration.isPressed ? -0.1 : 0)
            .shadow(color: P.brand.opacity(enabled && !configuration.isPressed ? 0.20 : 0), radius: 5, y: 2)
            .opacity(enabled ? 1 : 0.46)
            .contentShape(Rectangle())
    }
}

struct SeedSecondaryButton: ButtonStyle {
    var large = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: large ? 11 : 9, style: .continuous)
        configuration.label.font(.system(size: large ? 14 : 12.5, weight: .medium))
            .padding(.horizontal, large ? 18 : 12)
            .frame(minHeight: large ? 40 : 31)
            .foregroundStyle(P.ink)
            .background(configuration.isPressed ? P.tint : P.surface, in: shape)
            .overlay(shape.stroke(P.hairlineStrong, lineWidth: 0.8))
            .opacity(enabled ? 1 : 0.5)
            .contentShape(Rectangle())
    }
}

struct SeedActionLink: ButtonStyle {
    var color: Color = P.accent
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12, weight: .medium))
            .foregroundStyle(color).opacity(enabled ? (configuration.isPressed ? 0.62 : 1) : 0.48)
            .contentShape(Rectangle())
    }
}

struct SeedIconButton: ButtonStyle {
    var color: Color = P.ink2
    var selected = false
    var size: CGFloat = 30
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        HoverTarget(content: configuration.label, size: size, color: color, selected: selected,
                    pressed: configuration.isPressed).opacity(enabled ? 1 : 0.48)
    }
    private struct HoverTarget: View {
        let content: ButtonStyleConfiguration.Label
        let size: CGFloat
        let color: Color
        let selected: Bool
        let pressed: Bool
        @ViewState private var hover = false
        var body: some View {
            content.font(.system(size: size * 0.46, weight: .medium))
                .foregroundStyle(selected ? P.accent : color)
                .frame(width: size, height: size)
                .background(selected || pressed ? P.tint : hover ? P.quiet : Color.clear,
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .contentShape(Rectangle())
                .onHover { hover = $0 }
        }
    }
}

struct SeedSwitch: ToggleStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.label
            Spacer(minLength: 4)
            Button { configuration.isOn.toggle() } label: {
                Capsule().fill(configuration.isOn ? P.brand : P.ink3.opacity(0.47))
                    .frame(width: 36, height: 21)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(.white).frame(width: 17, height: 17)
                            .shadow(color: P.midnight.opacity(0.18), radius: 1, y: 1).padding(2)
                    }
                    .animation(Theme.Motion.snappy, value: configuration.isOn)
                    .frame(width: 38, height: 28).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
        .opacity(enabled ? 1 : 0.52)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
        }
    }
}

struct SeedFormCaption: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 14, weight: .semibold)).foregroundStyle(P.ink)
            .textCase(nil).accessibilityAddTraits(.isHeader)
    }
}

struct SeedField: ViewModifier {
    @Environment(\.isEnabled) private var enabled
    @FocusState private var focused: Bool
    func body(content: Content) -> some View {
        content.textFieldStyle(.plain).font(T.body).focused($focused)
            .padding(.horizontal, 11).frame(minHeight: 34)
            .background(P.surface, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(focused ? P.accent : P.hairlineStrong, lineWidth: focused ? 1.4 : 0.8))
            .opacity(enabled ? 1 : 0.56)
    }
}

struct StatusTag: View {
    var text: String
    var color: Color
    var symbol: String? = nil
    var body: some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)) }
            else { Circle().fill(color).frame(width: 6, height: 6) }
            Text(text).font(T.caption).lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8).frame(minHeight: 22)
        .background(color.opacity(0.09), in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

extension View {
    func seedSurface(radius: CGFloat = Theme.Radius.card, fill: Color = P.surface) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(fill, in: shape)
            .overlay(shape.stroke(P.hairline, lineWidth: 0.8).allowsHitTesting(false))
    }
}

func formatDuration(_ s: Double) -> String {
    if s < 10 { return String(format: "%.1f s", s) }
    if s < 60 { return String(format: "%.0f s", s) }
    if s < 3600 { return String(format: "%.0f min", s / 60) }
    return String(format: "%.1f h", s / 3600)
}

/// A fixed public console link. Never attach a key, prompt or target name.
struct ArkKeyHelp: View {
    static let destination = URL(string: "https://ark.volcengine.com/region:cn-beijing/apiKey")!
    var body: some View {
        Link(destination: Self.destination) {
            HStack(spacing: 4) {
                Text(tr("管理方舟密钥", "Manage Ark keys"))
                Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold))
            }
        }
        .buttonStyle(SeedActionLink()).fixedSize()
        .obControl(tr("管理方舟密钥", "Manage Ark keys"),
                   hint: tr("在浏览器中打开火山方舟北京地域的密钥管理页。", "Open Ark API key management for Beijing in your browser."))
    }
}
