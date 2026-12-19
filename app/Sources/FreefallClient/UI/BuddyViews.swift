import AppKit
import FreefallCore
import SwiftUI

private typealias Ink = Theme.Palette
private typealias TypeScale = Theme.Typography

/// A pointed flag and a detached beacon rather than a replacement mouse cursor.
/// The (3, 3) tip is the protocol hotspot, including in reduced-motion mode.
private struct PointerTip: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 3, y: 3))
        p.addLine(to: CGPoint(x: 19, y: 7))
        p.addLine(to: CGPoint(x: 9, y: 18))
        p.closeSubpath()
        return p
    }
}

struct PointerMedallion: View {
    let state: BuddyState
    let time: Double
    var body: some View {
        Group {
            switch state {
            case .idle, .working: SeedMark(size: 14, monochrome: true)
            case .thinking: PulseTrace(time: time)
            default: Image(systemName: state.symbol).font(.system(size: 9.5, weight: .bold))
            }
        }
        .foregroundStyle(.white)
        .frame(width: 18, height: 18)
        .background(Theme.Gradient.body(for: state), in: Circle())
        .overlay(Circle().stroke(.white, lineWidth: 1.55))
    }
}

struct PulseTrace: View {
    let time: Double
    var body: some View {
        HStack(spacing: 1.2) {
            ForEach(0..<3, id: \.self) { index in
                Circle().frame(width: 2.4, height: 2.4)
                    .offset(y: Theme.Motion.reduce ? 0 : sin(time * 6 - Double(index) * 1.3) * 1.6)
            }
        }
    }
}

public struct GuidePointer: View {
    public let state: BuddyState
    public var micLevel: Double
    public var time: Double
    public var breath: Double
    public var burst: Double?
    public init(state: BuddyState, micLevel: Double = 0, time: Double = 0, breath: Double = 0, burst: Double? = nil) {
        self.state = state
        self.micLevel = micLevel
        self.time = time
        self.breath = breath
        self.burst = burst
    }

    public var body: some View {
        let reduce = Theme.Motion.reduce
        let stroke = Theme.Accessibility.increaseContrast
        ZStack {
            if state == .listening {
                let scale = reduce ? 1 : 1 + max(0, min(micLevel, 1)) * 0.6
                Circle().fill(Ink.success.opacity(0.18)).frame(width: 25, height: 25)
                    .scaleEffect(scale).position(x: 16, y: 16)
            }
            if let burst, !reduce, burst >= 0 && burst < 0.42 {
                SeedOrbit().stroke(Ink.success, lineWidth: 1.6)
                    .frame(width: 25, height: 25).rotationEffect(.degrees(170 * burst))
                    .scaleEffect(1 + burst * 2).opacity(1 - burst/0.42).position(x: 16, y: 16)
            }
            PointerTip().fill(Theme.Gradient.body(for: state))
                .overlay(PointerTip().stroke(Color.white, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round)))
            PointerMedallion(state: state, time: time)
                .scaleEffect(reduce ? 1 : 1 + breath * 0.028)
                .position(x: 16, y: 16)
        }
        .frame(width: 28, height: 28)
        .compositingGroup()
        .shadow(color: Ink.midnight.opacity(stroke ? 0.75 : 0.38), radius: stroke ? 1 : 2, y: 1)
        .animation(Theme.Motion.snappy, value: state)
        .accessibilityHidden(true)
    }
}

public struct ActivityBadge: View {
    public let state: BuddyState
    public let text: String
    public let time: Double
    public var onStop: () -> Void
    public init(state: BuddyState, text: String, time: Double = 0, onStop: @escaping () -> Void) {
        self.state = state
        self.text = text
        self.time = time
        self.onStop = onStop
    }

    private var title: String {
        if text == state.word || text.isEmpty { return state.localizedWord }
        return text
    }

    public var body: some View {
        HStack(spacing: 7) {
            Group {
                if state == .thinking { PulseTrace(time: time) }
                else { Image(systemName: state.symbol).font(.system(size: 11, weight: .bold)) }
            }
            .frame(width: 18, height: 18).foregroundStyle(state.dot)
            .background(state.dot.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            Text(title).font(TypeScale.label).lineLimit(2).help(title).foregroundStyle(Ink.ink)
                .frame(maxWidth: 300, alignment: .leading)
            Rectangle().fill(Ink.hairline).frame(width: 1, height: 14)
            Button(action: onStop) {
                Image(systemName: "stop.fill").font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Ink.danger).frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(tr("停止任务", "Stop task"))
            .accessibilityLabel(tr("停止任务", "Stop task"))
        }
        .padding(.leading, 8).padding(.trailing, 1).padding(.vertical, 3)
        .layeredPanel(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("SeedDive, \(title)")
    }
}

/// Esc rejects. The approve button deliberately has no Return shortcut.
/// Countdown expiry is a refusal, never a scheduled action.
public struct DecisionBar: View {
    public let summary: String
    public let remaining: Double
    public let total: Double
    public var hovering: Bool
    public var availableWidth: CGFloat
    public var onApprove: (BuddyModel.ConfirmSource) -> Void
    public var onCancel: () -> Void

    public init(summary: String, remaining: Double, total: Double, hovering: Bool = false, availableWidth: CGFloat = 620,
                onApprove: @escaping (BuddyModel.ConfirmSource) -> Void, onCancel: @escaping () -> Void) {
        self.summary = summary
        self.remaining = remaining
        self.total = total
        self.hovering = hovering
        self.availableWidth = availableWidth
        self.onApprove = onApprove
        self.onCancel = onCancel
    }

    public var body: some View {
        let seconds = max(0, Int(remaining.rounded(.up)))
        let note = hovering ? tr("已暂停倒计时", "Timer paused")
            : tr("\(seconds) 秒后自动拒绝", "Declines in \(seconds) s")
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(Ink.warning)
                Circle().trim(from: 0, to: total > 0 ? min(1, max(0, remaining / total)) : 0)
                    .stroke(Ink.hold, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: hovering ? "pause.fill" : "hand.raised.fill")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.hold)
            }.frame(width: 29, height: 29)
            VStack(alignment: .leading, spacing: 3) {
                Text(summary).font(TypeScale.headline).foregroundStyle(Ink.ink).lineLimit(8)
                    .fixedSize(horizontal: false, vertical: true).help(summary)
                Text(note).font(TypeScale.caption.monospacedDigit()).foregroundStyle(Ink.ink2).lineLimit(1).minimumScaleFactor(0.80)
            }
            .frame(maxWidth: min(285, max(72, availableWidth - 263)), alignment: .leading)
            Button(tr("拒绝", "Cancel"), action: onCancel)
                .buttonStyle(DecisionButton(color: Ink.ink, filled: false))
                .keyboardShortcut(.cancelAction)
            Button(tr("允许本次", "Allow once")) { onApprove(Self.buttonSource()) }
                .buttonStyle(DecisionButton(color: .white, filled: true))
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .layeredPanel(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .fixedSize(horizontal: true, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("SeedDive, \(summary). \(note)")
        .accessibilityAction(named: tr("拒绝", "Cancel"), onCancel)
        .accessibilityAction(named: tr("允许本次", "Allow once")) { onApprove(.accessibility) }
    }

    static func buttonSource() -> BuddyModel.ConfirmSource {
        switch (NSApp as NSApplication?)?.currentEvent?.type {
        case .keyDown?, .keyUp?: return .key
        default: return .click
        }
    }
}

struct DecisionButton: ButtonStyle {
    let color: Color
    let filled: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(TypeScale.label).foregroundStyle(color)
            .padding(.horizontal, 12).frame(height: 31)
            .background(filled ? Ink.brand : Ink.quiet, in: RoundedRectangle(cornerRadius: 9))
            .brightness(configuration.isPressed ? -0.1 : 0)
    }
}

public struct CaptionOutline: Shape {
    public var tailOnLeft: Bool
    public func path(in rect: CGRect) -> Path {
        let radii = RectangleCornerRadii(topLeading: tailOnLeft ? 5 : 14, bottomLeading: 14,
                                         bottomTrailing: 14, topTrailing: tailOnLeft ? 14 : 5)
        return UnevenRoundedRectangle(cornerRadii: radii, style: .continuous).path(in: rect)
    }
}

public struct VoiceCaption: View {
    public let bubble: BuddyModel.Bubble
    public let time: Double
    public let tailOnLeft: Bool
    public var body: some View {
        let transcript = bubble.style == .transcript
        let shown = String(bubble.text.prefix(bubble.visible(at: time)))
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                if transcript { Image(systemName: "waveform").font(TypeScale.caption) }
                else { SeedMark(size: 14) }
                Text(transcript ? tr("你说", "You") : "SeedDive")
                    .font(TypeScale.caption).foregroundStyle(transcript ? Ink.success : Ink.accent)
            }
            Text(shown).font(TypeScale.bubble).foregroundStyle(Ink.ink).lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 206, alignment: .leading)
        .padding(.horizontal, 13).padding(.vertical, 10)
        .layeredPanel(CaptionOutline(tailOnLeft: tailOnLeft))
        .opacity(bubble.opacity(at: time))
        .accessibilityHidden(true)
    }
}
