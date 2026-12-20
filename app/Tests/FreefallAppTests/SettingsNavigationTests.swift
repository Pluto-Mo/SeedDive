import FreefallCore
import Testing
@testable import FreefallApp

@Test func SettingsNavigationKeepsLegacyDestinationsInFourSections() {
    typealias Pane = SettingsView.Pane
    #expect(Pane.sections == [.general, .models, .privacy, .about])
    #expect(Pane.allCases.allSatisfy { Pane.sections.contains($0.section) })
    #expect(Pane.shortcuts.section == .general)
    #expect(Pane.voice.section == .models)
    #expect(Pane.safety.section == .privacy)
    #expect(Pane.sections.allSatisfy { $0.section == $0 })
    #expect(Pane.sections.flatMap(\.destinations).map(\.rawValue) ==
            ["General", "Shortcuts", "Models", "Voice", "Privacy", "Safety", "About"])
    for pane in Pane.allCases {
        #expect(pane.destinations == pane.section.destinations)
    }
}

@MainActor
@Test func SettingsNavigationShowsOnlyTheSelectedSharingScope() {
    let state = onboardingState()
    state.captureMode = .app
    state.privateApp = "  "
    #expect(state.sharingScope == tr("请选择要共享的应用", "Choose an app to share"))
    state.privateApp = "Notes"
    #expect(state.sharingScope == tr("仅共享「Notes」", "Share only Notes"))
    state.captureMode = .screen
    #expect(state.sharingScope == tr("整个屏幕", "Entire screen"))
}
