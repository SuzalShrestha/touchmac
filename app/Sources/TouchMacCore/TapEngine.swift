import Foundation

/// What the engine measured of one tap.
///
/// `vector` holds, in this order:
/// -  0..<6   the summed impulse over the window (ax,ay,az,gx,gy,gz), normalized to length 1
/// -  6       log10 of the peak acceleration in g
/// -  7..<25  the same six sums for 0-10, 10-30 and 30-60 ms, accel and gyro each scaled by their peak:
///            which way the Mac moved first, before the ringing cancels it out
/// -  25      seconds from the start to the peak
/// -  26      how much is left at the end of the window, as a share of the peak
/// Calibrations made with 0.1 have only the first seven, and those still contain the gyroscope's rest
/// bias (see `TapEngine`), so they cannot be compared with new taps: `ZoneConfig.isCalibrated` is false.
public struct TapFeature {
    public static let baseCount = 7
    public static let detailCount = 25
    public static let riseIndex = 25, tailIndex = 26, count = 27
    public static func peak(_ vector: [Double]) -> Double { pow(10, vector[6]) }

    public let vector: [Double]
    /// When the tap began, on the sensor clock (seconds, same clock as `systemUptime`).
    public let onset: Double
    public init(vector: [Double], onset: Double) {
        self.vector = vector
        self.onset = onset
    }
}

/// Turns a time-stamped accel/gyro stream into tap features.
/// All timing comes from the sample times, so late or batched delivery changes nothing.
/// Not thread-safe: feed and configure it from one queue.
public final class TapEngine {
    public var onTap: ((TapFeature) -> Void)?
    public var thresholdG: Double
    /// Raise the onset threshold above `thresholdG` while background vibration is high
    /// (typing, fans, a moving train). It never drops below `thresholdG`.
    public var adaptive: Bool
    public let noiseFactor = 6.0
    public static let windowSec = 0.06
    /// Long enough to swallow desk ringing, short enough for a double tap.
    public static let refractorySec = 0.15
    private let gravityTau = 0.15
    private let noiseTau = 2.0
    /// The signal must stay under the threshold this long before a new tap can start:
    /// a steady vibration is one event, not a stream of taps.
    private let calmSec = 0.02
    /// A pause in the stream longer than this (sleep, reconnect) starts the engine afresh.
    private let gapSec = 0.25
    private let settleSec = 0.3
    /// How long a finished accel window waits for late gyro samples.
    private let gyroWaitSec = 0.5
    /// A tap is an impulse: it has died down by the end of its window. A steady push or a vibration has
    /// not. This limit only stops the clear cases; the classifier learns a tighter one from calibration.
    private let maxTail = 0.85
    private let tailSec = 0.015
    /// A tap stands out from the moments before it; the tail of a bump does not.
    private let minContrast = 2.5
    private let recentTau = 0.02

    /// Slow average of the dynamic magnitude between taps.
    public private(set) var noiseFloor = 0.0
    private var peakSinceRead = 0.0

    private var gravity = (x: 0.0, y: 0.0, z: 0.0)
    private var lastAccelT = -Double.infinity
    private var settledAt = 0.0
    private var calmSince: Double?
    private var armed = false
    private var onsetT: Double?
    private var lastFireOnset = -Double.infinity
    private var recent = 0.0  // mean magnitude of the last moments
    private var recentAtOnset = 0.0
    private var window: [(t: Double, x: Double, y: Double, z: Double, mag: Double)] = []
    private var accelDone = false
    /// Recent gyro samples. Batches of the two sensors arrive separately, so gyro data can
    /// arrive before the accel sample that starts the tap.
    private var gyro: [(t: Double, x: Double, y: Double, z: Double)] = []
    /// What the gyroscope reads while the Mac lies still: about 0.4 deg/s on an M1 Pro. Summed over a
    /// window it is larger than a light tap, and made all spots look alike before it was removed.
    /// Taken anew for each tap, from the quiet samples of the 0.4 s before it.
    private var gyroBias = (x: 0.0, y: 0.0, z: 0.0)
    private let biasSec = 0.4

    public init(thresholdG: Double = AppConfig().thresholdG, adaptive: Bool = true) {
        self.thresholdG = thresholdG
        self.adaptive = adaptive
    }

    public var effectiveThreshold: Double {
        adaptive ? max(thresholdG, noiseFactor * noiseFloor) : thresholdG
    }

    /// Highest dynamic magnitude since the previous call (for a live meter).
    public func readPeak() -> Double {
        defer { peakSinceRead = 0 }
        return peakSinceRead
    }

    private func restart(t: Double, x: Double, y: Double, z: Double) {
        gravity = (x, y, z)
        lastAccelT = t
        settledAt = t + settleSec
        onsetT = nil
        armed = false
        calmSince = nil
        recent = 0
        gyro.removeAll(keepingCapacity: true)
    }

    public func feedAccel(t: Double, x: Double, y: Double, z: Double) {
        guard x.isFinite, y.isFinite, z.isFinite, t.isFinite else { return }
        // first sample, a gap, or a new clock: the Mac may have moved, so the old gravity is wrong
        guard abs(t - lastAccelT) <= gapSec else { return restart(t: t, x: x, y: y, z: z) }
        let dt = t - lastAccelT
        guard dt > 0 else { return }  // a repeated sample
        lastAccelT = t
        // hold gravity still during a tap and its ringing, or the tap leaks into the
        // estimate and its slow recovery reads as a second, phantom tap
        if onsetT == nil && t - lastFireOnset > Self.refractorySec {
            let a = dt / (gravityTau + dt)
            gravity.x += a * (x - gravity.x)
            gravity.y += a * (y - gravity.y)
            gravity.z += a * (z - gravity.z)
        }
        let dx = x - gravity.x, dy = y - gravity.y, dz = z - gravity.z
        let mag = (dx * dx + dy * dy + dz * dz).squareRoot()
        peakSinceRead = max(peakSinceRead, mag)

        if let onset = onsetT {
            if t <= onset + Self.windowSec {
                window.append((t, dx, dy, dz, mag))
            } else {
                accelDone = true
                finishIfReady(t)
            }
            return
        }

        defer { recent += dt / (recentTau + dt) * (mag - recent) }
        let sinceFire = t - lastFireOnset
        if mag <= effectiveThreshold {
            if calmSince == nil { calmSince = t }
            if t - calmSince! >= calmSec { armed = true }
        } else if armed, sinceFire > Self.refractorySec, t >= settledAt {
            onsetT = t
            armed = false
            calmSince = nil
            accelDone = false
            recentAtOnset = recent
            window.removeAll(keepingCapacity: true)
            window.append((t, dx, dy, dz, mag))
            return
        } else {
            armed = false
            calmSince = nil
        }
        if sinceFire > Self.refractorySec + Self.windowSec {
            // learn the background only between taps, so a tap never raises its own bar
            noiseFloor += dt / (noiseTau + dt) * (mag - noiseFloor)
        }
    }

    public func feedGyro(t: Double, x: Double, y: Double, z: Double) {
        guard x.isFinite, y.isFinite, z.isFinite, t.isFinite else { return }
        if let last = gyro.last, abs(t - last.t) > gapSec { gyro.removeAll(keepingCapacity: true) }
        gyro.append((t, x, y, z))
        // while a tap is open its samples must stay; otherwise 0.6 s of history is plenty
        if gyro.count > 1024 { gyro.removeFirst(gyro.count - 512) }
        if accelDone { finishIfReady(lastAccelT) }
    }

    private func finishIfReady(_ t: Double) {
        guard let onset = onsetT, accelDone else { return }
        let end = onset + Self.windowSec
        // gyro stream absent or stalled: finish on accel alone rather than dying silently
        let gyroLive = gyro.last.map { $0.t > onset - gapSec } ?? false
        if gyroLive, gyro.last!.t <= end, t < end + gyroWaitSec { return }
        let before = gyro.filter { $0.t < onset - 0.005 && $0.t > onset - biasSec && $0.t > lastFireOnset + Self.refractorySec }
        if before.count >= 40 {  // fewer right after another tap: its bias is still good
            var sum = (x: 0.0, y: 0.0, z: 0.0)
            for s in before { sum.x += s.x; sum.y += s.y; sum.z += s.z }
            let n = Double(before.count)
            gyroBias = (sum.x / n, sum.y / n, sum.z / n)
        }
        onsetT = nil
        accelDone = false
        lastFireOnset = onset
        guard let top = window.max(by: { $0.mag < $1.mag }), top.mag > 0 else { return }
        let last = window.filter { $0.t > end - tailSec }.map(\.mag)
        let tail = last.isEmpty ? 0 : last.reduce(0, +) / Double(last.count) / top.mag
        guard tail <= maxTail, top.mag >= minContrast * recentAtOnset else { return }

        let spin = gyro.filter { $0.t >= onset && $0.t <= end }
            .map { (t: $0.t, x: $0.x - gyroBias.x, y: $0.y - gyroBias.y, z: $0.z - gyroBias.z) }
        let topSpin = max(spin.map { ($0.x * $0.x + $0.y * $0.y + $0.z * $0.z).squareRoot() }.max() ?? 0, 1e-6)
        func sums(_ from: Double, _ to: Double) -> [Double] {
            var v = [Double](repeating: 0, count: 6)
            for s in window where s.t >= onset + from && s.t < onset + to { v[0] += s.x; v[1] += s.y; v[2] += s.z }
            for s in spin where s.t >= onset + from && s.t < onset + to { v[3] += s.x; v[4] += s.y; v[5] += s.z }
            return v
        }
        var v = sums(0, .infinity)
        let norm = v.reduce(0) { $0 + $1 * $1 }.squareRoot()
        if norm > 0 { v = v.map { $0 / norm } }
        v.append(log10(max(top.mag, 1e-6)))
        for (from, to) in [(0, 0.01), (0.01, 0.03), (0.03, .infinity)] {
            v += sums(from, to).enumerated().map { $0 < 3 ? $1 / top.mag : $1 / topSpin }
        }
        v += [top.t - onset, tail]
        onTap?(TapFeature(vector: v, onset: onset))
    }
}
