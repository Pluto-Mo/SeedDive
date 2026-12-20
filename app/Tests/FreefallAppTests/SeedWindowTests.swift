import AppKit
import FreefallCore
import SwiftUI
import Testing
@testable import FreefallApp

@MainActor
@Test func theChromeDoesNotChangeTheBrandedWindowSize() {
    _ = NSApplication.shared
    let state = onboardingState()
    let preview = OnboardingView(state: state, flow: .walked(to: .permissions), previewGrants: [true, true, true])
        .environment(\.onboardingStatic, true)
    let setup = AppWindows.window(preview)
    #expect(setup.frame.size == OnboardingView.size)
    #expect(setup.contentView?.bounds.size == setup.frame.size)
    AppWindows.replaceStep(preview, in: setup)
    #expect(setup.frame.size == OnboardingView.size)
    #expect(setup.contentView?.bounds.size == setup.frame.size)
    let settings = AppWindows.window(SettingsView(state: state).environment(\.onboardingStatic, true))
    #expect(settings.frame.size == CGSize(width: 862, height: 622))
    #expect(settings.contentView?.bounds.size == settings.frame.size)
    let history = AppWindows.window(HistoryView(state: state).environment(\.onboardingStatic, true))
    #expect(history.frame.size == CGSize(width: 976, height: 640))
    #expect(history.contentView?.bounds.size == history.frame.size)
    for window in [setup, settings, history] {
        #expect(!window.isVisible)
        #expect(window.titlebarAppearsTransparent)
        #expect(window.titleVisibility == .hidden)
        window.isReleasedWhenClosed = false
        window.close()
    }
}
