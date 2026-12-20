enum IslandSignal: String, CaseIterable {
    case idle, waking, listening, thinking, working, waiting, done, error
}

enum IslandFamily: String, CaseIterable {
    case rose, circle, ripple
}

struct IslandMotion: Equatable {
    struct Phase: Equatable {
        var speed: Double
        var spin: Double
        var trail: Double
        var guide: Double
        var petals: Int
    }

    var family: IslandFamily = .rose
    var thinking = Phase(speed: 60, spin: 0, trail: 0.28, guide: 1, petals: 3)
    var working = Phase(speed: 96, spin: 0.9, trail: 0.22, guide: 1, petals: 5)
    var waiting = Phase(speed: 26, spin: 0, trail: 0.42, guide: 0.6, petals: 2)

    var guideWidth = 2.8
    var guideTone = 0.16
    var headWidth = 5.2
    var fadePower = 1.6
    var widthPower = 1.1
    var morph = 0.52
    var fadeOut = 0.24
    var write = 0.42
    var markWidth = 4.8
    var shake = 1.6
    var particleCount = 36
}
