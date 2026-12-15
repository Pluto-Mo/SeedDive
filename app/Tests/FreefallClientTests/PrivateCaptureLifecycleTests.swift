import Foundation
import Testing
@testable import FreefallClient
import FreefallCore

@MainActor @Suite struct PrivateCaptureLifecycleTests {
    private func offline(_ mode: CaptureMode = .app) -> ClientSession {
        var cfg = SessionConfig()
        cfg.captureEnabled = false
        cfg.captureMode = mode
        cfg.targetApp = "FixtureApp"
        let session = ClientSession(config: cfg)
        let task = URLSession(configuration: .ephemeral).webSocketTask(with: URL(string: "ws://127.0.0.1:1/v1/session")!)
        session.connection.urlSession(URLSession.shared, webSocketTask: task, didOpenWithProtocol: nil)
        return session
    }

    private func frame(_ n: UInt32) -> CapturedFrame {
        let area = DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 320, heightPt: 200, scale: 1)
        return CapturedFrame(jpeg: Data([0xff, 0xd8, 0xff, 0xd9]), seq: n, ts: 0, width: 320, height: 200,
                             display: area, cropped: true, windows: 1)
    }

    @Test func oneStallPerGapAndNoTimerAfterClose() {
        let s = offline()
        var seen: [String] = []
        s.events.error = { seen.append($0.code) }
        s.checkPrivateCapture(now: 12)
        #expect(seen.isEmpty)
        s.sendFrame(frame(17))
        s.checkPrivateCapture(now: s.clock.now() + 1)
        #expect(seen.isEmpty)
        s.checkPrivateCapture(now: s.clock.now() + 5)
        s.checkPrivateCapture(now: s.clock.now() + 6)
        #expect(seen == ["capture_stalled"])
        s.sendFrame(frame(18))
        s.checkPrivateCapture(now: s.clock.now() + 5)
        #expect(seen == ["capture_stalled", "capture_stalled"])
        s.sendFrame(frame(19))
        s.close()
        s.checkPrivateCapture(now: 120)
        #expect(seen.count == 2)
    }

    @Test func privateProcessExitRetiresTheCurrentAttemptOnlyOnce() {
        for mode in [CaptureMode.app, .screen] {
            let s = offline(mode)
            var seen: [String] = []
            s.events.error = { seen.append($0.code) }
            s.capturing = true
            s.capturer = ScreenCapturer(options: s.configCapture(), clock: s.clock) { _ in }
            s.sendFrame(frame(45))
            s.targetExited()
            s.targetExited()
            s.checkPrivateCapture(now: 12)
            #expect(seen == (mode == .app ? ["target_exited"] : []))
            s.close()
            s.targetExited()
            #expect(seen.count == (mode == .app ? 1 : 0))
        }
    }
}
