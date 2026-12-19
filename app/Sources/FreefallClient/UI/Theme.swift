import AppKit
import SwiftUI
import FreefallCore

/// Shared desktop tokens. Solid controls and text stay legible above any desktop.
public enum Theme {
    /// Light/dark colour from two hex values (alpha optional).
    static func dynamic(_ light: UInt32, _ dark: UInt32, la: CGFloat = 1, da: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { app in
            let isDark = app.bestMatch(from: [.darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua]) != nil
            return isDark ? NSColor(hex: dark, alpha: da) : NSColor(hex: light, alpha: la)
        })
    }

    public enum Palette {
        public static let brand = dynamic(0x2253E5, 0x3152E7)
        public static let accent = dynamic(0x153EC6, 0x99BBFF)
        public static let cyan = dynamic(0x149BDE, 0x48DAF5)
        public static let indigo = dynamic(0x4934ED, 0x8072FF)
        public static let sky = dynamic(0x3262EE, 0x8CB1FF)
        public static let tint = dynamic(0xEAF1FF, 0x223254)
        public static let hold = dynamic(0x945700, 0xFFC56D)
        public static let holdDeep = dynamic(0x7D4400, 0xF6BC58)
        public static let danger = dynamic(0xB62D40, 0xFF8D9C)
        public static let success = dynamic(0x007C67, 0x4ADFC6)
        public static let ink = dynamic(0x182139, 0xF3F6FF)
        public static let ink2 = dynamic(0x485977, 0xB7C5E0)
        public static let ink3 = dynamic(0x60708A, 0x9EAECC)
        public static let hairline = dynamic(0xDCE4F2, 0x324360)
        public static let hairlineStrong = dynamic(0xBBCBE8, 0x495E83)
        public static let surface = dynamic(0xFFFFFF, 0x161E31)
        public static let surfaceSunken = dynamic(0xF5F8FF, 0x101729)
        public static let materialTint = dynamic(0xFFFFFF, 0x161E31, la: 0.94, da: 0.94)
        public static let midnight = Color(nsColor: NSColor(hex: 0x101729))
        public static let shadow = dynamic(0x193B81, 0x030818, la: 0.13, da: 0.48)
        public static let quiet = dynamic(0xF0F4FC, 0x202C45)
        public static let positive = dynamic(0xE5FAF4, 0x123836)
        public static let warning = dynamic(0xFFF5E2, 0x362D23)
        public static let negative = dynamic(0xFFF1F3, 0x422331)
        public static let primaryFill = LinearGradient(colors: [brand, dynamic(0x3744DC, 0x4A43D6)],
                                                       startPoint: .leading, endPoint: .trailing)
    }

    public enum Gradient {
        public static func colors(for s: BuddyState) -> [Color] {
            switch s {
            case .waiting, .paused: return [Color(nsColor: NSColor(hex: 0xE89719)), Color(nsColor: NSColor(hex: 0xAA5700))]
            case .error: return [Color(nsColor: NSColor(hex: 0xFB6373)), Color(nsColor: NSColor(hex: 0xB71D3B))]
            case .done, .listening: return [Color(nsColor: NSColor(hex: 0x13BEB2)), Color(nsColor: NSColor(hex: 0x00746D))]
            default: return [Palette.cyan, Palette.brand, Palette.indigo]
            }
        }
        public static func body(for s: BuddyState) -> LinearGradient {
            LinearGradient(colors: colors(for: s), startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        public static let backdrop = LinearGradient(colors: [Palette.surfaceSunken, Palette.tint],
                                                      startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    public enum Typography {
        public static let display = Font.system(size: 26, weight: .semibold)
        public static let title = Font.system(size: 15, weight: .semibold)
        public static let headline = Font.system(size: 13, weight: .semibold)
        public static let body = Font.system(size: 13)
        public static let bubble = Font.system(size: 13.5, weight: .medium)
        public static let label = Font.system(size: 12, weight: .semibold)
        public static let callout = Font.system(size: 12)
        public static let caption = Font.system(size: 11, weight: .medium)
        public static let mono = Font.system(size: 11, design: .monospaced)
        public static let monoStrong = Font.system(size: 11, weight: .semibold, design: .monospaced)
    }

    public enum Radius {
        public static let bubble: CGFloat = 13, popover: CGFloat = 20, window: CGFloat = 16, card: CGFloat = 14
        public static let field: CGFloat = 12, button: CGFloat = 9, segment: CGFloat = 8, keycap: CGFloat = 6
    }

    public enum Space {
        public static let s4: CGFloat = 4, s6: CGFloat = 6, s8: CGFloat = 8, s12: CGFloat = 12
        public static let s16: CGFloat = 16, s20: CGFloat = 20, s24: CGFloat = 24, s32: CGFloat = 32
        public static let popoverPadding: CGFloat = 18
    }

    public enum Motion {
        public static var reduce: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        static func spring(_ r: Double, _ d: Double) -> Animation {
            reduce ? .linear(duration: 0) : .spring(response: r, dampingFraction: d)
        }
        public static var snappy: Animation { spring(0.22, 0.94) }
        public static var buddy: Animation { spring(0.30, 0.90) }
        public static var soft: Animation { spring(0.38, 0.94) }
        public static var pop: Animation { spring(0.26, 0.82) }
    }

    public enum Duration {
        public static let micro = 0.10, fast = 0.16, base = 0.22, slow = 0.34
    }

    public enum Buddy {
        public static let size: CGFloat = 28
        public static let tip = CGPoint(x: 3, y: 3)
        public static let tipToCenter = CGSize(width: 13, height: 13)
        public static let restOffset = CGSize(width: 24, height: 20)
        public static let breathPeriod: Double = 3.6
        public static func flightDuration(_ d: CGFloat) -> Double { min(max(Double(d) / 900, 0.55), 1.2) / speed.factor }

        /// How fast the companion glides to a target (Settings > Drawings).
        public enum Speed: String, CaseIterable, Sendable {
            case slow, normal, fast
            public var factor: Double { self == .slow ? 0.65 : self == .fast ? 1.6 : 1 }
        }
        nonisolated(unsafe) public static var speed: Speed = .normal
        public static func arcLift(_ d: CGFloat) -> CGFloat { min(d * 0.22, 110) }
        public static let trailSamples = 12
        public static let trailStep: Double = 0.022
        public static let maxTilt: Double = 40
        public static let pillGap: CGFloat = 22
    }

    public enum Accessibility {
        public static var increaseContrast: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
        public static var reduceTransparency: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
    }
}

/// Protocol states used by the pointer. One mapping from protocol labels, in one place.
public enum BuddyState: String, CaseIterable, Sendable {
    case idle, listening, thinking, working, waiting, paused, error, done

    public init(label: String) {
        switch label {
        case "Listening": self = .listening
        case "Thinking": self = .thinking
        case "Working": self = .working
        case "Paused": self = .paused
        case "Waiting for you": self = .waiting
        default: self = .idle
        }
    }

    public var word: String {
        switch self {
        case .idle: return ""
        case .listening: return "Listening"
        case .thinking: return "Thinking"
        case .working: return "Working"
        case .waiting: return "Waiting for you"
        case .paused: return "Paused"
        case .error: return "Error"
        case .done: return "Done"
        }
    }

    public var localizedWord: String {
        switch self {
        case .idle: return tr("已就绪", "Ready")
        case .listening: return tr("正在听", word)
        case .thinking: return tr("理解中", word)
        case .working: return tr("执行中", word)
        case .waiting: return tr("等待确认", word)
        case .paused: return tr("已暂停", word)
        case .error: return tr("遇到问题", word)
        case .done: return tr("已完成", word)
        }
    }

    public var symbol: String {
        switch self {
        case .idle: return "circle"
        case .listening: return "waveform"
        case .thinking: return "ellipsis"
        case .working: return "cursorarrow.click.2"
        case .waiting: return "hand.raised"
        case .paused: return "pause.fill"
        case .error: return "exclamationmark"
        case .done: return "checkmark"
        }
    }

    public var dot: Color {
        switch self {
        case .waiting, .paused: return Theme.Palette.hold
        case .error: return Theme.Palette.danger
        case .done, .listening: return Theme.Palette.success
        default: return Theme.Palette.accent
        }
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

/// Material that honours Reduce Transparency and Increase Contrast.
public struct LayeredPanel<S: Shape>: ViewModifier {
    let shape: S
    let material: Material
    public func body(content: Content) -> some View {
        let solid = Theme.Accessibility.reduceTransparency || Theme.Accessibility.increaseContrast
            || ProcessInfo.processInfo.environment["FREEFALL_SOLID"] == "1"
        content
            .background {
                if solid {
                    shape.fill(Theme.Palette.surface)
                } else {
                    shape.fill(material).overlay(shape.fill(Theme.Palette.materialTint))
                }
            }
            .overlay(shape.stroke(Theme.Accessibility.increaseContrast ? Theme.Palette.ink.opacity(0.35) : Theme.Palette.hairline,
                                  lineWidth: Theme.Accessibility.increaseContrast ? 1 : 0.5))
            .shadow(color: Theme.Palette.shadow, radius: 14, y: 7)
            .shadow(color: Theme.Palette.shadow.opacity(0.6), radius: 3, y: 1)
    }
}

extension View {
    public func layeredPanel<S: Shape>(_ shape: S, material: Material = .ultraThinMaterial) -> some View {
        modifier(LayeredPanel(shape: shape, material: material))
    }
}
