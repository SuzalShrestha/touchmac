// touchmacd — root helper, for macOS versions that let only root open the motion sensor.
// (Where the app can open the sensor itself, this helper is not needed and not installed.)
// It streams the accelerometer and gyroscope to the TouchMac app over a Unix socket in /var/run.
//
// Runs as a LaunchDaemon (installed by the app). launchd keeps one instance
// alive; this process exits on purpose when the stream stalls (after sleep,
// a driver reset) so launchd restarts it and the sensor is woken again.
//
// Security: the socket lives in /var/run, where only root can create it, so the
// app knows it talks to this helper (it also checks our uid is 0). We stream only
// to the console user (or root), checked with getpeereid: other accounts and
// processes cannot read the motion data, which can leak keystrokes. The check runs
// again every second, so a fast user switch cuts off the previous user's client.

import Foundation
import TouchMacCore

let stallSec = 5.0  // no reports this long: exit, launchd restarts us

func log(_ s: String) {
    let stamp = ISO8601DateFormatter().string(from: Date())
    FileHandle.standardError.write("\(stamp) touchmacd: \(s)\n".data(using: .utf8)!)
}

guard geteuid() == 0 else {
    log("needs root (SPU HID device is privileged)")
    exit(1)
}

// ---- socket: only the console user may connect ----
signal(SIGPIPE, SIG_IGN)
unlink(SensorWire.socketPath)
let listenFD = socket(AF_UNIX, SOCK_STREAM, 0)
var addr = sockaddr_un()
addr.sun_family = sa_family_t(AF_UNIX)
withUnsafeMutableBytes(of: &addr.sun_path) { dst in
    SensorWire.socketPath.utf8CString.withUnsafeBytes { dst.copyMemory(from: UnsafeRawBufferPointer(rebasing: $0.prefix(dst.count - 1))) }
}
let bound = withUnsafePointer(to: &addr) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listenFD, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
}
guard listenFD >= 0, bound == 0, listen(listenFD, 4) == 0 else {
    log("cannot open \(SensorWire.socketPath): \(String(cString: strerror(errno)))")
    exit(4)
}
chmod(SensorWire.socketPath, 0o666)  // anyone may knock; the uid check below decides

var clients: [(fd: Int32, uid: uid_t)] = []
var lastRefusedUID: uid_t?  // log each refused uid once, not every reconnect
var lastReport = CFAbsoluteTimeGetCurrent()

func consoleUID() -> uid_t? {
    var st = stat()
    return stat("/dev/console", &st) == 0 ? st.st_uid : nil
}

func mayRead(_ uid: uid_t) -> Bool { uid == 0 || uid == consoleUID() }

/// Fast user switching changes the console owner; a client accepted for the old user must not keep reading.
func dropStaleClients() {
    clients.removeAll { c in
        guard !mayRead(c.uid) else { return false }
        log("dropped client uid \(c.uid): no longer the console user")
        close(c.fd)
        return true
    }
}

let acceptSource = DispatchSource.makeReadSource(fileDescriptor: listenFD, queue: .main)
acceptSource.setEventHandler {
    let fd = accept(listenFD, nil, nil)
    guard fd >= 0 else { return }
    var uid: uid_t = 0, gid: gid_t = 0
    guard getpeereid(fd, &uid, &gid) == 0, mayRead(uid) else {
        if lastRefusedUID != uid { log("refused a client with uid \(uid) (not the console user)") }
        lastRefusedUID = uid
        close(fd)
        return
    }
    var big: Int32 = 256 * 1024
    setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &big, socklen_t(MemoryLayout<Int32>.size))
    _ = fcntl(fd, F_SETFL, O_NONBLOCK)
    clients.append((fd, uid))
}
acceptSource.resume()

// Samples go out in batches (16 records or 8 ms). Format: TouchMacCore/SensorWire.swift.
let recordLen = SensorWire.recordLen
let batchMax = 16
let batchAgeSec = 0.008
var batch = [UInt8](repeating: 0, count: recordLen * batchMax)
var batchCount = 0
var batchStart = 0.0

func send(_ sample: MotionSample) {
    let now = CFAbsoluteTimeGetCurrent()
    lastReport = now
    guard !clients.isEmpty else { batchCount = 0; return }
    if batchCount == 0 { batchStart = now }
    batch.withUnsafeMutableBytes { SensorWire.write(sample, into: $0, at: batchCount * recordLen) }
    batchCount += 1
    if batchCount == batchMax || now - batchStart >= batchAgeSec { flush() }
}

func flush() {
    let len = batchCount * recordLen
    clients.removeAll { c in
        let n = batch.withUnsafeBytes { Darwin.send(c.fd, $0.baseAddress, len, 0) }
        if n == len || (n < 0 && errno == EAGAIN) { return false }  // sent, or dropped whole: stream stays aligned
        close(c.fd)  // gone, or a partial write that would misalign records: the app reconnects
        return true
    }
    batchCount = 0
}

// ---- start ----
// At early boot the driver may not be matched yet: retry before giving up.
var sensor: MotionSensor?
for attempt in 1...6 where sensor == nil {
    do {
        sensor = try MotionSensor(queue: .main, onSample: send)
    } catch MotionSensor.OpenError.noDevice where attempt == 6 {
        log("no SPU accel/gyro devices on this Mac; exiting for good")
        exit(0)  // KeepAlive.SuccessfulExit=false: launchd will not restart a clean exit
    } catch {
        log("no sensor yet (attempt \(attempt)/6): \(error)")
        if attempt == 6 { exit(3) }  // it is there but would not open: let launchd retry
        sleep(5)
    }
}
lastReport = CFAbsoluteTimeGetCurrent()
log("streaming to \(SensorWire.socketPath) while the app is connected")

// ---- once a second: console-user check, stall watchdog ----
let timer = CFRunLoopTimerCreateWithHandler(kCFAllocatorDefault, CFAbsoluteTimeGetCurrent() + 1, 1, 0, 0) { _ in
    // ponytail: up to 1 s of samples can reach the old user after a switch; watch SCDynamicStore ConsoleUser if that matters
    dropStaleClients()
    let now = CFAbsoluteTimeGetCurrent()
    // ponytail: exit-and-restart is the whole sleep/stall recovery; add IOPM wake hooks if restarts prove slow
    if now - lastReport > stallSec {
        log("no reports for \(Int(now - lastReport)) s (sleep or driver reset); exiting so launchd restarts us")
        exit(2)
    }
}
CFRunLoopAddTimer(CFRunLoopGetCurrent(), timer, .defaultMode)
// the main queue drains inside the run loop
CFRunLoopRun()
