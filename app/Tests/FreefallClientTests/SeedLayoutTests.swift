import AppKit
import SwiftUI
import Testing
@testable import FreefallClient
import FreefallCore

@Suite struct SeedLayoutTests {
    @Test func measuredDecisionsAndCaptionsStayInsideTheVisibleFrame() {
        for visible in [CGRect(x: 0, y: 24, width: 1280, height: 688),
                        CGRect(x: -1440, y: -290, width: 1440, height: 781),
                        CGRect(x: 0, y: 0, width: 590, height: 360)] {
            for dx in [0.0, 0.1, 0.5, 0.91, 1] {
                for dy in [0.0, 0.15, 0.5, 0.95, 1] {
                    let point = CGPoint(x: visible.minX + dx * visible.width, y: visible.minY + dy * visible.height)
                    for size in [CGSize(width: 535, height: 67), CGSize(width: 340, height: 138), CGSize(width: 105, height: 34)] {
                        let box = OverlayPlacement.controls(size, center: point, visible: visible)
                        #expect(visible.insetBy(dx: 9, dy: 9).contains(box))
                        #expect(!box.contains(point))
                        #expect(box.size == size)
                    }
                    let caption = OverlayPlacement.caption(CGSize(width: 234, height: 130), center: point, visible: visible)
                    #expect(visible.contains(caption))
                    #expect(!caption.contains(point))
                }
            }
        }
    }

    @Test func aTipOutsideEveryScreenStillHasOneDecisionOwner() {
        let left = CGRect(x: -1200, y: -100, width: 1200, height: 900)
        let right = CGRect(x: 0, y: 0, width: 1440, height: 860)
        let screens = [left, right]
        #expect(OverlayPlacement.owner(of: CGPoint(x: -1, y: 10), among: screens) == left)
        #expect(OverlayPlacement.owner(of: CGPoint(x: 0, y: 10), among: screens) == right)
        #expect(OverlayPlacement.owner(of: CGPoint(x: 1459, y: 874), among: screens) == right)
        #expect(OverlayPlacement.owner(of: CGPoint(x: -1210, y: 810), among: screens) == left)
    }

    @Test func movedLabelsDoNotInterceptClicksAtTheOldPosition() throws {
        let bounds = CGRect(x: -1200, y: 0, width: 1200, height: 800)
        let field = CGRect(x: -800, y: 152, width: 250, height: 30)
        let anchor = CGPoint(x: field.midX, y: field.maxY + 6)
        let placement = DrawPlacement(rect: field, anchor: anchor)
        let item = DrawItem(spec: .init(shape: .label, text: "Search here", icon: "magnifyingglass"),
                            place: placement, start: 0, onElement: true)
        let box = try #require(DrawHitTest.solids(item, bounds: bounds).first)
        #expect(box.maxX < field.minX && bounds.contains(box))
        let hit = DrawHitTest.hit(CGPoint(x: box.midX, y: box.midY), items: [item], cards: [:], hover: nil, time: 1, bounds: { _ in bounds })
        #expect(hit == .shape(item.id))
        let old = DrawHitTest.hit(CGPoint(x: anchor.x, y: anchor.y + 5), items: [item], cards: [:], hover: nil, time: 1, bounds: { _ in bounds })
        #expect(old == nil)
        let clamped = DrawMetrics.labelRect("Search here", icon: nil, at: CGPoint(x: 0, y: 800), in: bounds)
        #expect(bounds.contains(clamped))
    }

    @Test func theButtonCannotMoveUnderTheCursorWhenTheTimerPauses() {
        let area = CGRect(x: 0, y: 24, width: 1366, height: 700)
        let size = CGSize(width: 492, height: 86)
        let point = CGPoint(x: 1310, y: 701)
        let box = OverlayPlacement.controls(size, center: point, visible: area)
        #expect(box.maxY < point.y)
        #expect(box.maxX < area.maxX)
    }

    @MainActor @Test func aHiddenPointerCanStillAskForApproval() {
        _ = NSApplication.shared
        let model = BuddyModel(initialPointer: CGPoint(x: 200, y: 170))
        model.visible = false
        model.requestConfirm(id: "review", summary: "Review a draft?", countdown: 10)
        let view = OverlayRootView(model: model, origin: .zero, size: CGSize(width: 640, height: 400))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        #expect(renderer.cgImage != nil)
        #expect(model.confirm?.id == "review")
        model.answerConfirm(false)
        #expect(model.confirm == nil)
    }
}
