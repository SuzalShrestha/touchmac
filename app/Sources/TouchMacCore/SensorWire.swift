/// Stream format between touchmacd and the app over a Unix socket in /var/run
/// (only root can create it; each side checks the other's uid with getpeereid).
/// The stream is a sequence of 21-byte records: [kind 0=accel 1=gyro][t Float64][x][y][z Float32],
/// little-endian. `t` is the sensor's own time on the system-wide uptime clock, so batching and
/// delivery delay cannot distort a tap.
public enum SensorWire {
    // v2 in the name: an earlier helper speaks another format, and must not be read as this one
    public static let socketPath = "/var/run/com.sujal.touchmacd.v2.sock"
    public static let recordLen = 21

    public static func write(_ s: MotionSample, into raw: UnsafeMutableRawBufferPointer, at o: Int) {
        raw[o] = s.isGyro ? 1 : 0
        raw.storeBytes(of: s.t.bitPattern.littleEndian, toByteOffset: o + 1, as: UInt64.self)
        for (i, v) in [s.x, s.y, s.z].enumerated() {
            raw.storeBytes(of: Float32(v).bitPattern.littleEndian, toByteOffset: o + 9 + i * 4, as: UInt32.self)
        }
    }

    /// Calls `sample` for each whole record in the first `n` bytes.
    public static func decode(_ raw: UnsafeRawBufferPointer, count n: Int, _ sample: (MotionSample) -> Void) {
        func f(_ off: Int) -> Double {
            Double(Float32(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: off, as: UInt32.self))))
        }
        for i in 0..<(n / recordLen) {
            let o = i * recordLen
            let t = Double(bitPattern: UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: o + 1, as: UInt64.self)))
            sample(MotionSample(isGyro: raw[o] == 1, t: t, x: f(o + 9), y: f(o + 13), z: f(o + 17)))
        }
    }
}
