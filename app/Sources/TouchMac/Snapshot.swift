import AppKit
import SwiftUI
import TouchMacCore

/// `TouchMac --snapshot <dir>` renders every screen to PNG files with demo data, then quits.
/// It never connects to the sensor and never writes the settings file.
/// Used to review the design and to make the README and website pictures.
@MainActor
enum Snapshot {
    static let directory: URL? = {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count else { return nil }
        return URL(fileURLWithPath: args[i + 1], isDirectory: true)
    }()

    static func run(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        UserDefaults.standard.register(defaults: ["onboarded": true])  // volatile: nothing is stored
        let state = AppState()
        let updater = Updater()
        for dark in [false, true] {
            func shot<V: View>(_ name: String, _ size: CGSize, settle: Double = 0.9, _ view: V) {
                capture(
                    view.environment(state).environment(updater), size: size, dark: dark, settle: settle,
                    to: dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
            }
            let window = CGSize(width: 1040, height: 720), guide = CGSize(width: 560, height: 560), settings = CGSize(width: 540, height: 620)

            state.config = AppConfig()
            state.sensor = .live
            state.source = .direct
            shot("desk-new", window, MainView())
            state.sensor = .needsHelper
            shot("desk-offline", window, MainView())
            state.sensor = .live
            fillDemo(state)
            shot("desk", window, MainView())
            state.flashZone = "R1"
            shot("desk-tap", window, MainView())
            state.flashZone = nil
            shot("editor", window, MainView(selected: "R1"))
            shot("desk-smallest", CGSize(width: 940, height: 640), MainView(selected: "L2"))
            shot("activity", window, MainView(page: .activity))
            let events = state.events
            state.events = []
            shot("activity-empty", window, MainView(page: .activity))
            state.events = events
            shot("menu", CGSize(width: 320, height: 250), MenuPanel().background(Color.surface))  // the real panel gets a system material
            for (name, tab) in [("general", SettingsView.Tab.general), ("detection", .detection), ("sensor", .sensor), ("updates", .updates)] {
                shot("settings-\(name)", settings, SettingsView(tab: tab))
            }
            for step in 0..<3 { shot("onboarding-\(step)", guide, OnboardingView(startAt: step) {}) }

            var run = Training.calibration(of: ["L2", "R2", "R1"])
            run.index = 2
            run.taps = Array(repeating: [0], count: 6)
            state.training = run
            shot("calibration", window, MainView())
            run.index = 3
            run.taps = []
            state.training = run
            shot("calibration-done", window, MainView())
            var check = Training.check(of: calibrationOrder)
            check.index = 1
            check.answer = .right
            state.training = check
            shot("check", window, MainView())
            for (i, id) in check.steps.enumerated() { check.report.add(truth: id, got: i == 7 ? nil : i == 12 ? (id == "R1" ? "R2" : "R1") : id) }
            check.answer = nil
            check.index = check.steps.count
            state.training = check
            shot("check-done", window, MainView())
            state.training = nil
        }
        exit(0)
    }

    private static func fillDemo(_ state: AppState) {
        let actions: [String: (TapAction, TapAction)] = [
            "L2": (.openApp("/Applications/Safari.app"), .none),
            "L1": (.mute, .none),
            "F1": (.missionControl, .none),
            "F2": (.openApp("/System/Applications/Notes.app"), .shortcut("Focus")),
            "R1": (.volumeUp, .none),
            "R2": (.volumeDown, .none),
        ]
        for (i, id) in calibrationOrder.enumerated() {
            state.update(id) { z in
                (z.action, z.doubleAction) = actions[id]!
                z.samples = (0..<10).map { _ in (0..<TapFeature.count).map { d in (d == i ? 1 : 0.15) + Double.random(in: -0.42...0.42) } }
            }
        }
        for i in 0..<SignalHistory.length {
            let tap = [40, 90, 91, 128].contains(i)
            state.signal.push(tap ? Double.random(in: 0.1...0.35) : Double.random(in: 0.002...0.006), threshold: 0.04, noise: 0.003)
        }
        state.events = []
        state.log(.error, "Right Far: Play / Pause needs the Accessibility permission. Grant it in Settings.", zone: "R2")
        state.log(.action, "Left Far → Open Safari", zone: "L2")
        state.log(.unmatched, "Ignored an unclear tap, closest to Front Left")
        state.log(.action, "Front Right, double tap → Shortcut: Focus", zone: "F2")
        state.log(.action, "Right Near → Volume up", zone: "R1")
    }

    private static func capture<V: View>(_ view: V, size: CGSize, dark: Bool, settle: Double, to url: URL) {
        let host = NSHostingView(rootView: view)
        host.sceneBridgingOptions = [.toolbars, .title]
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.setContentSize(size)
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(settle))  // let .task and animations run
        defer { window.close() }
        if host.fittingSize.height > size.height + 1 {
            print("warning: \(url.lastPathComponent) needs \(host.fittingSize.height) pt in a \(size.height) pt window")
        }
        // the window server's picture has the toolbar, lists and materials; it needs Screen Recording for the terminal
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l\(window.windowNumber)", url.path]
        try? FileManager.default.removeItem(at: url)
        try? p.run()
        p.waitUntilExit()
        if !FileManager.default.fileExists(atPath: url.path), let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
        print("wrote \(url.path)")
    }
}
