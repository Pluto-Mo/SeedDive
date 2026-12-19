import AppKit
import FreefallCore
import SwiftUI

private typealias Paint = Theme.Palette
private typealias TypeScale = Theme.Typography

/// Deterministic demo coordinates are shared with OverlayDemo. A 600 × 360
/// stage places the field and the search button at y=152, in Quartz points.
public struct DemoStageView: View {
    @ObservedObject var card: DemoCard
    public init(card: DemoCard) { self.card = card }

    public var body: some View {
        ZStack {
            Theme.Gradient.backdrop
            SeedOrbit().stroke(Paint.accent.opacity(0.07), lineWidth: 1).rotationEffect(.degrees(-25))
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    SeedMark(size: 24)
                    Text(tr("通讯录", "Contacts")).font(.system(size: 17, weight: .semibold))
                    Spacer()
                    Text(tr("本机演示", "Local demo")).font(TypeScale.caption).foregroundStyle(Paint.accent)
                        .padding(.horizontal, 9).frame(height: 23).background(Paint.tint, in: Capsule())
                }.frame(height: 28)
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").font(TypeScale.body).foregroundStyle(Paint.ink2)
                        Text(card.query.isEmpty ? tr("查找联系人", "Find a contact") : card.query)
                            .font(TypeScale.body).foregroundStyle(card.query.isEmpty ? Paint.ink2 : Paint.ink)
                        Spacer()
                    }.padding(.horizontal, 11)
                        .frame(width: 219, height: 36).background(Paint.surfaceSunken, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(card.query.isEmpty ? Paint.hairline : Paint.accent, lineWidth: 1))
                    Text(tr("搜索", "Search")).font(TypeScale.headline).foregroundStyle(.white)
                        .frame(width: 79, height: 36).background(Paint.brand, in: RoundedRectangle(cornerRadius: 9))
                }
                Rectangle().fill(Paint.hairline).frame(height: 1)
                Label(card.result, systemImage: "person.crop.circle").font(TypeScale.body).foregroundStyle(Paint.ink2)
                Spacer(minLength: 0)
            }
            .padding(20).frame(width: 348, height: 180, alignment: .topLeading)
            .foregroundStyle(Paint.ink)
            .layeredPanel(RoundedRectangle(cornerRadius: 19, style: .continuous))
            .offset(x: -60, y: -20)
        }
    }
}

public final class DemoCard: ObservableObject {
    @Published public var query = ""
    @Published public var result = tr("还没有搜索记录", "No search yet")
    public init() {}
}

/// All eight states share the actual runtime glyphs and accessible labels.
public struct BuddySheetView: View {
    public init() {}
    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: Theme.Motion.reduce)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 12) {
                    SeedWordmark(size: 18)
                    Text(tr("桌面指示器", "Desktop pointer")).font(TypeScale.callout).foregroundStyle(Paint.ink2)
                }
                ForEach([0, 4], id: \.self) { offset in
                    HStack(spacing: 15) {
                        ForEach(Array(BuddyState.allCases.dropFirst(offset).prefix(4)), id: \.self) { state in
                            VStack(spacing: 19) {
                                GuidePointer(state: state, micLevel: 0.45 + 0.35 * sin(t * 5), time: t, breath: 0)
                                    .scaleEffect(1.45).frame(width: 45, height: 45)
                                ActivityBadge(state: state, text: state.localizedWord, time: t, onStop: {})
                            }
                            .frame(width: 165, height: 139).background(Paint.surface, in: RoundedRectangle(cornerRadius: 15))
                            .overlay(RoundedRectangle(cornerRadius: 15).stroke(Paint.hairline, lineWidth: 0.8))
                        }
                    }
                }
            }.padding(24).background(Theme.Gradient.backdrop)
        }
    }
}
