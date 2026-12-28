import SwiftUI

@main
struct TouchMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var state = AppState()
    @State private var updater = Updater()

    var body: some Scene {
        Window("TouchMac", id: "main") {
            MainView()
                .environment(state)
                .environment(updater)
                .tint(Color.tap)
        }
        .defaultSize(width: 1040, height: 720)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .appInfo) {
                if updater.isConfigured {
                    Button("Check for Updates…") { updater.checkForUpdates() }.disabled(!updater.canCheck)
                }
            }
            CommandMenu("Taps") {
                Button(state.enabled ? "Pause Detection" : "Resume Detection") { state.enabled.toggle() }.keyboardShortcut("p")
                Toggle("Test Mode", isOn: $state.testMode).keyboardShortcut("t")
                Divider()
                Button("Calibrate All Spots") { state.calibrate(state.activeZones) }.keyboardShortcut("k").disabled(!state.canTrain)
                Button("Check Accuracy") { state.checkAccuracy() }.keyboardShortcut("a", modifiers: [.command, .shift])
                    .disabled(!state.canTrain || state.config.trainingSet.isEmpty)
            }
        }

        Settings {
            SettingsView().environment(state).environment(updater).tint(Color.tap)
        }

        MenuBarExtra {
            MenuPanel().environment(state).environment(updater).tint(Color.tap)
        } label: {
            MenuBarIcon().environment(state)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var state: AppState? { AppState.current }

    func applicationWillFinishLaunching(_ notification: Notification) {
        if let dir = Snapshot.directory { Snapshot.run(to: dir) }
        // one copy only: two would run every action twice
        guard let id = Bundle.main.bundleIdentifier else { return }
        if let other = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { $0 != .current }) {
            other.activate()
            exit(0)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let center = NotificationCenter.default
        // a window is open: a normal app with a Dock icon and menus. None: only the menu bar icon.
        center.addObserver(forName: NSWindow.didBecomeMainNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { _ = NSApp.setActivationPolicy(.regular) }
        }
        center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let closing = note.object as? NSWindow, closing.isAppWindow else { return }
                // nobody can see the guide any more, and it would swallow every tap
                if closing.identifier?.rawValue.hasPrefix("main") == true { self?.state?.endTraining() }
                if !NSApp.windows.contains(where: { $0 != closing && $0.isVisible && $0.isAppWindow }) { NSApp.setActivationPolicy(.accessory) }
            }
        }
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "onboarded"), defaults.object(forKey: "openWindowAtLaunch") as? Bool == false {
            NSApp.windows.first { $0.isAppWindow }?.close()
        }
    }

    func applicationWillTerminate(_ notification: Notification) { state?.saveIfNeeded() }

    /// Double-clicking the app while it runs in the menu bar brings the window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { state?.openMainWindow?() }
        return true
    }

    /// Closing the window keeps TouchMac running in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

/// Always there, also when no window ever opened: so it provides the way to open one.
private struct MenuBarIcon: View {
    @Environment(AppState.self) private var state
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: state.enabled && state.sensorAlive ? "hand.tap.fill" : "hand.tap")
            .accessibilityLabel(state.enabled ? "TouchMac" : "TouchMac, paused")
            .onAppear {
                state.openMainWindow = {
                    openWindow(id: "main")
                    NSApp.activate()
                }
            }
    }
}

private extension NSWindow {
    /// The main or the settings window; not a sheet, a panel or the menu bar panel.
    var isAppWindow: Bool { canBecomeMain && sheetParent == nil && !(self is NSPanel) }
}
