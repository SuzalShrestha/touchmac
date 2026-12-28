import ServiceManagement
import SwiftUI
import TouchMacCore

struct SettingsView: View {
    enum Tab: Hashable { case general, detection, sensor, updates }
    @State var tab = Tab.general

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }.tag(Tab.general)
            DetectionSettings().tabItem { Label("Detection", systemImage: "waveform") }.tag(Tab.detection)
            SensorSettings().tabItem { Label("Sensor", systemImage: "sensor") }.tag(Tab.sensor)
            UpdateSettings().tabItem { Label("Updates", systemImage: "arrow.down.circle") }.tag(Tab.updates)
        }
        .frame(width: 540, height: 620)
    }
}

private extension View {
    func settingsForm() -> some View { formStyle(.grouped).scrollBounceBehavior(.basedOnSize) }
}

private struct GeneralSettings: View {
    @Environment(AppState.self) private var state
    @AppStorage("openWindowAtLaunch") private var openWindowAtLaunch = true
    @AppStorage("onboarded") private var onboarded = false
    @State private var confirmClear = false
    @State private var refresh = 0

    var body: some View {
        Form {
            Section {
                Toggle("Open TouchMac at login", isOn: Binding(get: { state.launchAtLogin }, set: { state.setLaunchAtLogin($0) }))
                Toggle("Show the window when TouchMac opens", isOn: $openWindowAtLaunch)
            }
            Section("Spots") {
                Picker("Layout", selection: layout) {
                    Text("Three, one per side").tag(3)
                    Text("All six").tag(6)
                    if layout.wrappedValue == 0 { Text("Custom").tag(0) }
                }
                Text("Three spots feel the most different, so TouchMac is right more often. Six give you more actions.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                ForEach(Permission.allCases) { p in
                    LabeledContent {
                        if p.granted { StatusLabel(kind: .good, text: "Granted") } else { Button("Grant…") { p.request() } }
                    } label: {
                        Text(p.title)
                        Text(p.purpose)
                    }
                }
                .id(refresh)
            } header: {
                Text("Permissions")
            }
            Section {
                HStack {
                    Button("Show Welcome Guide") {
                        onboarded = false
                        state.openMainWindow?()
                    }
                    Button("Show Settings File") { NSWorkspace.shared.activateFileViewerSelecting([AppConfig.defaultURL]) }
                    Spacer()
                    Button("Clear Calibration…", role: .destructive) { confirmClear = true }
                }
            }
        }
        .settingsForm()
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh += 1
            state.launchAtLogin = SMAppService.mainApp.status == .enabled
        }
        .confirmationDialog("Clear the calibration of every spot?", isPresented: $confirmClear) {
            Button("Clear", role: .destructive) { state.clearCalibration(state.config.zones.map(\.id)) }
        } message: {
            Text("Your actions stay. You must calibrate again before TouchMac can feel your spots.")
        }
    }

    private var layout: Binding<Int> {
        Binding(
            get: {
                let on = Set(state.activeZones)
                return on == AppConfig.threeSpots ? 3 : on.count == calibrationOrder.count ? 6 : 0
            },
            set: { if $0 != 0 { state.useSpots($0 == 3 ? AppConfig.threeSpots : Set(calibrationOrder)) } })
    }
}

struct StatusLabel: View {
    let kind: StatusMark.Kind
    let text: String

    var body: some View {
        HStack(spacing: Space.xs) {
            StatusMark(kind: kind)
            Text(text)
        }
    }
}

private struct DetectionSettings: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        Form {
            Section {
                SignalTrace().frame(height: 96)
                Text("Tap the desk. A tap must reach past the dashed lines.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Feeling a tap") {
                Slider(value: $state.config.thresholdG, in: AppConfig.thresholdRange) {
                    Text("Tap strength")
                } minimumValueLabel: {
                    Text("Light").font(.caption)
                } maximumValueLabel: {
                    Text("Firm").font(.caption)
                }
                Toggle(isOn: $state.config.adaptiveThreshold) {
                    Text("Adapt to a noisy desk")
                    Text("Expects firmer taps while the desk vibrates.")
                }
                Toggle(isOn: $state.config.ignoreWhileTyping) {
                    Text("Ignore typing and clicking")
                    Text("Keys and the trackpad shake the MacBook too.")
                }
            }
            Section("Telling spots apart") {
                Picker("When a tap is unclear", selection: $state.config.matching) {
                    Text("Be careful").tag(Matching.careful)
                    Text("Balanced").tag(Matching.balanced)
                    Text("Always guess").tag(Matching.eager)
                }
                .pickerStyle(.segmented)
                Text(matchingHelp).font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Button("Restore Defaults") {
                    let d = AppConfig()
                    state.config.thresholdG = d.thresholdG
                    state.config.matching = d.matching
                    state.config.adaptiveThreshold = d.adaptiveThreshold
                    state.config.ignoreWhileTyping = d.ignoreWhileTyping
                }
            }
        }
        .settingsForm()
    }

    private var matchingHelp: String {
        let base: String
        switch state.config.matching {
        case .careful: base = "Acts only when it is nearly certain. Ignores more taps."
        case .balanced: base = "Ignores a tap that could be two spots."
        case .eager: base = "Acts on almost every tap, also when it could be another spot."
        }
        guard let t = state.quality?.total else { return base }
        return base + " With your calibration: \(t.right) right, \(t.ignored) ignored, \(t.wrong) wrong of \(t.total)."
    }
}

private struct SensorSettings: View {
    @Environment(AppState.self) private var state
    @State private var confirmUninstall = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Motion sensor") {
                    if state.sensorAlive {
                        StatusLabel(kind: .good, text: "Working")
                    } else if state.sensor == .starting {
                        StatusLabel(kind: .idle, text: "Starting…")
                    } else {
                        StatusLabel(kind: .bad, text: "Offline")
                    }
                }
                LabeledContent("Read by", value: state.source == .direct ? "TouchMac" : state.source == .helper ? "Sensor helper" : "–")
                if let problem = SensorProblem(state.sensor) {
                    Text(problem.title + ". " + problem.detail).font(.callout).foregroundStyle(.secondary)
                    SensorProblemButton()
                } else {
                    Button("Restart Sensor") { state.restartSensor() }
                }
            }
            if state.helperStatus != .notInstalled || state.sensor == .needsHelper {
                Section {
                    LabeledContent("Sensor helper", value: helperText)
                    HStack {
                        if state.helperStatus != .notInstalled {
                            Button("Reinstall…") { state.installHelper() }
                            Button("Uninstall…", role: .destructive) { confirmUninstall = true }
                        }
                        Spacer()
                        if state.helperBusy { ProgressView().controlSize(.small) }
                        Button("Show Log") { NSWorkspace.shared.open(URL(fileURLWithPath: Helper.logPath)) }
                            .disabled(!FileManager.default.fileExists(atPath: Helper.logPath))
                    }
                    .disabled(state.helperBusy)
                    if state.source == .direct {
                        Text("This macOS lets TouchMac read the sensor itself, so you can uninstall the helper.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section("Privacy") {
                Text("Motion data stays on this Mac. TouchMac uses it only to find taps, and does not store the raw signal.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .settingsForm()
        .confirmationDialog("Uninstall the sensor helper?", isPresented: $confirmUninstall) {
            Button("Uninstall", role: .destructive) { state.uninstallHelper() }
        } message: {
            Text(state.source == .direct ? "TouchMac does not need it on this Mac." : "TouchMac stops feeling taps until you install it again.")
        }
    }

    private var helperText: String {
        switch state.helperStatus {
        case .notInstalled: return "Not installed"
        case .outdated: return "Installed, older version"
        case .installed: return "Installed"
        }
    }
}

/// Sparkle settings. Local builds have no signing key, so they point to the releases page instead.
private struct UpdateSettings: View {
    @Environment(Updater.self) private var updater

    var body: some View {
        @Bindable var updater = updater
        Form {
            Section {
                LabeledContent {
                    if updater.isConfigured {
                        Button("Check Now") { updater.checkForUpdates() }.disabled(!updater.canCheck)
                    } else {
                        Link("Open Releases", destination: Updater.releasesURL)
                    }
                } label: {
                    Text(updater.pendingVersion.map { "TouchMac \($0) is available" } ?? "TouchMac \(Updater.currentVersion)")
                    if !updater.isConfigured {
                        Text("This build does not update itself.")
                    } else if let date = updater.lastCheck {
                        Text("Last checked \(date.formatted(.relative(presentation: .named)))")
                    }
                }
                if updater.isConfigured {
                    Toggle("Check for updates automatically", isOn: $updater.automaticallyChecks)
                    Toggle("Install updates automatically", isOn: $updater.automaticallyInstalls).disabled(!updater.automaticallyChecks)
                }
                Text("Updates come from GitHub and are installed only if their signature matches TouchMac's key.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("About") {
                Link("What's new", destination: Updater.releasesURL)
                Link("Source code", destination: URL(string: "https://github.com/SuzalShrestha/touchmac")!)
                Link("Report a problem", destination: URL(string: "https://github.com/SuzalShrestha/touchmac/issues/new/choose")!)
            }
        }
        .settingsForm()
    }
}
