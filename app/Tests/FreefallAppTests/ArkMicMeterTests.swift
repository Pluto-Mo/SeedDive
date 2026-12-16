import Foundation
import Testing
@testable import FreefallApp

/// No engine, microphone, session, or model. Each full packet is 40 ms.
@Suite struct ArkMicMeterTests {
    let quiet = Data(repeating: 0, count: 1920)
    let tone = Data(repeating: 32, count: 1920)

    @Test func noPacketsTimeOutButThirteenSecondsOfSilenceStayOpen() throws {
        let round = ArkMicRound(continuous: true, now: 0)
        #expect(!round.stalled(at: 2.49))
        #expect(round.stalled(at: 2.5))
        round.liveStarted(at: 0.1)
        for n in 1...325 {
            let t = Double(n) / 25
            let packet = try #require(round.receive(quiet, at: t))
            #expect(packet.level == 0 && ArkMicRound.bars(packet.level) == 0)
            #expect(!round.stalled(at: t))
        }
        #expect(!round.stalled(at: 15.49))
        #expect(round.stalled(at: 15.5))
    }

    @Test func onlyLivePacketsCapturedAfterAcknowledgementCanBeSent() throws {
        let round = ArkMicRound(continuous: true, now: 10)
        let early = try #require(round.receive(tone, at: 10.04))
        #expect(early.level > 0 && !early.send && !round.sentAudio)
        round.liveStarted(at: 10.2)
        // A queued callback can arrive on main after the handshake.
        #expect(round.receive(tone, at: 10.12)?.send == false)
        #expect(round.receive(tone, at: 10.24)?.send == true)
        #expect(round.receive(quiet, at: 10.28)?.send == true)  // trailing silence delimits speech
        let next = ArkMicRound(continuous: true, now: 11)
        #expect(next.receive(tone, at: 11.04)?.send == false)
        #expect(!next.sentAudio)
    }

    @Test func pushToTalkKeepsTheTailAndSkipsEmptyRecordings() {
        let round = ArkMicRound(continuous: false, now: 0)
        #expect(round.receive(quiet, at: 1)?.send == false)
        #expect(!round.sentAudio && !round.stalled(at: 3))
        #expect(round.receive(tone, at: 3.1)?.send == true)
        #expect(round.receive(Data([0, 0]), at: 3.12)?.send == true)
        #expect(round.sentAudio)
        let brief = ArkMicRound(continuous: false, now: 4)
        #expect(brief.receive(Data([1, 2]), at: 4.01)?.send == true)
    }

    @Test func invalidPacketsCannotKeepAStalledMicAlive() {
        let round = ArkMicRound(continuous: false, now: 0)
        #expect(round.receive(Data(), at: 2) == nil)
        #expect(round.receive(Data([1]), at: 2.3) == nil)
        #expect(round.stalled(at: 2.5) && !round.sentAudio)
    }

    @Test func meterTracksLatestPacketAndFitsFiveBars() throws {
        let round = ArkMicRound(continuous: true, now: 0)
        let loud = try #require(round.receive(Data(repeating: 127, count: 1920), at: 0.04))
        let normal = try #require(round.receive(Data(repeating: 2, count: 1920), at: 0.08))
        let silent = try #require(round.receive(quiet, at: 0.12))
        #expect(ArkMicRound.bars(loud.level) == 5)
        #expect((1...4).contains(ArkMicRound.bars(normal.level)))
        #expect(ArkMicRound.bars(silent.level) == 0)
    }
}
