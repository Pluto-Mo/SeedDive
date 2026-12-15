import AVFoundation
import Testing
@testable import FreefallClient

/// Offline. Neither a real audio tap nor a permission dialog is needed.
@Suite struct MicrophoneStartTests {
    @Test func requiresAnExplicitRetryAfterTheFirstPermissionRequest() throws {
        var requests = 0
        #expect(throws: MicStreamer.StartError.requested) {
            try MicStreamer.requireAccess(.notDetermined) { requests += 1 }
        }
        for status in [AVAuthorizationStatus.denied, .restricted] {
            #expect(throws: MicStreamer.StartError.permission) {
                try MicStreamer.requireAccess(status) { requests += 1 }
            }
        }
        try MicStreamer.requireAccess(.authorized) { requests += 1 }
        #expect(requests == 1)
    }

    @Test func failedEngineStartRemovesTheTapAndDropsResidualAudioBeforeRetry() throws {
        struct DeviceLost: Error {}
        let mic = MicStreamer()
        mic.converter = PCMConverter(from: PCMConverter.outputFormat)
        _ = mic.chunker.push([1, 2, 3])
        var removals = 0
        #expect(throws: DeviceLost.self) {
            try mic.startAfterTap(start: { throw DeviceLost() }, remove: { removals += 1 })
        }
        #expect(!mic.running && mic.converter == nil)
        #expect(mic.chunker.flush() == nil)
        #expect(removals == 1)
        try mic.startAfterTap(start: {}, remove: { removals += 1 })
        #expect(mic.running && removals == 1)
    }
}
