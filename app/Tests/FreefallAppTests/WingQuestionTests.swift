import AppKit
import FreefallCore
import Testing
@testable import FreefallClient
@testable import FreefallApp

/// No audio device, window server capture, input taps, account or network.
@MainActor
@Suite struct WingQuestionTests {
    private let a = CGPoint(x: -700, y: 100)
    private let b = CGPoint(x: -400, y: 300)
    private let mapping = Mapping(shotW: 400, shotH: 300,
        display: .init(id: 2, x: -800, y: 0, widthPt: 800, heightPt: 600, scale: 2))

    private func make(_ mode: InputMode = .guide, supports: Bool = true) throws -> (IslandSession, ClientSession) {
        _ = NSApplication.shared
        let state = onboardingState()
        state.quietSessions = true
        state.readPermissions = { .init(screenRecording: true, accessibility: true, microphone: .notAsked) }
        state.recordReadiness = { _ in }
        state.tasks = []
        state.mode = mode
        state.onboarded = true
        var config = SessionConfig()
        config.mode = mode
        config.captureMode = .screen
        config.captureEnabled = false
        config.inputTap = false
        let client = ClientSession(config: config)
        let packet = supports ? #"{"session":"wing","guide_points":true,"discard_audio":true}"# : #"{"session":"old"}"#
        let event = try JSONDecoder().decode(SessionCreated.self, from: Data(packet.utf8))
        #expect(client.created(event))
        client.latest = mapping
        client.lastFrameSeq = 17
        client.history.record(seq: 17, ts: 0, changedRect: nil)
        client.noteScreenFrame()
        state.session = client
        state.status = .connected
        let session = IslandSession(state: state)
        session.send(.invoke)
        return (session, client)
    }

    @Test func handMovementHasHysteresisAndReturningRetractsB() {
        var g = QuestionGesture(anchor: .zero)
        #expect(g.positions(at: .init(x: 20, y: 10)) == [.zero])
        #expect(g.positions(at: .init(x: 40, y: 0)).count == 2)
        #expect(g.positions(at: .init(x: 30, y: 0)).count == 2)
        #expect(g.positions(at: .init(x: 20, y: 0)) == [.zero])
    }

    @Test func privateGapsDisplayEdgesAndRecaptureNeverCreateReferences() {
        let epoch = UUID()
        typealias Surface = ClientSession.GuideSurface
        let windows = [CGRect(x: -800, y: 0, width: 200, height: 600),
                       CGRect(x: -500, y: 0, width: 300, height: 600)]
        let start = Surface(epoch: epoch, mapping: mapping, windows: windows, seq: 10)
        let end = Surface(epoch: epoch, mapping: mapping, windows: windows, seq: 10)
        #expect(end.references([a, b], startingOn: start)?.seq == 10)
        #expect(end.references([a, CGPoint(x: -560, y: 100)], startingOn: start) == nil)
        #expect(end.references([a, .zero], startingOn: start) == nil)
        #expect(end.references([a, a, b], startingOn: start) == nil)
        #expect(end.references([a], startingOn: Surface(epoch: UUID(), mapping: mapping, windows: windows, seq: 14)) == nil)
        #expect(end.references([b], startingOn: Surface(epoch: epoch, mapping: mapping, windows: [windows[0]], seq: 14)) == nil)
    }

    @Test func releaseUsesOnlyLatestSharedPixelsAndNoKeyboardOrClick() throws {
        let (session, client) = try make()
        defer { client.close() }
        var sent: [Envelope] = []
        client.connection.sentTap = { sent.append($0) }
        session.state.listening = true
        session.trackSpeech(from: a, on: client.guideSurface)
        #expect(session.pointCount == 1)
        session.state.overlay.followQuestion?(b)
        #expect(session.pointCount == 2)
        client.lastFrameSeq = 19
        client.history.record(seq: 19, ts: 1, changedRect: [])
        session.pointer = { self.b }
        session.send(.endSpeech)
        #expect(sent.map(\.type) == [EventType.inputAudioEnd])
        #expect(sent.first?.data["pointer"] == nil)
        struct End: Decodable { var guide_points: GuidePoints }
        let end = try #require(sent.first).payload(End.self)
        #expect(end.guide_points == GuidePoints(seq: 19, points: [.init(x: 50, y: 50), .init(x: 200, y: 150)]))
        #expect(session.state.overlay.model.questionPoints.isEmpty && session.pointCount == 0)
    }

    @Test func silentDragReplacesOnlyBAllowsCorrectionAndIsSingleUse() throws {
        let (session, client) = try make()
        defer { client.close() }
        var sent: [Envelope] = []
        client.connection.sentTap = { sent.append($0) }
        session.dragWing(to: a, ended: false)
        session.dragWing(to: a, ended: true)
        #expect(session.phase == .typing && session.pointCount == 1)
        session.dragWing(to: b, ended: true)
        session.dragWing(to: CGPoint(x: -250, y: 50), ended: true)
        #expect(session.pointCount == 2)
        session.removePoint()
        #expect(session.state.overlay.model.questionPoints == [a] && sent.isEmpty)
        session.dragWing(to: b, ended: true)
        session.state.draft = "这两处差在哪？"
        session.submit()
        #expect(sent.map(\.type) == [EventType.inputTextAppend])
        let message = try #require(sent.first).payload(InputTextAppend.self)
        #expect(message.guide_points?.points == [.init(x: 50, y: 50), .init(x: 200, y: 150)])
        #expect(session.pointCount == 0 && session.state.draft.isEmpty)
        #expect(!client.sendText("replay", replay: true, references: message.guide_points))
        client.sendText("new")
        #expect(try sent.last?.payload(InputTextAppend.self).guide_points == nil)
    }

    @Test func lostCaptureKeepsDraftAndDismissalClearsPins() throws {
        let (session, client) = try make()
        defer { client.close() }
        var sent: [Envelope] = []
        client.connection.sentTap = { sent.append($0) }
        session.dragWing(to: a, ended: true)
        session.send(.dismiss)
        #expect(session.pointCount == 0)
        session.send(.edit)
        session.state.draft = "这个"
        session.dragWing(to: a, ended: true)
        client.latest = nil
        session.submit()
        #expect(session.state.draft == "这个" && sent.isEmpty)
        #expect(session.pointCount == 0 && session.phase == .problem)
    }

    @Test func approvingNeverConsumesTheTalkKeyRelease() throws {
        let (session, client) = try make(.background)
        defer { client.close() }
        let overlay = session.state.overlay.model
        var answers: [Bool] = []
        overlay.onConfirm = { _, approved in answers.append(approved) }
        session.state.listening = true
        overlay.requestConfirm(id: "during", summary: "Wait", countdown: 20)
        var sent: [Envelope] = []
        client.connection.sentTap = { sent.append($0) }
        session.send(.endSpeech)
        #expect(!session.state.listening && answers.isEmpty && overlay.confirm != nil)
        #expect(session.phase == .approval)
        #expect(sent.map(\.type) == [EventType.inputAudioEnd])
        struct Cancel: Decodable { let discard: Bool }
        #expect(try sent.first?.payload(Cancel.self).discard == true)
    }

    @Test func scrollOrMissingHistoryInvalidatesAnchorsButNotUnrelatedChanges() throws {
        let (island, client) = try make()
        defer { client.close() }
        let start = try #require(client.guideSurface)
        func advance(_ seq: UInt32, _ change: [Int]?) throws -> ClientSession.GuideSurface {
            client.lastFrameSeq = seq
            client.history.record(seq: seq, ts: 1, changedRect: change)
            return try #require(client.guideSurface)
        }
        island.dragWing(to: a, ended: true)
        island.state.draft = "这个？"
        let elsewhere = try advance(18, [320, 280, 10, 10])
        #expect(elsewhere.references([a, b], startingOn: start) != nil)
        let movedB = try advance(19, [199, 150, 10, 10])
        #expect(movedB.references([a, b], startingOn: start) == nil)
        #expect(movedB.references([a, b], startingOn: start, anchored: 1) != nil)
        let movedA = try advance(20, [20, 40, 100, 80])
        #expect(movedA.references([a, b], startingOn: start, anchored: 1) == nil)
        island.submit()
        #expect(island.phase == .problem && island.state.draft == "这个？")
        let unknown = try advance(21, nil)
        #expect(unknown.references([a], startingOn: movedA) == nil)
        client.history.capacity = 1
        let evicted = try advance(22, [])
        #expect(evicted.references([a], startingOn: start) == nil)
    }

    @Test func connectedWithoutARecentFrameCannotOfferPointing() throws {
        let (island, client) = try make()
        defer { client.close() }
        #expect(island.canPoint)
        client.noteScreenFrame(at: Date(timeIntervalSinceNow: -90))
        #expect(!island.canPoint && client.guideSurface == nil)
        island.dragWing(to: a, ended: true)
        #expect(island.pointCount == 0 && island.phase == .ready)
        client.noteScreenFrame()
        #expect(island.canPoint)
        client.latest = nil
        #expect(!island.canPoint)
    }

    @Test func unsupportedModesAndOldServersDoNotOfferPointing() throws {
        for mode in InputMode.allCases {
            let (session, client) = try make(mode, supports: mode != .guide)
            defer { client.close() }
            #expect(!session.canPoint && client.guideSurface == nil)
            session.dragWing(to: a, ended: true)
            #expect(session.pointCount == 0)
        }
    }
}
