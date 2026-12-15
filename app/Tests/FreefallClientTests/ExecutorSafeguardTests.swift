import Foundation
import Testing
@testable import FreefallClient
@testable import FreefallCore

/// Synthetic input and process identities only. No capture, live input or connection.
@Suite(.serialized) struct ExecutorSafeguardTests {
    @MainActor @Test func stopDropsAnActionAlreadyQueuedForExecution() throws {
        // Hold the worker until halt has invalidated this command. Even a dry
        // run must not record a click after we acknowledged the interruption.
        let stops: [(String, Int, (ClientSession) -> Void)] = [
            ("takeover", 1, { $0.userInput(.interrupt) }),
            ("stop button", 1, { $0.userStop() }),
            ("double Esc", 1, { $0.userInput(.killAll) }),
            ("brain paused", 0, { $0.handle(Envelope(type: EventType.labelUpdated, ts: 0, data: ["label": "Paused"])) }),
            ("interruption", 0, {
                $0.handle(Envelope(type: EventType.liveActivity, ts: 0, data: ["who": "user", "active": true, "interrupted": true]))
            }),
        ]
        for (name, expectedReplies, stop) in stops {
            var cfg = SessionConfig()
            cfg.mode = .dryRun
            cfg.captureEnabled = false
            let session = ClientSession(config: cfg)
            session.latest = Mapping(shotW: 100, shotH: 50,
                                     display: DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 100, heightPt: 50, scale: 1))
            let cmd = WireCommand(cmdID: "queued", line: "click 20 10", mode: "dry-run")
            let recorder = try #require(session.backend(for: cmd)?.poster as? RecordingPoster)
            let gate = DispatchSemaphore(value: 0)
            session.work.async { gate.wait() }
            session.queue = [cmd]
            session.pump()
            DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(50)) { gate.signal() }
            stop(session)
            #expect(recorder.log.isEmpty, "\(name)")
            #expect(session.inFlight == nil && session.queue.isEmpty && !session.busy, "\(name)")
            #expect(session.connection.sentEvents == expectedReplies, "\(name)")
        }
    }

    @Test func backgroundOpenRetargetsFollowingKeysWithoutActivating() throws {
        let ex = Executor(mode: .background, poster: RecordingPoster())
        ex.resolveOpen = { .app(path: "/Applications/\($0).app") }
        ex.performOpen = { _, activate in activate ? "unexpected activation" : nil }
        ex.runningPID = { $0 == "/Applications/First.app" ? 42 : 43 }
        #expect(ex.execute(.open(target: "First"), mapping: nil).ok)
        #expect(ex.lastPID == 42)
        #expect(ex.execute(.open(target: "Second"), mapping: nil).ok)
        try #require(ex.lastPID == 43)
        #expect(ex.targetPID(at: nil) == 43)
        #expect(ex.postedCount == 0)
    }
}
