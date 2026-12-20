import Testing
@testable import FreefallCore

private let noConsent = OnboardingFlow.Facts(consentCovered: false)
private let consent = OnboardingFlow.Facts(consentCovered: true)
private let allowed = OnboardingFlow.Facts(consentCovered: true, permissionsGranted: true)

/// One move, and whether it was allowed (#expect cannot call a mutating method).
private enum Move { case next, back, skip }

private func apply(_ f: inout OnboardingFlow, _ m: Move, _ facts: OnboardingFlow.Facts) -> Bool {
    switch m {
    case .next: return f.next(facts)
    case .back: return f.back()
    case .skip: return f.skip(facts)
    }
}

@Test func twoStepsWithSharingAndPermissionsTogether() {
    #expect(OnboardingTab.allCases == [.agent, .permissions])
    #expect(OnboardingStep.allCases.filter(\.isGate) == [.share, .permissions])
    #expect(OnboardingFlow().position == "Step 1 of 2")
    #expect(OnboardingFlow.walked(to: .share).position == "Step 2 of 2")
    for s in OnboardingStep.allCases { #expect(OnboardingStep(key: s.key) == s) }
    #expect(OnboardingStep(key: "welcome") == nil)
}

@Test func continueStopsAtTheDisclosureUntilConsent() {
    var f = OnboardingFlow()
    #expect(apply(&f, .next, noConsent) && f.step == .share)
    // However many times: no consent, no way forward.
    for _ in 0..<5 {
        let moved = apply(&f, .next, noConsent)
        #expect(!moved)
    }
    #expect(f.step == .share)
    #expect(!f.maySend(noConsent))
    #expect(apply(&f, .next, consent) && f.finished)
}

@Test func nothingCanBeSentBeforeConsentFromAnyPathOrStep() {
    // Every reachable state, by every move, without consent: sending stays
    // refused, nothing after the disclosure is entered, nothing finishes.
    for facts in [noConsent, OnboardingFlow.Facts(consentCovered: false, permissionsGranted: true)] {
        var frontier = [OnboardingFlow()]
        var visited: [OnboardingFlow] = []
        let moves: [Move] = [.next, .back, .skip]
        while let f = frontier.popLast() {
            if visited.contains(f) { continue }
            visited.append(f)
            #expect(!f.maySend(facts))
            #expect(f.step <= .share)
            #expect(!f.finished)
            for m in moves {
                var g = f
                if apply(&g, m, facts) { frontier.append(g) }
            }
        }
        #expect(visited.contains { $0.step == .share })
    }
}

@Test func skipNeverSkipsConsentOrThePermissionCheck() {
    var agent = OnboardingFlow()
    #expect(agent.skipTarget(noConsent) == .share)
    #expect(apply(&agent, .skip, noConsent) && agent.step == .share)
    #expect(!OnboardingFlow(step: .share).canSkip)
    #expect(!OnboardingFlow(step: .permissions).canSkip)
    var share = OnboardingFlow(step: .share)
    #expect(!apply(&share, .skip, consent) && share.step == .share)
    var f = OnboardingFlow()
    #expect(apply(&f, .skip, noConsent) && f.step == .share)
    #expect(f.seen == [.agent, .share, .permissions])
    #expect(!f.canSkip)
    #expect(!apply(&f, .skip, consent) && !f.finished)
    #expect(!apply(&f, .next, noConsent))
    #expect(apply(&f, .next, consent) && f.finished)
}

@Test func permissionsAndConsentAreIndependent() {
    for granted in [true, false] {
        let missing = OnboardingFlow.Facts(consentCovered: false, permissionsGranted: granted)
        let accepted = OnboardingFlow.Facts(consentCovered: true, permissionsGranted: granted)
        var f = OnboardingFlow()
        #expect(apply(&f, .next, missing))
        #expect(f.step == .share && f.seen.contains(.permissions))
        #expect(!apply(&f, .next, missing))
        #expect(!f.maySend(accepted))
        #expect(apply(&f, .next, accepted) && f.finished)
        #expect(f.maySend(accepted))
        #expect(!f.maySend(missing))
        for move in [Move.next, .back, .skip] { #expect(!apply(&f, move, accepted)) }
    }
}

@Test func directLegacyPagesCannotBypassEitherGate() {
    for step in [OnboardingStep.permissions, .voice, .practice] {
        var direct = OnboardingFlow(step: step)
        #expect(!direct.canFinish(allowed))
        #expect(!apply(&direct, .next, allowed))
        #expect(!apply(&direct, .skip, allowed))
        #expect(!direct.finished && !direct.maySend(allowed))
    }
}

@Test func changingTheAgentAfterConsentBlocksSendingUntilAskedAgain() {
    var f = OnboardingFlow()
    #expect(!apply(&f, .back, consent))
    #expect(apply(&f, .next, consent) && f.canFinish(consent))
    #expect(apply(&f, .back, consent) && f.step == .agent)
    #expect(!f.canFinish(consent))
    #expect(!f.canEnter(.practice, noConsent))
    #expect(!f.canEnter(.voice, noConsent))
    #expect(apply(&f, .skip, noConsent) && f.step == .share)
    #expect(!apply(&f, .next, noConsent))
    #expect(!f.maySend(noConsent))
    #expect(apply(&f, .next, consent) && f.finished)
    #expect(f.maySend(consent))
}

@Test func aRelaunchResumesWithoutAutomaticallyAcceptingOrFinishing() {
    for facts in [noConsent, consent, allowed] {
        for key in ["permissions", "share", "voice", "practice"] {
            let back = OnboardingFlow.resume(saved: key, facts)
            #expect(back.step == .share && back.step.tab == .permissions)
            #expect(back.seen == [.agent, .share, .permissions])
            #expect(!back.finished && !back.maySend(facts))
            #expect(back.canFinish(facts) == facts.consentCovered)
        }
    }
    #expect(OnboardingFlow.resume(saved: nil, consent).step == .agent)
    #expect(OnboardingFlow.resume(saved: "firstTry", consent).step == .agent)
}

@Test func permissionsFoldAllowedAndOpenTheFirstMissing() {
    #expect(PermissionFocus.rows([false, false, false]) == [.current, .waiting, .waiting])
    #expect(PermissionFocus.rows([true, false, false]) == [.done, .current, .waiting])
    #expect(PermissionFocus.rows([true, false, true]) == [.done, .current, .done])
    #expect(PermissionFocus.rows([false, true, false]) == [.current, .done, .waiting])
    #expect(PermissionFocus.rows([true, true, false]) == [.done, .done, .current])  // e.g. microphone denied
    #expect(PermissionFocus.rows([true, true, true]) == [.done, .done, .done])
    // Every combination: at most one current, and it is the first missing one.
    for n in 0..<8 {
        let g = [n & 1 != 0, n & 2 != 0, n & 4 != 0]
        let rows = PermissionFocus.rows(g)
        #expect(rows.filter { $0 == .current }.count == (g.contains(false) ? 1 : 0))
        #expect(rows.firstIndex(of: .current) == g.firstIndex(of: false))
        #expect(zip(g, rows).allSatisfy { $0 == ($1 == .done) })
    }
}
