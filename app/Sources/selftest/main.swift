// Engine, classifier, gesture and config checks. No hardware needed.
// Run: swift run selftest   (and: swift run -c release selftest)
import Foundation
import TouchMacCore

// not assert: it is compiled out of release builds
func check(_ ok: Bool, _ msg: @autoclosure () -> String, line: Int = #line) {
    guard !ok else { return }
    print("FAILED line \(line): \(msg())")
    exit(1)
}

var clock = 0.0
let dt = 1.0 / 400

func feed(_ engine: TapEngine, seconds: Double, spikeX: Double = 0, spikeSamples: Int = 0, noise: Double = 0) {
    let n = Int(seconds * 400)
    for i in 0..<n {
        clock += dt
        let ax = (i < spikeSamples ? spikeX : 0) + (i % 2 == 0 ? noise : -noise)
        engine.feedAccel(t: clock, x: ax, y: 0, z: 1)
        engine.feedGyro(t: clock, x: 0, y: 0, z: 0)
    }
}

func run(_ name: String, _ body: () -> Void) {
    body()
    print("ok \(name)")
}

func tapCounter(_ engine: TapEngine) -> () -> Int {
    var count = 0
    engine.onTap = { _ in count += 1 }
    return { count }
}

run("onset_detection") {
    var taps: [[Double]] = []
    let engine = TapEngine(thresholdG: 0.04)
    engine.onTap = { taps.append($0.vector) }
    feed(engine, seconds: 1.0)
    feed(engine, seconds: 0.6, spikeX: 0.5, spikeSamples: 8)
    feed(engine, seconds: 0.6, spikeX: 0.01, spikeSamples: 8)  // sub-threshold
    check(taps.count == 1, "expected 1 tap, got \(taps.count)")
    check(taps[0].count == TapFeature.count, "feature length \(taps[0].count)")
    check(taps[0][0] > 0.9, "spike on +x should dominate: \(taps[0])")
}

run("refractory_and_double_tap_spacing") {
    let engine = TapEngine(thresholdG: 0.04)
    let count = tapCounter(engine)
    feed(engine, seconds: 1.0)
    feed(engine, seconds: 0.1, spikeX: 0.5, spikeSamples: 8)
    feed(engine, seconds: 0.1, spikeX: 0.5, spikeSamples: 8)  // 100 ms later: desk ringing, ignored
    feed(engine, seconds: 0.6)
    check(count() == 1, "refractory failed: \(count()) taps")
    feed(engine, seconds: 0.2, spikeX: 0.5, spikeSamples: 8)
    feed(engine, seconds: 0.6, spikeX: 0.5, spikeSamples: 8)  // 200 ms later: a real double tap
    check(count() == 3, "double tap spacing lost a tap: \(count())")
}

run("gyro_stall") {
    let engine = TapEngine(thresholdG: 0.04)
    let count = tapCounter(engine)
    for _ in 0..<400 { clock += dt; engine.feedAccel(t: clock, x: 0, y: 0, z: 1) }
    for i in 0..<400 { clock += dt; engine.feedAccel(t: clock, x: i < 8 ? 0.5 : 0, y: 0, z: 1) }
    check(count() == 1, "gyro stall killed detection: \(count())")
}

run("adaptive_threshold") {
    // quiet desk: a modest tap fires
    let quiet = TapEngine(thresholdG: 0.04)
    let quietCount = tapCounter(quiet)
    feed(quiet, seconds: 3)
    feed(quiet, seconds: 0.6, spikeX: 0.06, spikeSamples: 8)
    check(quietCount() == 1, "adaptive blocked a tap on a quiet desk")
    check(quiet.effectiveThreshold == 0.04, "quiet threshold should stay at the floor")

    // noisy desk (constant 0.02 g buzz): the bar rises, the same modest bump is ignored
    let noisy = TapEngine(thresholdG: 0.04)
    let noisyCount = tapCounter(noisy)
    feed(noisy, seconds: 6, noise: 0.02)
    check(noisy.effectiveThreshold > 0.08, "noise floor did not raise the bar: \(noisy.effectiveThreshold)")
    feed(noisy, seconds: 0.6, spikeX: 0.06, spikeSamples: 8, noise: 0.02)
    check(noisyCount() == 0, "bump inside noise fired: \(noisyCount())")
    feed(noisy, seconds: 0.6, spikeX: 0.5, spikeSamples: 8, noise: 0.02)
    check(noisyCount() == 1, "a firm tap must still fire in noise")

    // adaptive off: fixed bar
    let fixed = TapEngine(thresholdG: 0.04, adaptive: false)
    feed(fixed, seconds: 6, noise: 0.02)
    check(fixed.effectiveThreshold == 0.04, "adaptive=false must keep the fixed threshold")
}

// MARK: streams that end the way they really do: late, in bursts, with the Mac moving

struct SplitMix: RandomNumberGenerator {  // seeded: every run sees the same data
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// 800 Hz, as the sensor. `signal` gives the acceleration on top of nothing: include gravity.
func play(_ engine: TapEngine, seconds: Double, _ signal: (Double) -> (Double, Double, Double)) {
    let start = clock
    while clock < start + seconds {
        clock += 1.0 / 800
        let s = signal(clock - start)
        engine.feedAccel(t: clock, x: s.0, y: s.1, z: s.2)
        engine.feedGyro(t: clock, x: 0, y: 0, z: 0)
    }
}

run("steady_vibration_is_not_taps") {
    // the first engine fired 66 phantom taps here in 10 s
    for (hz, g) in [(60.0, 0.05), (25, 0.08), (120, 0.2)] {
        let engine = TapEngine()
        let count = tapCounter(engine)
        play(engine, seconds: 1) { _ in (0, 0, 1) }
        play(engine, seconds: 10) { (g * sin(2 * .pi * hz * $0), g * cos(2 * .pi * hz * $0), 1) }
        check(count() == 0, "\(hz) Hz at \(g) g gave \(count()) taps")
        // and the engine still works when it stops
        play(engine, seconds: 8) { _ in (0, 0, 1) }
        feed(engine, seconds: 0.6, spikeX: 0.3, spikeSamples: 8)
        check(count() == 1, "deaf after the vibration: \(count())")
    }
}

run("moving_the_mac_is_not_taps") {
    let engine = TapEngine()
    let count = tapCounter(engine)
    play(engine, seconds: 1) { _ in (0, 0, 1) }
    play(engine, seconds: 1.5) { (sin(0.5 * $0), 0, cos(0.5 * $0)) }
    play(engine, seconds: 2) { _ in (sin(0.75), 0, cos(0.75)) }
    check(count() == 0, "a slow tilt gave \(count()) taps")
    // the stream stops (sleep, reconnect) and the Mac lies at another angle afterwards
    clock += 3
    play(engine, seconds: 2) { _ in (0.07, 0, 0.9975) }
    check(count() == 0, "a new angle after a pause gave \(count()) taps")
    feed(engine, seconds: 0.3)
    clock += 0.5  // a pause in the middle of nothing must not leave a tap half open
    feed(engine, seconds: 1)
    feed(engine, seconds: 0.6, spikeX: 0.3, spikeSamples: 8)
    check(count() == 1, "a tap after the pause was lost: \(count())")
}

/// A sensor stream that holds one recorded tap: an impulse that decays, in the direction of the tap's
/// feature, with its peak; plus the noise and the gyro rest bias measured on an M1 Pro.
let restBias = [-0.122, 0.183, -0.366]
func stream(of feature: [Double], at onset: Double, from start: Double, to end: Double, rng: inout SplitMix) -> [MotionSample] {
    let peak = pow(10, feature[6])
    let accel = Array(feature[0..<3]), gyro = Array(feature[3..<6])
    let length = accel.reduce(0) { $0 + $1 * $1 }.squareRoot()
    var out: [MotionSample] = []
    var t = start
    while t < end {
        t += 0.00125
        let age = t - onset + 1e-6  // the peak falls on a sample
        let shape = age >= 0 ? exp(-age / 0.012) : 0
        func n(_ s: Double) -> Double { Double.random(in: -s...s, using: &rng) }
        func a(_ i: Int) -> Double { accel[i] / length * peak * shape + n(0.0015) + (i == 2 ? 1 : 0) }
        func w(_ i: Int) -> Double { gyro[i] / length * peak * shape + restBias[i] + n(0.15) }
        out.append(MotionSample(isGyro: false, t: t, x: a(0), y: a(1), z: a(2)))
        out.append(MotionSample(isGyro: true, t: t, x: w(0), y: w(1), z: w(2)))
    }
    return out
}

/// Delivers the samples as the driver does: each sensor in its own bursts, 10 to `jitter` ms late.
func deliver(_ samples: [MotionSample], to engine: TapEngine, jitter: Double, rng: inout SplitMix, _ each: (Double) -> Void) {
    var bursts: [(at: Double, samples: [MotionSample])] = []
    for kind in [false, true] {
        var rest = samples.filter { $0.isGyro == kind }[...]
        var last = 0.0
        while !rest.isEmpty {
            let burst = rest.prefix(Int.random(in: 1...10, using: &rng))
            rest = rest.dropFirst(burst.count)
            last = max(last, burst.last!.t + Double.random(in: 0...jitter, using: &rng))  // a queue keeps its order
            bursts.append((last, Array(burst)))
        }
    }
    for burst in bursts.sorted(by: { $0.at < $1.at }) {
        for s in burst.samples {
            if s.isGyro { engine.feedGyro(t: s.t, x: s.x, y: s.y, z: s.z) } else { engine.feedAccel(t: s.t, x: s.x, y: s.y, z: s.z) }
        }
        each(burst.at)
    }
}

run("replay_real_taps_through_the_pipeline") {
    let zones = fixtureM1Pro.keys.sorted()
    let classifier = Classifier(samplesByZone: fixtureM1Pro)
    var rng = SplitMix(state: 7)
    var detected = 0, extra = 0, same = 0, total = 0, latencies: [Double] = [], onsetErrors: [Double] = []
    for round in 0..<20 {
        for zone in zones {
            for feature in fixtureM1Pro[zone]! {
                total += 1
                let engine = TapEngine()
                var got: [TapFeature] = []
                engine.onTap = { got.append($0) }
                let onset = 100.0 + Double(round)
                let samples = stream(of: feature, at: onset, from: onset - 0.5, to: onset + 0.5, rng: &rng)
                var known: Double?
                deliver(samples, to: engine, jitter: 0.03, rng: &rng) { if known == nil && !got.isEmpty { known = $0 } }
                extra += max(got.count - 1, 0)
                guard let tap = got.first, let known else { continue }
                detected += 1
                latencies.append(known - onset)
                onsetErrors.append(abs(tap.onset - onset))
                // the classifier must read the replayed tap as it reads the recorded one
                if classifier.nearest(tap.vector)?.zone == classifier.nearest(feature)?.zone { same += 1 }
            }
        }
    }
    latencies.sort()
    let p99 = latencies[latencies.count * 99 / 100] * 1000
    print(
        String(
            format:
                "   %d taps: %d detected, %d double-counted, %d read the same after the stream; known %.0f ms after the tap (median), %.0f ms (p99)",
            total, detected, extra, same, latencies[latencies.count / 2] * 1000, p99))
    check(detected == total, "missed \(total - detected) of \(total) taps")
    check(extra == 0, "\(extra) phantom taps")
    check(Double(same) / Double(total) >= 0.97, "the stream changed the zone of \(total - same) of \(total) taps")
    check(onsetErrors.max()! <= 0.005, "onset off by \(onsetErrors.max()! * 1000) ms")
    check(p99 <= 110, "a tap is known only after \(p99) ms")
}

run("gyro_rest_bias_is_removed") {
    // Six spots that turn the Mac in six directions, lightly: a peak of 1.5 deg/s, 0.05 g.
    let directions: [String: [Double]] = [
        "L1": [0.1, 0.8, 0.6], "L2": [0.3, 0.9, -0.3], "R1": [0.1, -0.8, -0.6], "R2": [0.3, -0.9, 0.3], "F1": [-0.9, 0.4, 0.2],
        "F2": [-0.9, -0.4, -0.2],
    ]
    var rng = SplitMix(state: 9)
    func tap(_ zone: String) -> [Double] {
        let engine = TapEngine()
        var got: [TapFeature] = []
        engine.onTap = { got.append($0) }
        let d = directions[zone]!.map { ($0 + Double.random(in: -0.15...0.15, using: &rng)) / 30 }  // 30: deg/s per g
        let strength = 0.05 * Double.random(in: 0.8...1.4, using: &rng)
        let accel: [Double] = [0, 0, 1.0 / 900]
        let feature: [Double] = accel + d + [log10(strength)]
        let samples = stream(of: feature, at: 5, from: 3, to: 5.5, rng: &rng)
        deliver(samples, to: engine, jitter: 0.02, rng: &rng) { _ in }
        check(got.count == 1, "\(zone): \(got.count) taps")
        return got[0].vector
    }
    let learned = directions.keys.sorted().map { z in (z, (0..<10).map { _ in tap(z) }) }
    let c = Classifier(samplesByZone: Dictionary(uniqueKeysWithValues: learned))
    var report = Classifier.Report()
    for z in directions.keys.sorted() { for _ in 0..<50 { report.add(truth: z, got: c.classify(tap(z))?.zone) } }
    let t = report.total
    print("   light synthetic taps: \(t.right) right, \(t.ignored) ignored, \(t.wrong) wrong of \(t.total)")
    check(t.wrong * 100 <= t.total && t.right * 100 >= t.total * 97, "\(t)")
}

run("late_delivery_changes_nothing") {
    var rng = SplitMix(state: 3)
    let samples = stream(of: fixtureM1Pro["R1"]![0], at: 10, from: 9, to: 11, rng: &rng)
    func result(_ jitter: Double, _ seed: UInt64) -> [TapFeature] {
        let engine = TapEngine()
        var got: [TapFeature] = []
        engine.onTap = { got.append($0) }
        var order = SplitMix(state: seed)
        deliver(samples, to: engine, jitter: jitter, rng: &order) { _ in }
        return got
    }
    let reference = result(0, 0)
    check(reference.count == 1, "no reference tap")
    for seed in 1...200 as ClosedRange<UInt64> {
        let got = result(0.06, seed)
        check(got.count == 1 && got[0].vector == reference[0].vector && got[0].onset == reference[0].onset, "seed \(seed): delivery changed the tap")
    }
}

run("engine_cost") {
    let engine = TapEngine()
    let start = ProcessInfo.processInfo.systemUptime
    play(engine, seconds: 60) { _ in (0, 0, 1) }
    let share = (ProcessInfo.processInfo.systemUptime - start) / 60 * 100
    print(String(format: "   %.3f%% of one core in real time", share))
    check(share < 5, "the engine needs \(share)% of a core")
}

// MARK: classifier

run("classifier_synthetic") {
    func sample(_ dir: [Double], mag: Double) -> [Double] {
        let n = (dir.reduce(0) { $0 + $1 * $1 }).squareRoot()
        return dir.map { $0 / n } + [log10(mag)]
    }
    var zones: [String: [[Double]]] = [:]
    zones["L1"] = (0..<8).map { _ in sample([1, 0.1, 0, 0, 0.2, 0], mag: 0.30) }
    zones["L2"] = (0..<8).map { _ in sample([1, 0.1, 0, 0, 0.2, 0], mag: 0.06) }  // same direction, weaker = farther
    zones["R1"] = (0..<8).map { _ in sample([-1, 0.1, 0, 0, -0.2, 0], mag: 0.30) }
    let c = Classifier(samplesByZone: zones)
    check(c.classify(sample([1, 0.1, 0, 0, 0.2, 0], mag: 0.28))?.zone == "L1", "L1")
    check(c.classify(sample([1, 0.1, 0, 0, 0.2, 0], mag: 0.07))?.zone == "L2", "L2")
    check(c.classify(sample([-1, 0.1, 0, 0, -0.2, 0], mag: 0.3))?.zone == "R1", "R1")
    check(c.classify(sample([0, 0, 1, 1, 0, 0], mag: 5.0)) == nil, "outlier should be rejected")
    check(c.classify(sample([1, 0.1, 0, 0, 0.2, 0], mag: 0.134)) == nil, "halfway between two zones should be ignored")
    check(c.classify([.nan, 0, 0, 0, 0, 0, 0]) == nil && c.classify([1]) == nil, "bad input must not match")
    check(Classifier(samplesByZone: [:]).classify([1]) == nil, "nothing learned, nothing matched")
    check(Classifier(samplesByZone: ["L1": zones["L1"]!]).classify(zones["L1"]![0])?.zone == "L1", "one zone alone")
}

run("real_taps_m1pro") {
    func test(_ name: String, _ zones: Set<String>, _ matching: Matching) -> Classifier.Report.Tally {
        let t = Classifier.crossValidate(fixtureM1Pro.filter { zones.contains($0.key) }, matching: matching)!.total
        print("   \(name), \(matching.rawValue): \(t.right) right, \(t.ignored) ignored, \(t.wrong) wrong of \(t.total)")
        return t
    }
    let six = Set(fixtureM1Pro.keys)
    for m in Matching.allCases { _ = test("six spots", six, m) }
    for m in Matching.allCases { _ = test("three spots", AppConfig.threeSpots, m) }
    // nearest neighbours (0.1) sent 10 of these 60 taps to the wrong zone and ignored none
    let balanced = test("six spots", six, .balanced), eager = test("six spots", six, .eager),
        three = test("three spots", AppConfig.threeSpots, .balanced)
    check(eager.right >= 50, "below the 50 of 60 that nearest neighbours reached: \(eager.right)")
    check(balanced.wrong <= 7, "too many wrong zones: \(balanced.wrong)")
    check(three.wrong <= 2 && three.right >= 27, "three spots must be reliable: \(three)")
    let pruned = fixtureM1Pro.mapValues { Classifier.pruneOutliers($0) }
    check(Classifier.crossValidate(pruned, matching: .balanced)!.total.rightShare >= balanced.rightShare, "pruning made real data worse")
    let report = Classifier.crossValidate(fixtureM1Pro, matching: .balanced)!
    check(report == Classifier.crossValidate(fixtureM1Pro, matching: .balanced)!, "the same taps must give the same report")
}

run("learns_from_the_users_own_taps") {
    var rng = SplitMix(state: 5)
    func r(_ s: Double) -> Double { Double.random(in: -s...s, using: &rng) }
    // two zones that differ only in which way the Mac moves first
    func taps(_ sign: Double, first: Double) -> [[Double]] {
        (0..<10).map { _ -> [Double] in
            let whole: [Double] = [0, 0, 0, 0.6, 0.5, -0.6]
            var v: [Double] = whole.map { $0 + r(0.05) }
            v.append(-1 + r(0.1))
            for i in 0..<18 { v.append((i < 4 ? sign * first : 0) + r(0.2)) }
            v.append(0.004 + r(0.003))
            v.append(0.2)
            return v
        }
    }
    let alike = ["L1": taps(1, first: 1), "R1": taps(-1, first: 1)]
    let c = Classifier(samplesByZone: alike)
    check(c.usesDetail && Classifier.crossValidate(alike, matching: .balanced)!.total.right >= 18, "the first movement should tell these apart")
    check(!Classifier(samplesByZone: fixtureM1Pro).usesDetail, "old calibrations have no details to use")

    // a hand set down on the desk: as strong as a tap and in the same direction, but it peaks late
    var hand = alike["L1"]![0]
    check(c.classify(hand)?.zone == "L1", "the tap itself")
    hand[TapFeature.riseIndex] = 0.035
    check(c.classify(hand) == nil && !c.isImpulse(hand), "a slow bump is no tap")

    // the threshold goes below the weakest real tap, not below the noise
    let t = Classifier.threshold(for: fixtureM1Pro)!
    let peaks = fixtureM1Pro.values.joined().map(TapFeature.peak)
    print(String(format: "   learned threshold %.3f g, weakest recorded tap %.3f g", t, peaks.min()!))
    check(t < peaks.min()! * 0.8 && t >= 0.015, "learned threshold \(t)")
    check(Classifier.threshold(for: [:]) == nil, "nothing to learn from")
}

run("check_order") {
    var rng = SplitMix(state: 1)
    for n in 1...6 {
        for _ in 0..<200 {
            let zones = (0..<n).map { "Z\($0)" }
            let order = checkOrder(zones: zones, each: 5, using: &rng)
            check(zones.allSatisfy { z in order.filter { $0 == z }.count == 5 }, "each zone five times")
            check(n == 1 || zip(order, order.dropFirst()).allSatisfy { $0 != $1 }, "a zone came twice in a row: \(order)")
        }
    }
}

run("prune_outliers") {
    let good = (0..<8).map { i in [1.0, 0.01 * Double(i), 0, 0, 0, 0, -1.0] }
    let slip = [0.0, 0, 1, 0, 0, 0, 0.5]  // a keystroke during calibration
    let kept = Classifier.pruneOutliers(good + [slip])
    check(kept.count == 8 && !kept.contains(slip), "outlier not removed: \(kept.count)")
    check(Classifier.pruneOutliers(Array(good.prefix(4)) + [slip]).count == 5, "sets at the 5-tap floor stay untouched")
}

run("tap_grouper") {
    var g = TapGrouper(gap: 0.45, delivery: 0.1)
    check(g.tap(zone: "A", onset: 0, wantsDouble: false) == [.single("A")], "no double action: fire at once")
    check(g.deadline == nil, "nothing waits")
    check(g.tap(zone: "B", onset: 1, wantsDouble: true) == [], "double-capable zone waits")
    check(g.flush(at: 1.5) == [], "a second tap that began in time may still be on its way")
    check(g.tap(zone: "B", onset: 1.45, wantsDouble: true) == [.double("B")], "second tap -> double")
    check(g.tap(zone: "B", onset: 2, wantsDouble: true) == [], "waits again")
    check(g.flush(at: g.deadline!) == [.single("B")], "deadline passed -> single")
    _ = g.tap(zone: "B", onset: 3, wantsDouble: true)
    check(g.tap(zone: "A", onset: 3.1, wantsDouble: false) == [.single("B"), .single("A")], "other zone releases pending")
    _ = g.tap(zone: "B", onset: 4, wantsDouble: true)
    g.reset()
    check(g.flush(at: 9) == [], "a paused tap must not fire later")
}

run("double_tap_every_spacing") {
    // Whole path, with each tap known 60 to 100 ms after it began and a timer that flushes on time.
    // the first version turned a double tap near the 0.45 s limit into two single taps.
    var rng = SplitMix(state: 11)
    for ms in stride(from: 160, through: 600, by: 5) {
        for _ in 0..<20 {
            let second = Double(ms) / 1000
            var g = TapGrouper()
            var fired = g.tap(zone: "A", onset: 0, wantsDouble: true)
            let known = second + Double.random(in: 0.06...0.1, using: &rng)
            if known >= g.deadline! { fired += g.flush(at: g.deadline!) }
            fired += g.tap(zone: "A", onset: second, wantsDouble: true)
            if let d = g.deadline { fired += g.flush(at: d) }
            let want: [TapGrouper.Gesture] = second <= g.gap ? [.double("A")] : [.single("A"), .single("A")]
            check(fired == want, "\(ms) ms apart gave \(fired)")
        }
    }
}

run("config_compat") {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("touchmac-selftest-\(getpid())")
    try? FileManager.default.removeItem(at: dir)
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("config.json")

    // v0.1.0 file: no adaptive/typing/doubleAction keys, one action from a future version
    let old = """
        {"thresholdG":0.05,"maxDistance":5,"zones":[
          {"id":"L1","name":"Left Near","action":{"openApp":{"_0":"/Applications/Safari.app"}},"samples":[[1,0,0,0,0,0,-1]]},
          {"id":"R1","name":"Right Near","action":{"teleport":{}},"samples":[[0,1,0,0,0,0,-1]]}]}
        """
    try! old.write(to: url, atomically: true, encoding: .utf8)
    let (cfg, warning) = AppConfig.load(from: url)
    check(warning == nil, "old file should load cleanly")
    check(cfg.thresholdG == 0.05 && cfg.adaptiveThreshold, "missing keys must take defaults")
    check(cfg.zones.first { $0.id == "L1" }?.samples.count == 1, "calibration lost on upgrade")
    check(cfg.zones.first { $0.id == "L1" }?.hasOldCalibration == true && cfg.trainingSet.isEmpty, "old features must not be compared with new ones")
    check(cfg.zones.first { $0.id == "L1" }?.action == .openApp("/Applications/Safari.app"), "action lost")
    check(cfg.zones.first { $0.id == "R1" }?.action == TapAction.none, "unknown action must fall back to none")
    check(cfg.zones.first { $0.id == "R1" }?.samples.count == 1, "unknown action must not drop samples")
    check(cfg.zones.count == 6, "default zones must be merged in")
    check(cfg.zones.allSatisfy(\.enabled) && cfg.matching == .balanced, "new keys must take defaults")
    check(cfg.zones.first { $0.id == "F1" }?.action == TapAction.none, "an old setup must not gain an action nobody chose")

    // hand-edited nonsense
    try! #"{"thresholdG":0,"matching":"psychic","zones":[]}"#.write(to: url, atomically: true, encoding: .utf8)
    let (odd, _) = AppConfig.load(from: url)
    check(odd.thresholdG == AppConfig.thresholdRange.lowerBound && odd.matching == .balanced, "out of range values must be corrected")

    // round trip
    var edited = cfg
    edited.zones[0].doubleAction = .shortcut("Focus")
    edited.zones[1].enabled = false
    var report = Classifier.Report()
    report.add(truth: "L1", got: "L2")
    edited.lastCheck = AccuracyCheck(date: Date(timeIntervalSinceReferenceDate: 1000), report: report)
    try! edited.save(to: url)
    check(AppConfig.load(from: url).0 == edited, "save/load round trip")

    // one broken spot: the file is kept aside with a warning, not silently replaced by empty spots
    try! #"{"zones":[{"id":"L1","name":"Mine","samples":[[1]]},{"name":"no id"}]}"#.write(to: url, atomically: true, encoding: .utf8)
    check(AppConfig.load(from: url).warning != nil && !FileManager.default.fileExists(atPath: url.path), "a broken spot erased the others")

    // corrupt file: moved aside, never overwritten
    try! "{ not json".write(to: url, atomically: true, encoding: .utf8)
    let (fresh, warn2) = AppConfig.load(from: url)
    check(warn2 != nil && fresh == AppConfig(), "corrupt file should warn and use defaults")
    let names = try! FileManager.default.contentsOfDirectory(atPath: dir.path)
    check(names.contains { $0.hasPrefix("config.broken-") }, "corrupt file was not backed up: \(names)")
}

run("action_kind_round_trip") {
    for kind in TapAction.Kind.allCases {
        let a = TapAction(kind: kind, text: "x")
        check(a.kind == kind, "kind round trip failed for \(kind)")
    }
    check(TapAction(kind: .shell, text: "  ") == TapAction.none, "empty text must give none")
}

run("sensor_wire") {
    var buf = [UInt8](repeating: 0, count: 3 * SensorWire.recordLen)
    let sent = [
        MotionSample(isGyro: false, t: 304_628.599_934, x: 0.5, y: -0.25, z: 1),
        MotionSample(isGyro: true, t: 304_628.601_184, x: 12.5, y: 0, z: -3),
        MotionSample(isGyro: false, t: 304_628.602_434, x: 0, y: 0, z: 1),
    ]
    buf.withUnsafeMutableBytes { raw in for (i, s) in sent.enumerated() { SensorWire.write(s, into: raw, at: i * SensorWire.recordLen) } }
    var got: [MotionSample] = []
    buf.withUnsafeBytes { SensorWire.decode($0, count: buf.count) { got.append($0) } }
    check(got.count == 3, "batch size: \(got.count)")
    for (s, g) in zip(sent, got) {
        check(s.isGyro == g.isGyro && s.t == g.t && s.x == g.x && s.y == g.y && s.z == g.z, "round trip mismatch: \(s) vs \(g)")
    }
    // a stream read can end mid-record: only whole records are decoded
    var partial = 0
    buf.withUnsafeBytes { SensorWire.decode($0, count: SensorWire.recordLen + 9) { _ in partial += 1 } }
    check(partial == 1, "half a record must not be decoded: \(partial)")
}

print("all pass")
