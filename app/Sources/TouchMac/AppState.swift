import AppKit
import Observation
import ServiceManagement
import SwiftUI
import TouchMacCore

/// Confined to `SensorClient.queue`: every feed and setting change runs there.
extension TapEngine: @unchecked Sendable {}

struct TapEvent: Identifiable {
    enum Kind { case action, unmatched, error, info }
    let id = UUID()
    let date = Date()
    let kind: Kind
    let text: String
    var zoneID: String?
}

/// Recent signal peaks for the live meter. Main thread only; not observed (the meter polls it).
final class SignalHistory {
    static let length = 150  // 6 s at 25 Hz
    private(set) var values = [Double](repeating: 0, count: length)
    private(set) var threshold = 0.04
    private(set) var noiseFloor = 0.0

    func push(_ v: Double, threshold: Double, noise: Double) {
        values.removeFirst()
        values.append(v)
        self.threshold = threshold
        noiseFloor = noise
    }
}

enum SensorState: Equatable {
    case starting
    case live
    case stalled  // it should work, but no data arrives
    case needsHelper  // this macOS lets only root open the sensor
    case helperOutdated
    case unsupported  // no such sensor in this Mac
}

@Observable @MainActor
final class AppState {
    var config: AppConfig {
        didSet { if config != oldValue { configChanged(from: oldValue) } }
    }
    var enabled = true {
        didSet { grouper.reset() }  // a tap from before the pause must not fire after it
    }
    var testMode = false
    var sensor = SensorState.starting
    var source = SensorClient.Source.none
    var helperStatus = Helper.status
    var helperBusy = false
    /// The zone that was just tapped. `tapCount` changes with each tap, also twice on the same zone.
    var flashZone: String?
    var tapCount = 0
    var events: [TapEvent] = []
    /// A problem the user should see until they dismiss it.
    var notice: String?
    /// Leave-one-out test over the calibration taps.
    var quality: Classifier.Report?
    var launchAtLogin = SMAppService.mainApp.status == .enabled
    var training: Training? {
        didSet { if training?.goal != oldValue?.goal { applyThreshold() } }
    }
    /// The welcome guide is open: taps are felt and counted, but run nothing.
    var isWelcoming = false
    var feltTaps = 0

    /// For the app delegate, which exists before any window does.
    @ObservationIgnored static weak var current: AppState?
    @ObservationIgnored let signal = SignalHistory()
    @ObservationIgnored var openMainWindow: (() -> Void)?
    @ObservationIgnored private let client = SensorClient()
    @ObservationIgnored private let engine: TapEngine
    @ObservationIgnored private var classifier: Classifier
    @ObservationIgnored private var grouper = TapGrouper()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var saveWork: DispatchWorkItem?
    @ObservationIgnored private var lastPoll = 0.0
    @ObservationIgnored private var waitingSince = ProcessInfo.processInfo.systemUptime
    @ObservationIgnored private var activity: NSObjectProtocol?

    init() {
        let (cfg, warning) = AppConfig.load()
        config = cfg
        notice = warning
        engine = TapEngine(thresholdG: cfg.thresholdG, adaptive: cfg.adaptiveThreshold)
        classifier = Classifier(samplesByZone: cfg.trainingSet, matching: cfg.matching)
        quality = Self.makeQuality(cfg)
        guard Snapshot.directory == nil else { return }  // demo data only: no sensor, no timers
        Self.current = self

        engine.onTap = { [weak self] tap in
            // read the input times here, at once: on a busy main thread a later keystroke could hide a real tap
            let typed = Self.userTypedOrClicked(around: tap.onset)
            DispatchQueue.main.async { self?.handleTap(tap, typed: typed) }
        }
        Self.wire(client, to: engine)

        // App Nap would slow the sensor queue and the timers of an app without a visible window
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Listening for taps on the desk")
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated {
                self?.waitingSince = ProcessInfo.processInfo.systemUptime
                self?.client.reopen()
            }
        }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(timer, forMode: .common)  // also while a menu is open
        self.timer = timer
        tick()
    }

    /// Non-isolated on purpose: this closure runs on the sensor queue, not the main actor.
    nonisolated private static func wire(_ client: SensorClient, to engine: TapEngine) {
        client.onSample = { s in
            if s.isGyro { engine.feedGyro(t: s.t, x: s.x, y: s.y, z: s.z) } else { engine.feedAccel(t: s.t, x: s.x, y: s.y, z: s.z) }
        }
    }

    // MARK: sensor

    private func tick() {
        client.poll()
        let source = client.source
        let next = sensorState(source)
        // assign only changes: each assignment redraws the views that read it
        if self.source != source { self.source = source }
        if sensor != next { sensor = next }
    }

    private func sensorState(_ source: SensorClient.Source) -> SensorState {
        guard MotionSensor.isPresent else { return .unsupported }
        let now = ProcessInfo.processInfo.systemUptime
        if source != .none {
            waitingSince = now
            return .live
        }
        if now - waitingSince < 5 { return .starting }
        let status = Helper.status
        if helperStatus != status { helperStatus = status }
        switch status {
        case .notInstalled: return client.isRefused ? .needsHelper : .stalled
        case .outdated: return .helperOutdated
        case .installed: return .stalled
        }
    }

    var sensorAlive: Bool { sensor == .live }

    func restartSensor() {
        waitingSince = ProcessInfo.processInfo.systemUptime
        sensor = .starting
        client.reopen()
    }

    /// Latest peak and threshold into the meter history, at most 25 times a second.
    func pollSignal() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastPoll > 0.038, Snapshot.directory == nil else { return }
        lastPoll = now
        let (peak, threshold, noise) = client.queue.sync { (engine.readPeak(), engine.effectiveThreshold, engine.noiseFloor) }
        signal.push(peak, threshold: threshold, noise: noise)
    }

    // MARK: settings

    private static func makeQuality(_ cfg: AppConfig) -> Classifier.Report? {
        cfg.trainingSet.count >= 2 ? Classifier.crossValidate(cfg.trainingSet, matching: cfg.matching) : nil
    }

    private func configChanged(from old: AppConfig) {
        applyThreshold()
        if config.matching != old.matching || config.trainingSet != old.trainingSet {
            classifier = Classifier(samplesByZone: config.trainingSet, matching: config.matching)
            quality = Self.makeQuality(config)
            // the last check measured other spots or another rule
            if config.lastCheck != nil, config.lastCheck == old.lastCheck { config.lastCheck = nil }
        }
        guard Snapshot.directory == nil else { return }  // demo data must not reach the real settings file
        // debounce: a slider drag changes the config dozens of times a second
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func applyThreshold() {
        let calibrating = training?.goal == .calibrate
        let threshold = calibrating ? min(config.thresholdG, AppConfig.calibrationThreshold) : config.thresholdG
        let adaptive = config.adaptiveThreshold
        client.queue.async { [engine] in
            engine.thresholdG = threshold
            engine.adaptive = adaptive
        }
    }

    private func save() {
        saveWork = nil
        do { try config.save() } catch { notice = "Could not save settings: \(error.localizedDescription)" }
    }

    /// Writes a change that still waits for the debounce, before the app quits.
    func saveIfNeeded() {
        guard let work = saveWork else { return }
        work.cancel()
        save()
    }

    func zone(_ id: String) -> ZoneConfig {
        config.zones.first { $0.id == id } ?? ZoneConfig(id: id, name: id)
    }

    func update(_ id: String, _ change: (inout ZoneConfig) -> Void) {
        if let i = config.zones.firstIndex(where: { $0.id == id }) { change(&config.zones[i]) }
    }

    /// Spots in use, in the order calibration walks through them.
    var activeZones: [String] { calibrationOrder.filter { zone($0).enabled } }
    var uncalibrated: [String] { activeZones.filter { !zone($0).isCalibrated } }

    func useSpots(_ ids: Set<String>) {
        var next = config
        for i in next.zones.indices { next.zones[i].enabled = ids.contains(next.zones[i].id) }
        config = next
    }

    // MARK: taps

    /// Keystrokes and trackpad clicks shake the chassis too. Reading idle time needs no permission.
    /// True when a key or button moved less than 0.35 s before the tap, or since it began.
    nonisolated static func userTypedOrClicked(around onset: Double) -> Bool {
        let types: [CGEventType] = [
            .keyDown, .keyUp, .flagsChanged, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown,
        ]
        let now = ProcessInfo.processInfo.systemUptime
        return types.contains { now - CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) > onset - 0.35 }
    }

    /// False while the screen is locked or another user is at the Mac: a tap must not run anything then.
    nonisolated static var sessionIsActive: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return session["CGSSessionScreenIsLocked"] as? Bool != true && session[kCGSessionOnConsoleKey as String] as? Bool != false
    }

    private func handleTap(_ tap: TapFeature, typed: Bool) {
        if training != nil {
            // a click on a button of the guide is never a training tap, whatever the setting says
            if !typed { trainingTap(tap) }
            return
        }
        if typed && config.ignoreWhileTyping { return }
        feltTaps += 1
        guard !isWelcoming else { return }
        guard enabled, Self.sessionIsActive else { return }
        guard !config.trainingSet.isEmpty else {
            return log(.unmatched, "Felt a tap. Calibrate your spots so that TouchMac knows where it was.")
        }
        guard let match = classifier.classify(tap.vector) else { return log(.unmatched, unclearText(tap)) }
        flash(match.zone)
        fire(grouper.tap(zone: match.zone, onset: tap.onset, wantsDouble: zone(match.zone).doubleAction != .none))
        if let deadline = grouper.deadline {
            DispatchQueue.main.asyncAfter(deadline: .now() + max(deadline - ProcessInfo.processInfo.systemUptime, 0) + 0.005) { [weak self] in
                guard let self else { return }
                self.fire(self.grouper.flush(at: ProcessInfo.processInfo.systemUptime))
            }
        }
    }

    private func unclearText(_ tap: TapFeature) -> String {
        guard classifier.isImpulse(tap.vector), let m = classifier.nearest(tap.vector), m.distance <= config.matching.maxDistance else {
            return "Ignored a bump that is not like any spot"
        }
        return "Ignored an unclear tap, closest to \(zone(m.zone).name)"
    }

    private func fire(_ gestures: [TapGrouper.Gesture]) {
        // a waiting single tap comes here half a second later: ask again
        guard enabled, training == nil, !isWelcoming, Self.sessionIsActive else { return }
        for gesture in gestures {
            let (z, action, name): (ZoneConfig, TapAction, String)
            switch gesture {
            case .single(let id): z = zone(id); action = z.action; name = z.name
            case .double(let id): z = zone(id); action = z.doubleAction; name = "\(z.name), double tap"
            }
            if testMode {
                log(.action, "\(name) → \(action.label) (test mode)", zone: z.id)
            } else {
                run(action, from: name, zone: z.id)
            }
        }
    }

    func run(_ action: TapAction, from name: String, zone: String? = nil) {
        ActionRunner.run(action) { [weak self] error in
            if let error {
                self?.log(.error, "\(name): \(error)", zone: zone)
            } else {
                self?.log(.action, "\(name) → \(action.label)", zone: zone)
            }
        }
    }

    private func flash(_ id: String) {
        tapCount += 1
        let count = tapCount
        flashZone = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            if self?.tapCount == count { self?.flashZone = nil }
        }
    }

    func log(_ kind: TapEvent.Kind, _ text: String, zone: String? = nil) {
        events.insert(TapEvent(kind: kind, text: text, zoneID: zone), at: 0)
        if events.count > 100 { events.removeLast() }
    }

    // MARK: calibration and accuracy check

    /// The guides take every tap, so only one of them may be open.
    var canTrain: Bool { sensorAlive && training == nil && !isWelcoming }

    func calibrate(_ zoneIDs: [String]) {
        guard !zoneIDs.isEmpty else { return }
        openMainWindow?()  // the menu can start this while only Settings is open
        grouper.reset()
        training = .calibration(of: zoneIDs)
        pauseTraining(1)  // the click that started it still rings
    }

    func checkAccuracy() {
        let zones = config.trainingSet.keys.sorted()
        guard !zones.isEmpty else { return }
        openMainWindow?()
        grouper.reset()
        training = .check(of: zones)
        pauseTraining(1)
    }

    /// Stops. Zones finished so far keep their new taps; an unfinished one keeps its old taps.
    func endTraining() { training = nil }

    func restartZone() {
        training?.taps = []
        pauseTraining(0.5)
    }

    private func pauseTraining(_ seconds: Double) {
        training?.pausedUntil = ProcessInfo.processInfo.systemUptime + seconds
        training?.isPaused = true
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            // a later pause may have replaced this one
            guard let self, let until = self.training?.pausedUntil, until <= ProcessInfo.processInfo.systemUptime + 0.01 else { return }
            self.training?.isPaused = false
            self.training?.answer = nil
        }
    }

    private func trainingTap(_ tap: TapFeature) {
        guard var run = training, let id = run.zone, tap.onset >= run.pausedUntil else { return }
        var pause = 0.0
        flash(id)
        switch run.goal {
        case .calibrate:
            run.taps.append(tap.vector)
            guard run.taps.count >= Training.tapsPerZone else { break }
            let kept = Classifier.pruneOutliers(run.taps)
            run.strayTaps += run.taps.count - kept.count
            run.taps = []
            run.index += 1
            pause = 1.6
            var next = config
            for i in next.zones.indices where next.zones[i].id == id { next.zones[i].samples = kept }
            next.lastCheck = nil  // it measured the old taps
            // the weakest tap decides how closely to listen; the user can still change it in Settings
            next.thresholdG = Classifier.threshold(for: next.trainingSet) ?? next.thresholdG
            config = next
        case .check:
            let got = classifier.classify(tap.vector)?.zone
            run.report.add(truth: id, got: got)
            run.fresh.append((id, tap.vector))
            run.answer = got == id ? .right : got.map { .wrong($0) } ?? .ignored
            run.index += 1
            pause = 0.9
            if run.isFinished { config.lastCheck = AccuracyCheck(date: Date(), report: run.report) }
        }
        training = run
        if pause > 0 { pauseTraining(pause) }
    }

    /// Adds the taps of a finished check to the calibration: more examples, tapped the way you really tap.
    func learnFromCheck() {
        guard let fresh = training?.fresh, !fresh.isEmpty else { return }
        var next = config
        for i in next.zones.indices {
            let new = fresh.filter { $0.zone == next.zones[i].id }.map(\.vector)
            // the newest 20 are enough, and keep the test over all taps fast
            next.zones[i].samples = Array((next.zones[i].samples + new).suffix(20))
        }
        next.lastCheck = nil
        config = next
        training = nil
        log(.info, "Added \(fresh.count) taps to the calibration.")
    }

    func clearCalibration(_ zoneIDs: [String]) {
        var next = config
        for i in next.zones.indices where zoneIDs.contains(next.zones[i].id) { next.zones[i].samples = [] }
        next.lastCheck = nil
        config = next
    }

    // MARK: helper, login item

    func installHelper() {
        helperBusy = true
        Helper.install { [weak self] in self?.helperDone($0, "Sensor helper installed. It starts with your Mac.") }
    }

    func uninstallHelper() {
        helperBusy = true
        Helper.uninstall { [weak self] in self?.helperDone($0, "Sensor helper removed.") }
    }

    private func helperDone(_ error: String?, _ success: String) {
        helperBusy = false
        helperStatus = Helper.status
        if let error {
            if error != "Cancelled." { notice = "Sensor helper: \(error)" }
        } else {
            log(.info, success)
            restartSensor()
        }
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            notice = "Launch at login: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}
