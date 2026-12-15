import FreefallCore
import Testing
@testable import FreefallApp

@Test func arkAccessAsksOnlyForThePermissionsInUse() {
    for mode in [InputMode.guide, .dryRun] {
        #expect(ArkAccess.missing(screen: true, accessibility: false, microphone: false, mode: mode, voice: false) == nil)
        #expect(ArkAccess.missing(screen: true, accessibility: false, microphone: false,
                                  mode: mode, voice: true) == "请先允许麦克风。")
    }
    for mode in [InputMode.background, .drive] {
        #expect(ArkAccess.missing(screen: true, accessibility: true, microphone: false, mode: mode, voice: false) == nil)
        #expect(ArkAccess.missing(screen: false, accessibility: false, microphone: false,
                                  mode: mode, voice: true) == "请先允许屏幕录制、辅助功能、麦克风。")
        #expect(ArkAccess.missing(screen: true, accessibility: false, microphone: true,
                                  mode: mode, voice: true) == "请先允许辅助功能。")
    }
}
