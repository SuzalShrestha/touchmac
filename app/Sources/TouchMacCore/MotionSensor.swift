import Foundation
import IOKit
import IOKit.hid

public struct MotionSample {
    public let isGyro: Bool
    /// Seconds on the uptime clock (`ProcessInfo.systemUptime`), stamped by the sensor driver.
    public let t: Double
    public let x: Double, y: Double, z: Double  // g for accel, deg/s for gyro

    public init(isGyro: Bool, t: Double, x: Double, y: Double, z: Double) {
        self.isGyro = isGyro
        self.t = t
        self.x = x
        self.y = y
        self.z = z
    }
}

/// The hidden accelerometer and gyroscope of Apple Silicon MacBooks: two undocumented HID devices
/// behind the Sensor Processing Unit. Both the app and the root helper read them through this type.
/// macOS 27 lets any process open them; earlier versions want root, and then the helper does it.
///
/// Report format (reverse-engineered, same as macimu): 22-byte input reports at 800 Hz,
/// x/y/z int32 little-endian at offsets 6/10/14, Q16 fixed point.
public final class MotionSensor {
    public enum OpenError: Error {
        case noDevice  // this Mac has no such sensor
        case refused  // it is there, but this process may not open it
    }

    private static let vendorPage = 0xFF00, usageAccel = 3, usageGyro = 9
    private static let reportLen = 22, dataOffset = 6
    /// Samples come in bursts of about this length: 70 % less CPU than one wake-up per sample.
    private static let batchMicroseconds = 8000

    private static let secondsPerTick: Double = {
        var tb = mach_timebase_info()
        mach_timebase_info(&tb)
        return Double(tb.numer) / Double(tb.denom) / 1e9
    }()

    /// What the C callback needs; kept alive by `devices`.
    private final class Port {
        let isGyro: Bool
        let onSample: (MotionSample) -> Void
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 256)
        init(isGyro: Bool, onSample: @escaping (MotionSample) -> Void) {
            self.isGyro = isGyro
            self.onSample = onSample
        }
        deinit { buffer.deallocate() }
    }

    private var devices: [(device: IOHIDDevice, port: Port)] = []

    /// Opens both sensors. `onSample` runs on `queue` until `close()`.
    public init(queue: DispatchQueue, onSample: @escaping (MotionSample) -> Void) throws {
        Self.wake()
        var found = false
        Self.each("AppleSPUHIDDevice") { service, usage in
            found = true
            guard let device = IOHIDDeviceCreate(kCFAllocatorDefault, service), IOHIDDeviceOpen(device, 0) == kIOReturnSuccess else { return }
            let port = Port(isGyro: usage == Self.usageGyro, onSample: onSample)
            IOHIDDeviceRegisterInputReportWithTimeStampCallback(
                device, port.buffer, 256,
                { context, _, _, _, _, report, length, stamp in
                    guard length == MotionSensor.reportLen, let context else { return }
                    let port = Unmanaged<Port>.fromOpaque(context).takeUnretainedValue()
                    func axis(_ i: Int) -> Double {
                        var v: Int32 = 0
                        memcpy(&v, report + MotionSensor.dataOffset + 4 * i, 4)
                        return Double(Int32(littleEndian: v)) / 65536
                    }
                    let now = ProcessInfo.processInfo.systemUptime
                    let stamped = Double(stamp) * MotionSensor.secondsPerTick
                    // a driver that stamps with another clock would break every timing rule: use the arrival time then
                    let t = abs(now - stamped) < 1 ? stamped : now
                    port.onSample(MotionSample(isGyro: port.isGyro, t: t, x: axis(0), y: axis(1), z: axis(2)))
                }, Unmanaged.passUnretained(port).toOpaque())
            IOHIDDeviceSetDispatchQueue(device, queue)
            // the handler keeps the port alive until the cancel has run, so a late callback is safe
            IOHIDDeviceSetCancelHandler(device) { withExtendedLifetime(port) { _ = IOHIDDeviceClose(device, 0) } }
            IOHIDDeviceActivate(device)
            devices.append((device, port))
        }
        guard devices.contains(where: { !$0.port.isGyro }) else {  // a tap starts on the accelerometer
            close()
            throw found ? OpenError.refused : OpenError.noDevice
        }
    }

    public func close() {
        for d in devices { IOHIDDeviceCancel(d.device) }
        devices = []
    }

    deinit { close() }

    /// Asks the two motion drivers to report. They sleep until someone does.
    private static func wake() {
        each("AppleSPUHIDDriver") { service, _ in
            for (key, value) in [
                ("SensorPropertyReportingState", 1), ("SensorPropertyPowerState", 1), ("ReportInterval", 1000),
                ("BatchInterval", batchMicroseconds),
            ] {
                IORegistryEntrySetCFProperty(service, key as CFString, value as CFNumber)
            }
        }
    }

    /// True when this Mac has the motion sensor. Reading the registry needs no permission.
    public static let isPresent: Bool = {
        var found = false
        each("AppleSPUHIDDevice") { _, usage in if usage == usageAccel { found = true } }
        return found
    }()

    /// Visits the accelerometer and gyroscope services of one IOKit class.
    private static func each(_ className: String, _ body: (io_object_t, Int) -> Void) {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            func int(_ key: String) -> Int? {
                IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int
            }
            if int("PrimaryUsagePage") == vendorPage, let usage = int("PrimaryUsage"), usage == usageAccel || usage == usageGyro {
                body(service, usage)
            }
            IOObjectRelease(service)
        }
    }
}
