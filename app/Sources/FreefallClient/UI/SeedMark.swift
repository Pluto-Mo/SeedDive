import AppKit
import FreefallCore
import SwiftUI

/// The open arc is repeated through half a turn around the focus point.
/// Keep the eye of the mark open even in the 16 pt menu-bar variant.
public struct SeedOrbit: Shape {
    public init() {}
    public func path(in r: CGRect) -> Path {
        let k = min(r.width, r.height) / 100
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: r.midX + (x-50) * k, y: r.midY + (y-50) * k)
        }
        var path = Path()
        path.move(to: p(18, 62))
        path.addCurve(to: p(45, 6), control1: p(8, 36), control2: p(21, 15))
        path.addCurve(to: p(85, 35), control1: p(65, -1), control2: p(83, 11))
        path.addCurve(to: p(79, 38), control1: p(86, 39), control2: p(83, 40))
        path.addCurve(to: p(24, 61), control1: p(54, 20), control2: p(28, 36))
        path.addCurve(to: p(18, 62), control1: p(23, 66), control2: p(20, 67))
        path.closeSubpath()
        return path
    }
}

public struct SeedMark: View {
    public var size: CGFloat
    public var monochrome: Bool
    public init(size: CGFloat = 22, monochrome: Bool = false) {
        self.size = size
        self.monochrome = monochrome
    }
    public var body: some View {
        ZStack {
            if monochrome {
                SeedOrbit()
                SeedOrbit().rotationEffect(.degrees(180))
                Circle().frame(width: size * 0.26, height: size * 0.26)
            } else {
                SeedOrbit().fill(LinearGradient(colors: [Color(nsColor: NSColor(hex: 0x26CADF)), Theme.Palette.brand],
                                                startPoint: .topLeading, endPoint: .bottom))
                SeedOrbit().fill(LinearGradient(colors: [Theme.Palette.indigo, Theme.Palette.brand],
                                                startPoint: .top, endPoint: .bottomTrailing))
                    .rotationEffect(.degrees(180))
                Circle().fill(Theme.Palette.accent).frame(width: size * 0.26, height: size * 0.26)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    public static func menuIcon(active: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 19, height: 18), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.translateBy(x: 9.5, y: 9)
            for _ in 0..<2 {
                ctx.addPath(SeedOrbit().path(in: CGRect(x: -9, y: -9, width: 18, height: 18)).cgPath)
                ctx.fillPath()
                ctx.rotate(by: .pi)
            }
            if active {
                for i in -1...1 {
                    let h: CGFloat = i == 0 ? 6.4 : 3.8
                    ctx.addPath(CGPath(roundedRect: CGRect(x: CGFloat(i)*2.25-0.78, y: -h/2, width: 1.56, height: h),
                                       cornerWidth: 0.75, cornerHeight: 0.75, transform: nil))
                    ctx.fillPath()
                }
            } else {
                ctx.fillEllipse(in: CGRect(x: -2.15, y: -2.15, width: 4.3, height: 4.3))
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

public struct SeedWordmark: View {
    private let size: CGFloat
    public init(size: CGFloat = 20) { self.size = size }
    public var body: some View {
        HStack(spacing: size * 0.32) {
            SeedMark(size: size * 1.28)
            Text("SeedDive").font(.custom("AvenirNext-DemiBold", size: size))
                .tracking(-size * 0.044)
                .foregroundStyle(Theme.Palette.ink)
        }.fixedSize().accessibilityElement(children: .combine)
    }
}
