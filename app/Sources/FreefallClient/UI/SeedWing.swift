import SwiftUI

extension Theme.Palette {
    public static let signal = Color(nsColor: NSColor(hex: 0x14C7FF))
}

/// The operational pointer has a fixed tip, even while recording.
/// All three feathers respond to the same real microphone reading.
struct SeedGlyph: Shape {
    var lift: CGFloat = 0

    var animatableData: CGFloat {
        get { lift }
        set { lift = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / 100
        let top = min(1, max(0, lift)) * 14
        var path = Path()
        let points: [(CGFloat, CGFloat)] = [
            (0, 0), (64, 21 - top * 0.35), (96 + top * 0.24, 21 - top),
            (87 + top * 0.23, 29 - top), (55, 29 - top * 0.25), (51, 34),
            (82, 34), (74, 42), (59, 42), (55, 47),
            (69 + top * 0.30, 47 + top * 0.15), (61, 55 + top * 0.26),
            (52, 55), (66, 78), (53, 85), (39, 62), (23, 78)
        ]
        path.addLines(points.map { CGPoint(x: rect.minX + $0.0 * unit, y: rect.minY + $0.1 * unit) })
        path.closeSubpath()
        return path
    }
}

public struct SeedWing: View {
    public var size: CGFloat
    public var monochrome: Bool
    public var level: Int?
    public var onInk: Bool
    public init(size: CGFloat = 22, monochrome: Bool = false, level: Int? = nil, onInk: Bool = false) {
        self.size = size
        self.monochrome = monochrome
        self.level = level
        self.onInk = onInk
    }

    public var body: some View {
        let shape = SeedGlyph(lift: CGFloat(min(5, max(0, level ?? 0))) / 5)
        Group {
            if monochrome { shape }
            else { shape.fill(onInk ? Theme.Palette.signal : Theme.Palette.accent) }
        }
        .frame(width: size, height: size)
        .offset(x: size * 0.02, y: size * 0.08)
        .animation(Theme.Motion.reduce ? nil : .easeOut(duration: 0.10), value: level)
        .accessibilityHidden(true)
    }

}

public struct LandingPointer: View {
    public init() {}
    public var body: some View {
        let wing = SeedGlyph()
        wing.stroke(Theme.Palette.midnight, style: StrokeStyle(lineWidth: 2.2, lineJoin: .round))
            .overlay(wing.fill(Theme.Palette.signal))
            .frame(width: 18, height: 18)
            .frame(width: 28, height: 28, alignment: .topLeading)
            .offset(x: 3, y: 3)
            .accessibilityHidden(true)
    }
}
