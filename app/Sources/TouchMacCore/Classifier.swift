import Foundation

/// Decides which zone a tap belongs to, or that it is not clear enough to act on.
///
/// Linear discriminant analysis: each zone is a Gaussian around the mean of its calibration taps,
/// with one shared, shrunken covariance. On the 60 recorded taps in the self-test it sends fewer taps
/// to the wrong zone than nearest neighbours did, and it gives a real confidence to reject by.
public struct Classifier {
    public struct Match {
        public let zone: String
        /// How sure we are that it is this zone and not another one, 0...1.
        public let confidence: Double
        /// Mahalanobis distance to the zone: how much it feels like any zone at all.
        public let distance: Double
    }

    public let matching: Matching
    private var zones: [(id: String, mean: [Double])] = []
    private var center: [Double] = []
    private var scale: [Double] = []
    private var precision: [[Double]] = []
    /// The slowest rise and the longest tail that the user's own taps had, with some room.
    private var maxRise = Double.infinity, maxTail = Double.infinity
    /// True when the detailed features tell this user's spots apart better than the seven basic ones.
    public private(set) var usesDetail = false
    /// Pulls the covariance towards a sphere; needed with only 5 to 10 taps per zone.
    private static let shrinkage = 0.3

    /// Learns the zones, with the detailed features only if they do better on these very taps.
    public init(samplesByZone: [String: [[Double]]], matching: Matching = .balanced) {
        self.init(samplesByZone: samplesByZone, matching: matching, dims: TapFeature.baseCount)
        guard samplesByZone.count > 1, samplesByZone.values.joined().allSatisfy({ $0.count >= TapFeature.count }) else { return }
        func score(_ dims: Int) -> Int {
            Self.crossValidate(samplesByZone, matching: .eager, dims: dims)?.total.right ?? 0
        }
        // strictly better by two taps: one can be luck
        if score(TapFeature.detailCount) >= score(TapFeature.baseCount) + 2 {
            self.init(samplesByZone: samplesByZone, matching: matching, dims: TapFeature.detailCount)
            usesDetail = true
        }
    }

    private init(samplesByZone: [String: [[Double]]], matching: Matching, dims: Int) {
        self.matching = matching
        let shapes = samplesByZone.values.joined().filter { $0.count >= TapFeature.count }
        if shapes.count == samplesByZone.values.joined().count, !shapes.isEmpty {
            maxRise = shapes.map { $0[TapFeature.riseIndex] }.max()! + 0.005
            maxTail = shapes.map { $0[TapFeature.tailIndex] }.max()! + 0.1
        }
        // sorted: a dictionary's order changes per launch, and results must not
        let groups = samplesByZone.mapValues { $0.filter { $0.count >= dims && $0.allSatisfy(\.isFinite) }.map { Array($0.prefix(dims)) } }
            .filter { !$0.value.isEmpty }.sorted { $0.key < $1.key }
        let all = groups.flatMap(\.value)
        guard !all.isEmpty else { return }

        func mean(_ rows: [[Double]]) -> [Double] {
            (0..<dims).map { d in rows.reduce(0) { $0 + $1[d] } / Double(rows.count) }
        }
        let center = mean(all)
        // small steps with plain types: the compiler of Xcode 16 gives up on longer expressions
        let scale = (0..<dims).map { d -> Double in
            let squares = all.reduce(0.0) { sum, row in
                let off = row[d] - center[d]
                return sum + off * off
            }
            return max((squares / Double(all.count)).squareRoot(), 1e-3)
        }
        func standardize(_ v: [Double]) -> [Double] { (0..<dims).map { (v[$0] - center[$0]) / scale[$0] } }

        var cov = [[Double]](repeating: [Double](repeating: 0, count: dims), count: dims)
        for (id, rows) in groups {
            let rows = rows.map(standardize), m = mean(rows)
            zones.append((id, m))
            for r in rows {
                for i in 0..<dims { for j in 0..<dims { cov[i][j] += (r[i] - m[i]) * (r[j] - m[j]) } }
            }
        }
        let freedom = Double(max(all.count - groups.count, 1))
        // the floor: nobody taps ten times exactly alike, so ten equal taps must not mean "nothing else"
        var trace = 0.0
        for i in 0..<dims { trace += cov[i][i] }
        let sphere = max(trace / freedom / Double(dims), 0.05)
        let keep = (1 - Self.shrinkage) / freedom
        for i in 0..<dims {
            for j in 0..<dims { cov[i][j] *= keep }
            cov[i][i] += Self.shrinkage * sphere
        }
        self.center = center
        self.scale = scale
        precision = Self.inverse(cov)
    }

    /// The nearest zone, however unclear.
    public func nearest(_ feature: [Double]) -> Match? {
        guard !zones.isEmpty, feature.count >= center.count, feature.allSatisfy(\.isFinite) else { return nil }
        let v = center.indices.map { (feature[$0] - center[$0]) / scale[$0] }
        let squared = zones.map { zone -> Double in
            let d: [Double] = v.indices.map { v[$0] - zone.mean[$0] }
            var sum = 0.0
            for i in d.indices { for j in d.indices { sum += d[i] * precision[i][j] * d[j] } }
            return sum
        }
        let best = squared.indices.min { squared[$0] < squared[$1] }!
        // distance grows with the number of features; the limits are for the seven basic ones
        let perDimension = Double(TapFeature.baseCount) / Double(center.count)
        let nearest = squared[best]
        var evidence = 0.0
        for s in squared { evidence += exp(-0.5 * (s - nearest)) }
        let distance = (max(nearest, 0) * perDimension).squareRoot()
        return Match(zone: zones[best].id, confidence: 1 / evidence, distance: distance)
    }

    /// The zone to act on, or nil when the tap is unclear: no action is better than the wrong one.
    public func classify(_ feature: [Double]) -> Match? {
        guard isImpulse(feature), let m = nearest(feature), m.confidence >= matching.minConfidence, m.distance <= matching.maxDistance
        else { return nil }
        return m
    }

    /// False for a bump that rises or fades more slowly than this user's taps: a hand set down, a push.
    public func isImpulse(_ feature: [Double]) -> Bool {
        guard feature.count >= TapFeature.count else { return true }
        return feature[TapFeature.riseIndex] <= maxRise && feature[TapFeature.tailIndex] <= maxTail
    }

    /// Gauss-Jordan. The matrix is symmetric positive definite, so no pivoting is needed.
    private static func inverse(_ m: [[Double]]) -> [[Double]] {
        let n = m.count
        var a = m
        var inv = (0..<n).map { i in (0..<n).map { $0 == i ? 1.0 : 0.0 } }
        for c in 0..<n {
            let p = a[c][c]
            for j in 0..<n { a[c][j] /= p; inv[c][j] /= p }
            for r in 0..<n where r != c {
                let f = a[r][c]
                for j in 0..<n { a[r][j] -= f * a[c][j]; inv[r][j] -= f * inv[c][j] }
            }
        }
        return inv
    }

    /// A threshold that lets through the weakest taps this user makes, with room to spare, and no more.
    /// Nil without taps.
    public static func threshold(for samplesByZone: [String: [[Double]]]) -> Double? {
        let peaks = samplesByZone.values.joined().filter { $0.count > 6 }.map(TapFeature.peak).sorted()
        guard !peaks.isEmpty else { return nil }
        return min(max(0.6 * peaks[peaks.count / 20], 0.015), 0.06)
    }

    // MARK: calibration quality

    /// How often taps with a known zone were recognized, ignored or sent to the wrong zone.
    public struct Report: Codable, Equatable {
        public struct Tally: Codable, Equatable {
            public var right = 0, wrong = 0, ignored = 0
            /// The zone these taps are most often mistaken for.
            public var confusedWith: String?
            public var total: Int { right + wrong + ignored }
            public var rightShare: Double { total == 0 ? 0 : Double(right) / Double(total) }
        }
        public private(set) var perZone: [String: Tally] = [:]
        private var mixups: [String: [String: Int]] = [:]

        public init() {}

        public mutating func add(truth: String, got: String?) {
            var t = perZone[truth] ?? Tally()
            if got == truth {
                t.right += 1
            } else if let got {
                t.wrong += 1
                mixups[truth, default: [:]][got, default: 0] += 1
                t.confusedWith = mixups[truth]!.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
            } else {
                t.ignored += 1
            }
            perZone[truth] = t
        }

        public var total: Tally {
            perZone.values.reduce(into: Tally()) {
                $0.right += $1.right; $0.wrong += $1.wrong; $0.ignored += $1.ignored
            }
        }
    }

    /// Leave-one-out test: classify every calibration tap against all the others.
    public static func crossValidate(_ samplesByZone: [String: [[Double]]], matching: Matching) -> Report? {
        let detail = Classifier(samplesByZone: samplesByZone, matching: matching).usesDetail
        return crossValidate(samplesByZone, matching: matching, dims: detail ? TapFeature.detailCount : TapFeature.baseCount)
    }

    private static func crossValidate(_ samplesByZone: [String: [[Double]]], matching: Matching, dims: Int) -> Report? {
        var report = Report()
        for (zone, list) in samplesByZone {
            for i in list.indices {
                var train = samplesByZone
                train[zone]!.remove(at: i)
                report.add(truth: zone, got: Classifier(samplesByZone: train, matching: matching, dims: dims).classify(list[i])?.zone)
            }
        }
        return report.total.total > 0 ? report : nil
    }

    /// Drops calibration taps far from the rest of their zone (a keystroke or a slip).
    /// A tap is an outlier when its median distance to the others is over 2.5x the typical one.
    public static func pruneOutliers(_ samples: [[Double]], keepAtLeast: Int = 5) -> [[Double]] {
        guard samples.count > keepAtLeast else { return samples }
        func median(_ v: [Double]) -> Double {
            let s = v.sorted()
            return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
        }
        func dist(_ a: [Double], _ b: [Double]) -> Double {
            zip(a, b).prefix(TapFeature.baseCount).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }.squareRoot()
        }
        let scores = samples.indices.map { i in
            median(samples.indices.filter { $0 != i }.map { dist(samples[i], samples[$0]) })
        }
        let cutoff = 2.5 * median(scores)
        guard cutoff > 0 else { return samples }
        let ranked = samples.indices.sorted { scores[$0] < scores[$1] }
        let keep = max(keepAtLeast, ranked.filter { scores[$0] <= cutoff }.count)
        return ranked.prefix(keep).sorted().map { samples[$0] }
    }
}
