import Foundation
import Testing
@testable import FreefallApp

@Test func historyTimingReservesWaitingTimeInsideAct() {
    let step = Step(id: "1", line: "click", text: "Click", status: .done, see: 80, send: 40, think: 400,
                    act: 3250, app: 65, check: 155, waitedMs: 3000)
    let timing = HistoryTiming(step)
    #expect(timing.segments == [80, 40, 400, 250, 3000, 65, 155])
    #expect(timing.total == step.totalMs)
    #expect(timing.segments.reduce(0, +) == timing.total)
}

@Test func sparseOrInvalidTimingsStayBounded() {
    let unknown = Step(id: "1", line: "click", text: "Click", status: .waiting, see: -.infinity, send: -5,
                       think: .nan, act: 40, waitedMs: 120)
    let timing = HistoryTiming(unknown)
    #expect(timing.total == 40 && timing.waiting == 40)
    #expect(timing.segments == [0, 0, 0, 0, 40, 0, 0])
}
