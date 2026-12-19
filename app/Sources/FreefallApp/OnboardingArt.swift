import AppKit
import FreefallClient
import FreefallCore
import SwiftUI

/// One pre-rendered scene for the whole onboarding flow. This never starts a
/// renderer on the user's Mac. Developer previews can use the vector version.
enum SeedArtwork {
    static let orbit: NSImage? = {
        let packaged = Bundle.main.resourceURL?.appendingPathComponent("SeedDive/Orbit.png")
        if let packaged, let image = NSImage(contentsOf: packaged) { return image }
        #if DEBUG
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/SeedDive/Orbit.png")
        return NSImage(contentsOf: source)
        #else
        return nil
        #endif
    }()
}

struct OrbitArtwork: View {
    let size: CGFloat
    @Environment(\.colorScheme) var scheme
    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                Ellipse().stroke(P.accent.opacity(0.18 - Double(i) * 0.042), lineWidth: 0.75)
                    .frame(width: size * (1.1 + 0.29 * CGFloat(i)), height: size * (0.66 + CGFloat(i) * 0.245))
                    .rotationEffect(.degrees(-29))
            }
            Circle().fill(P.accent).frame(width: 5, height: 5).offset(x: -size * 0.46, y: -size * 0.17)
            Circle().fill(P.cyan).frame(width: 7, height: 7).offset(x: size * 0.42, y: size * 0.19)
            if let image = SeedArtwork.orbit {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                    .frame(width: size, height: size)
                    .shadow(color: P.brand.opacity(scheme == .dark ? 0.50 : 0.24), radius: size * 0.10, y: size * 0.08)
            } else {
                SeedMark(size: size * 0.9)
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct ScopeChip: View {
    var icon: String
    var label: String
    var body: some View {
        Label(label, systemImage: icon).font(T.label).foregroundStyle(P.ink)
            .lineLimit(2).padding(.horizontal, 11).padding(.vertical, 7)
            .background(P.surface, in: RoundedRectangle(cornerRadius: 9))
            .shadow(color: P.shadow, radius: 7, y: 3)
    }
}

struct PreviewSurface<Content: View>: View {
    let content: Content
    init(@ViewBuilder _ content: () -> Content) { self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { _ in Circle().fill(P.hairlineStrong).frame(width: 5, height: 5) }
                Spacer()
                RoundedRectangle(cornerRadius: 2).fill(P.hairline).frame(width: 35, height: 4)
            }.accessibilityHidden(true)
            content
        }
        .padding(13).seedSurface(radius: 15).shadow(color: P.shadow, radius: 20, y: 10)
    }
}

struct ScopeIllustration: View {
    let recipients: [String]
    let privateApp: String?
    var body: some View {
        VStack(spacing: 10) {
            PreviewSurface {
                HStack(alignment: .top, spacing: 9) {
                    RoundedRectangle(cornerRadius: 6).fill(P.tint).frame(width: 32, height: 60)
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach([80, 104, 62, 95], id: \.self) { w in
                            Capsule().fill(P.hairline).frame(width: CGFloat(w), height: 5)
                        }
                    }.padding(.top, 4)
                }
            }
            .frame(width: 183)
            .overlay(alignment: .bottomTrailing) {
                ScopeChip(icon: privateApp == nil ? "display" : "macwindow",
                          label: privateApp ?? tr("整个屏幕", "Entire screen")).offset(x: 12, y: 9)
            }
            Image(systemName: "arrow.down").font(T.title).foregroundStyle(P.accent).padding(.top, 12)
            ScopeChip(icon: recipients.isEmpty ? "desktopcomputer" : "network",
                      label: recipients.isEmpty ? tr("仅限本机", "This Mac") : recipients.joined(separator: " / "))
        }
        .padding(.horizontal, 18)
    }
}

struct PermissionIllustration: View {
    let granted: [Bool]
    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                Circle().stroke(i < granted.filter({$0}).count ? P.success : P.accent.opacity(0.16),
                                style: StrokeStyle(lineWidth: 1, dash: i == 2 ? [3,5] : []))
                    .frame(width: CGFloat(122+i*40))
            }
            Image(systemName: "lock.shield.fill").font(.system(size: 57, weight: .medium))
                .symbolRenderingMode(.hierarchical).foregroundStyle(P.accent)
            ForEach(0..<3, id: \.self) { i in
                let angle = Double(i) * .pi * 2/3 - .pi/2
                Image(systemName: granted[i] ? "checkmark" : ["hand.tap", "display", "mic"][i])
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(granted[i] ? P.success : P.accent)
                    .frame(width: 42, height: 42).background(P.surface, in: Circle())
                    .shadow(color: P.shadow, radius: 9, y: 4)
                    .offset(x: cos(angle)*88, y: sin(angle)*88)
            }
        }
    }
}

struct PracticeScene: View {
    let phase: GuidePhase
    var found: Bool { phase == .done }
    var body: some View {
        PreviewSurface {
            VStack(alignment: .leading, spacing: 12) {
                Label(tr("通讯录", "Contacts"), systemImage: "person.2").font(T.headline).foregroundStyle(P.ink)
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(P.ink3)
                    Text(phase.rawValue >= GuidePhase.typing.rawValue ? tr("林小满", "Jev") : tr("搜索联系人", "Search"))
                        .font(T.callout).foregroundStyle(P.ink2)
                    Spacer()
                    Image(systemName: "arrow.right").foregroundStyle(.white)
                        .frame(width: 24, height: 24).background(P.brand, in: RoundedRectangle(cornerRadius: 7))
                }.padding(5).background(P.quiet, in: RoundedRectangle(cornerRadius: 10))
                HStack(spacing: 9) {
                    Image(systemName: "person.fill").foregroundStyle(P.accent).frame(width: 28,height: 28).background(P.tint, in: Circle())
                    if found { Text(tr("林小满", "Jev Lindqvist")).font(T.label).foregroundStyle(P.ink) }
                    else {
                        VStack(alignment: .leading, spacing: 6) {
                            Capsule().fill(P.hairlineStrong).frame(width: 73, height: 5)
                            Capsule().fill(P.hairline).frame(width: 105, height: 4)
                        }
                    }
                    Spacer()
                    if found { Image(systemName: "checkmark.circle.fill").foregroundStyle(P.success) }
                }
            }
        }
        .frame(width: 214)
        .overlay(alignment: .topLeading) {
            if phase != .idle {
                GuidePointer(state: found ? .done : .working)
                    .offset(x: found ? 136 : phase == .pressSearch ? 175 : 86,
                            y: found ? 116 : phase == .asked ? 24 : 83)
            }
        }
    }
}

struct SetupSidebar: View {
    let step: OnboardingStep
    let recipients: [String]
    let grants: [Bool]
    let privateApp: String?
    let phase: GuidePhase
    let progress: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SeedWordmark(size: 22).padding(.top, 48).padding(.leading, 29)
            Spacer(minLength: 12)
            Group {
                switch step {
                case .share: ScopeIllustration(recipients: recipients, privateApp: privateApp)
                case .permissions: PermissionIllustration(granted: grants)
                case .practice: PracticeScene(phase: phase)
                case .agent, .voice:
                    OrbitArtwork(size: 211)
                        .overlay(alignment: .bottom) {
                            if step == .voice {
                                ScopeChip(icon: "waveform", label: tr("按住说话", "Push to talk")).offset(y: 15)
                            }
                        }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 235)
            .accessibilityHidden(true)
            Spacer(minLength: 16)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(OnboardingTab.allCases, id: \.self) { tab in
                    let active = step.tab == tab
                    let done = step.tab.map { tab.rawValue < $0.rawValue } ?? true
                    HStack(spacing: 11) {
                        ZStack {
                            Circle().fill(active ? P.brand : P.surface).frame(width: 27, height: 27)
                            if done { Image(systemName: "checkmark").font(T.label).foregroundStyle(P.success) }
                            else {
                                Text("\(tab.number)").font(.system(size: 13, weight: .semibold, design: .rounded))
                                    .foregroundStyle(active ? Color.white : P.ink2)
                            }
                        }
                        Text(tab.titleForSetup).font(.system(size: 14, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? P.accent : P.ink2)
                    }
                    .frame(height: 42)
                }
            }
            .accessibilityElement(children: .ignore).obLabel(progress)
            .padding(.leading, 32)
            Spacer().frame(height: 46)
        }
        .frame(width: 255)
        .background {
            ZStack {
                SetupTheme.sky(scheme)
                RadialGradient(colors: [P.cyan.opacity(0.15), .clear], center: .topTrailing,
                               startRadius: 10, endRadius: 277)
                RadialGradient(colors: [P.indigo.opacity(0.13), .clear], center: .bottomLeading,
                               startRadius: 0, endRadius: 260)
            }
        }
        .clipped()
    }
}

extension OnboardingTab {
    var titleForSetup: String {
        switch self {
        case .agent: return tr("模型与共享", "Model & sharing")
        case .permissions: return tr("系统权限", "Permissions")
        case .voice: return tr("语音偏好", "Voice")
        }
    }
}
