#!/usr/bin/env swift
// From the repository root: swift app/scripts/make_icon.swift --all
// Renders the native macOS iconset, the Windows multi-resolution icon, a
// freedesktop SVG and a 512 px preview. No network or third-party renderer.
import AppKit
import CoreGraphics
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let args = CommandLine.arguments.dropFirst()
let outURL = args.first(where: { !$0.hasPrefix("-") }).map { URL(fileURLWithPath: $0) }
    ?? root.appendingPathComponent("app/Resources/AppIcon.icns")
let source = root.appendingPathComponent("app/Resources/SeedDive/Orbit.png")
guard let sculpture = NSBitmapImageRep(data: try Data(contentsOf: source))?.cgImage else {
    fatalError("Render the SeedDive sculpture at \(source.path) before exporting icons.")
}
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: cs, components: [CGFloat((hex >> 16) & 255) / 255, CGFloat((hex >> 8) & 255) / 255,
                                        CGFloat(hex & 255) / 255, alpha])!
}
func tile(in box: CGRect) -> CGPath {
    let shape = CGMutablePath()
    func rounded(_ component: Double) -> Double { pow(abs(component), 0.46) * (component < 0 ? -1 : 1) }
    for i in 0...320 {
        let angle = 2 * Double.pi * Double(i) / 320
        let p = CGPoint(x: box.midX + box.width/2 * rounded(cos(angle)),
                        y: box.midY + box.height/2 * rounded(sin(angle)))
        if i == 0 { shape.move(to: p) } else { shape.addLine(to: p) }
    }
    shape.closeSubpath()
    return shape
}
func icon(at pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    let p = CGFloat(pixels)
    context.setShouldAntialias(true)
    context.interpolationQuality = .high
    context.translateBy(x: 0, y: p)
    context.scaleBy(x: p / 1024, y: -p / 1024)
    let small = pixels < 64
    let pad: CGFloat = small ? 62 : 96
    let frame = CGRect(x: pad, y: pad, width: 1024 - 2*pad, height: 1024 - 2*pad)
    let shape = tile(in: frame)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -p * 0.016), blur: p * 0.026, color: color(0x16295D, 0.24))
    context.setFillColor(color(0xFFFFFF))
    context.addPath(shape)
    context.fillPath()
    context.restoreGState()
    context.saveGState()
    context.addPath(shape)
    context.clip()
    let base = CGGradient(colorsSpace: cs, colors: [color(0xF5FAFF),color(0xFFFFFF),color(0xD4E2FB)] as CFArray,
                          locations: [0, 0.41, 1])!
    context.drawLinearGradient(base, start: .init(x: 270, y: 96), end: .init(x: 734, y: 970),
                               options: [.drawsBeforeStartLocation,.drawsAfterEndLocation])
    if small {
        // The two paths match the template mark in SeedMark.swift. Flat colour
        // preserves the gap between the lobes in the 16 pt variant.
        let arc = CGMutablePath()
        arc.move(to: CGPoint(x: 18, y: 62))
        arc.addCurve(to: .init(x: 45, y: 6), control1: .init(x: 8, y: 36), control2: .init(x: 21, y: 15))
        arc.addCurve(to: .init(x: 85, y: 35), control1: .init(x: 65, y: -1), control2: .init(x: 83, y: 11))
        arc.addCurve(to: .init(x: 79, y: 38), control1: .init(x: 86, y: 39), control2: .init(x: 83, y: 40))
        arc.addCurve(to: .init(x: 24, y: 61), control1: .init(x: 54, y: 20), control2: .init(x: 28, y: 36))
        arc.addCurve(to: .init(x: 18, y: 62), control1: .init(x: 23, y: 66), control2: .init(x: 20, y: 67))
        arc.closeSubpath()
        context.saveGState()
        context.translateBy(x: 98, y: 98)
        context.scaleBy(x: 8.28, y: 8.28)
        context.setFillColor(color(0x0878DE))
        context.addPath(arc)
        context.fillPath()
        context.setFillColor(color(0x2052DF))
        context.fillEllipse(in: .init(x: 37, y: 37, width: 26, height: 26))
        context.translateBy(x: 100, y: 100)
        context.scaleBy(x: -1, y: -1)
        context.setFillColor(color(0x3E2CD3))
        context.addPath(arc)
        context.fillPath()
        context.restoreGState()
    } else {
        let glow = CGGradient(colorsSpace: cs, colors: [color(0x5A72FC,0.28),color(0x5993FF,0.0)] as CFArray,
                              locations: [0,1])!
        context.drawRadialGradient(glow, startCenter: .init(x: 530, y: 615), startRadius: 0,
                                   endCenter: .init(x: 530, y: 615), endRadius: 420, options: [])
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -p * 0.025), blur: p * 0.035, color: color(0x26378E, 0.29))
        context.translateBy(x: 0, y: 1024)
        context.scaleBy(x: 1, y: -1)
        context.draw(sculpture, in: CGRect(x: 128, y: 136, width: 768, height: 768))
        context.restoreGState()
    }
    context.restoreGState()
    context.addPath(shape)
    context.setStrokeColor(color(0xA7B7DE, 0.65))
    context.setLineWidth(max(1.8, 355/p))
    context.strokePath()
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let tmp = fm.temporaryDirectory.appendingPathComponent("SeedDive-\(UUID().uuidString).iconset")
try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: tmp) }
var images = [Int:Data]()
for px in [16,24,32,48,64,128,256,512,1024] { images[px] = icon(at: px) }
for pt in [16,32,128,256,512] {
    for factor in [1,2] {
        let name = "icon_\(pt)x\(pt)" + (factor == 2 ? "@2x" : "") + ".png"
        try images[pt * factor]!.write(to: tmp.appendingPathComponent(name))
    }
}
try fm.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", tmp.path, "-o", outURL.path]
try proc.run()
proc.waitUntilExit()
guard proc.terminationStatus == 0 else { fatalError("iconutil failed with \(proc.terminationStatus)") }
print("Wrote \(outURL.path)")

if args.contains("--all") {
    let sizes = [16,24,32,48,64,128,256]
    var ico = Data()
    func append(_ n: Int, count: Int = 2) {
        for i in 0..<count { ico.append(UInt8(truncatingIfNeeded: n >> (i * 8))) }
    }
    append(0); append(1); append(sizes.count)
    var offset = 6 + 16 * sizes.count
    for px in sizes {
        let data = images[px]!
        append(px, count: 1); append(px, count: 1); append(0)
        append(1); append(32); append(data.count, count: 4); append(offset, count: 4)
        offset += data.count
    }
    for px in sizes { ico.append(images[px]!) }
    try ico.write(to: root.appendingPathComponent("clients/windows/packaging/SeedDive.ico"))
    try images[512]!.write(to: root.appendingPathComponent("docs/seeddive/mark.png"))
    let svg = ##"""
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 128" width="128" height="128">
      <title>SeedDive</title>
      <defs>
        <linearGradient id="tile" x1="20%" y1="0%" x2="75%" y2="100%"><stop stop-color="#f7fbff"/><stop offset=".47" stop-color="white"/><stop offset="1" stop-color="#d4e2fb"/></linearGradient>
        <linearGradient id="top" x1="0%" y1="0%" x2="36%" y2="99%"><stop stop-color="#20cfdd"/><stop offset=".95" stop-color="#1740e7"/></linearGradient>
        <linearGradient id="bottom" x1="20%" y1="0%" x2="64%" y2="90%"><stop stop-color="#3521c2"/><stop offset="1" stop-color="#425dfc"/></linearGradient>
        <path id="arc" d="M18 62 C8 36 21 15 45 6 C65 -1 83 11 85 35 C86 39 83 40 79 38 C54 20 28 36 24 61 C23 66 20 67 18 62Z"/>
      </defs>
      <rect x="7" y="7" width="114" height="114" rx="29" fill="url(#tile)" stroke="#b7caf1"/>
      <g transform="translate(14,14)"><use href="#arc" fill="url(#top)"/><use href="#arc" transform="rotate(180 50 50)" fill="url(#bottom)"/>
        <circle cx="50" cy="50" r="13" fill="url(#top)"/></g>
    </svg>
    """##
    try (svg + "\n").write(to: root.appendingPathComponent("clients/linux/packaging/seeddive.svg"), atomically: true, encoding: .utf8)
}
if let output = ProcessInfo.processInfo.environment["SEEDDIVE_ICON_PREVIEW"] ?? ProcessInfo.processInfo.environment["FREEFALL_ICON_PREVIEW"] {
    try images[512]!.write(to: URL(fileURLWithPath: output), options: .atomic)
}

// WiX displays these without scaling at 96 dpi. Keep the built-in title,
// license and navigation regions empty. These are uncompressed 24-bit BMPs.
func installerArtwork(banner: Bool) throws {
    let width = 493
    let height = banner ? 58 : 312
    let stride = width * 4
    let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: stride, space: cs,
                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    cg.setFillColor(color(0xFFFFFF))
    cg.fill(CGRect(x: 0, y: 0, width: width, height: height))
    cg.interpolationQuality = .high
    let center = CGPoint(x: banner ? 456 : 79, y: banner ? 29 : 169)
    let area = CGRect(x: banner ? 324 : 0, y: 0, width: 169, height: height)
    let tint = CGGradient(colorsSpace: cs, colors: [color(0xFFFFFF), color(0xE5EFFF), color(0xC3DEFF)] as CFArray,
                          locations: [0,0.55,1])!
    cg.saveGState()
    cg.clip(to: area)
    cg.drawLinearGradient(tint,
                          start: CGPoint(x: banner ? 324 : 169, y: Double(height) * 0.3),
                          end: CGPoint(x: banner ? 493 : 0, y: Double(height) * 0.3), options: [])
    cg.saveGState()
    cg.translateBy(x: center.x, y: center.y)
    cg.rotate(by: .pi / 5)
    for i in 0..<4 {
        let radius = CGFloat(banner ? 36 + i * 11 : 78 + i * 23)
        cg.setLineWidth(0.65)
        cg.setStrokeColor(color(0x304FC1, 0.15))
        cg.strokeEllipse(in: CGRect(x: -radius, y: -radius * 0.68, width: 2 * radius, height: radius * 1.36))
    }
    cg.restoreGState()
    let side: CGFloat = banner ? 50 : 143
    cg.setShadow(offset: CGSize(width: 0, height: banner ? -1 : -6), blur: banner ? 3 : 11, color: color(0x2350C8,0.22))
    cg.draw(sculpture, in: CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side))
    cg.restoreGState()
    let padded = (width * 3 + 3) & ~3
    var bmp = Data([0x42, 0x4d])
    func number(_ value: Int, _ length: Int = 4) {
        for byte in 0..<length { bmp.append(UInt8(truncatingIfNeeded: value >> (8 * byte))) }
    }
    number(54 + padded * height); number(0); number(54)
    number(40); number(width); number(height); number(1,2); number(24,2); number(0)
    number(padded * height); number(3780); number(3780); number(0); number(0)
    let rgba = cg.data!.bindMemory(to: UInt8.self, capacity: stride * height)
    for row in (0..<height).reversed() {
        for x in 0..<width {
            let i = row * stride + x * 4
            bmp.append(rgba[i + 2])
            bmp.append(rgba[i + 1])
            bmp.append(rgba[i])
        }
        for _ in (width * 3)..<padded { bmp.append(0) }
    }
    let name = banner ? "SeedDiveBanner.bmp" : "SeedDiveDialog.bmp"
    try bmp.write(to: root.appendingPathComponent("clients/windows/packaging/" + name), options: .atomic)
}

if args.contains("--all") {
    try installerArtwork(banner: true)
    try installerArtwork(banner: false)
}
