import AppKit
import TouchMacCore

/// Delivers motion samples from the sensor itself, or from the root helper where macOS wants root.
///
/// One source at a time, or every tap would count twice. `poll()` runs once a second and repairs
/// whatever broke: a stalled sensor, a helper that restarted, a Mac that woke up.
final class SensorClient {
    enum Source { case none, direct, helper }

    /// Runs on `queue`; touch the engine only from there.
    var onSample: ((MotionSample) -> Void)?
    let queue = DispatchQueue(label: "touchmac.sensor", qos: .userInteractive)

    // all below: `queue` only
    private var sensor: MotionSensor?
    private var fd: Int32 = -1
    private var socketSource: DispatchSourceRead?
    private var carry: [UInt8] = []  // bytes of a record split across reads
    private var lastSample = 0.0  // systemUptime
    private var openedAt = 0.0
    private var tryHelperNext = false
    private var refused = false

    private var now: Double { ProcessInfo.processInfo.systemUptime }
    /// No sample for this long: the source is dead. Also the time a new source gets to start.
    private static let stallSec = 2.0

    /// Opens a source if none delivers. Cheap; call about once a second.
    func poll() {
        queue.async { [self] in
            guard now - max(lastSample, openedAt) > Self.stallSec else { return }
            closeAll()
            // alternate, so a sensor that opens but stays silent still leaves room for the helper
            let helperFirst = tryHelperNext
            tryHelperNext.toggle()
            if helperFirst {
                if !openHelper() { openDirect() }
            } else {
                if !openDirect() { openHelper() }
            }
        }
    }

    /// Starts over now, for example after the Mac wakes up.
    func reopen() {
        queue.async { [self] in
            closeAll()
            lastSample = 0
            openedAt = 0
            tryHelperNext = false
        }
        poll()
    }

    /// Which source is delivering samples now.
    var source: Source {
        queue.sync {
            guard lastSample > 0, now - lastSample < 1.5 else { return .none }
            return sensor != nil ? .direct : .helper
        }
    }

    /// This macOS does not let the app open the sensor itself; the root helper can.
    var isRefused: Bool { queue.sync { refused } }

    private func receive(_ sample: MotionSample) {
        lastSample = now
        onSample?(sample)
    }

    private func closeAll() {
        sensor?.close()
        sensor = nil
        socketSource?.cancel()  // its cancel handler closes the fd
        socketSource = nil
        fd = -1
    }

    @discardableResult
    private func openDirect() -> Bool {
        do {
            sensor = try MotionSensor(queue: queue) { [weak self] in self?.receive($0) }
            refused = false
            openedAt = now
            return true
        } catch {
            refused = true
            return false
        }
    }

    /// The connection is accepted only if the peer is root: the socket sits in /var/run, which
    /// only root can write, so nobody else can pose as the helper and inject fake taps.
    @discardableResult
    private func openHelper() -> Bool {
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { return false }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { dst in
            SensorWire.socketPath.utf8CString.withUnsafeBytes {
                dst.copyMemory(from: UnsafeRawBufferPointer(rebasing: $0.prefix(dst.count - 1)))
            }
        }
        let ok =
            withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            } == 0
        var uid: uid_t = 1, gid: gid_t = 0
        guard ok, getpeereid(s, &uid, &gid) == 0, uid == 0 else {
            close(s)
            return false
        }
        var one: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(s, F_SETFL, O_NONBLOCK)
        fd = s
        carry = []
        openedAt = now
        let src = DispatchSource.makeReadSource(fileDescriptor: s, queue: queue)
        src.setEventHandler { [weak self] in self?.drain() }
        src.setCancelHandler { close(s) }
        src.resume()
        socketSource = src
        return true
    }

    private func drain() {
        var buf = [UInt8](repeating: 0, count: 8192)
        while fd >= 0 {
            let n = recv(fd, &buf, buf.count, 0)
            if n == 0 || (n < 0 && errno != EAGAIN && errno != EINTR) { return closeAll() }
            guard n > 0 else { return }
            let bytes = carry + buf[0..<n]
            let whole = bytes.count - bytes.count % SensorWire.recordLen
            bytes.withUnsafeBytes { raw in SensorWire.decode(raw, count: whole) { receive($0) } }
            carry = Array(bytes[whole...])
        }
    }
}
