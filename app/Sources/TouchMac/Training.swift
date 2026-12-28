import Foundation
import TouchMacCore

/// A guided run at the desk. Both kinds are hands-free: each tap moves the run forward.
struct Training {
    enum Goal {
        case calibrate  // ten taps on each spot, to learn it
        case check  // single taps on spots in random order, to measure real accuracy
    }

    static let tapsPerZone = 10
    static let checksPerZone = 5

    let goal: Goal
    /// The spots to tap: one entry per zone for calibration, one per tap for a check.
    let steps: [String]
    var index = 0
    /// Taps on the current zone (calibration).
    var taps: [[Double]] = []
    var strayTaps = 0
    /// Taps that begin before this time do not count: the hand is moving to the next spot.
    var pausedUntil = 0.0
    var isPaused = false
    /// What the last check tap was read as; nil while no answer is showing.
    var answer: Answer?
    /// Check results so far, and the taps with their true zone.
    var report = Classifier.Report()
    var fresh: [(zone: String, vector: [Double])] = []

    enum Answer: Equatable { case right, wrong(String), ignored }

    /// The spot on screen: while an answer shows, still the one that was tapped.
    var shownZone: String? {
        let i = answer == nil ? index : index - 1
        return steps.indices.contains(i) ? steps[i] : nil
    }

    var zone: String? { steps.indices.contains(index) ? steps[index] : nil }
    var isFinished: Bool { index >= steps.count }

    static func calibration(of zones: [String]) -> Training { Training(goal: .calibrate, steps: zones) }

    static func check(of zones: [String]) -> Training {
        var rng = SystemRandomNumberGenerator()
        return Training(goal: .check, steps: checkOrder(zones: zones, each: checksPerZone, using: &rng))
    }
}
