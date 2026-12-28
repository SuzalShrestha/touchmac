import SwiftUI
import TouchMacCore
import UniformTypeIdentifiers

/// Edits one spot. Every change applies at once, as in the inspectors of the Mac's own apps.
struct SpotInspector: View {
    @Environment(AppState.self) private var state
    let zone: ZoneConfig
    @State private var name: String

    init(zone: ZoneConfig) {
        self.zone = zone
        _name = State(initialValue: zone.name)
    }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name)
                    .onChange(of: name) {
                        let trimmed = name.trimmingCharacters(in: .whitespaces)
                        if !trimmed.isEmpty { state.update(zone.id) { $0.name = trimmed } }
                    }
            }
            Section("Tap") {
                ActionEditor(action: zone.action) { new in state.update(zone.id) { $0.action = new } }
            }
            Section("Double tap") {
                ActionEditor(action: zone.doubleAction) { new in state.update(zone.id) { $0.doubleAction = new } }
                if zone.doubleAction != .none { footnote("A single tap now waits half a second for a second one.") }
            }
            Section("Recognition") {
                if zone.isCalibrated {
                    LabeledContent("Learned from", value: "\(zone.samples.count) taps")
                    if let t = state.quality?.perZone[zone.id] {
                        LabeledContent("Recognized", value: "\(t.right) of \(t.total)")
                        if let other = t.confusedWith {
                            footnote(
                                "\(t.wrong) \(t.wrong == 1 ? "was" : "were") read as another spot, mostly \(state.zone(other).name). Move the two spots further apart, then calibrate both."
                            )
                        }
                    }
                } else {
                    footnote("TouchMac cannot feel this spot yet.")
                }
                HStack {
                    Button(zone.isCalibrated ? "Calibrate Again" : "Calibrate") { state.calibrate([zone.id]) }.disabled(!state.sensorAlive)
                    Spacer()
                    if state.activeZones.count > 1 {
                        Button("Remove Spot") { state.update(zone.id) { $0.enabled = false } }
                            .help("Fewer spots are easier to tell apart. Its action and calibration are kept.")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .controlSize(.regular)
    }

    private func footnote(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Picks an action. It reports the action only when it is complete, and says what is missing until then.
struct ActionEditor: View {
    @Environment(AppState.self) private var state
    let action: TapAction
    let change: (TapAction) -> Void
    @State private var kind: TapAction.Kind
    @State private var text: String
    @State private var refresh = 0

    init(action: TapAction, change: @escaping (TapAction) -> Void) {
        self.action = action
        self.change = change
        _kind = State(initialValue: action.kind)
        _text = State(initialValue: action.text)
    }

    private static let groups: [[TapAction.Kind]] = [
        [.none],
        [.openApp, .openURL, .shortcut, .shell],
        [.volumeUp, .volumeDown, .mute, .playPause, .nextTrack, .previousTrack],
        [.missionControl, .screenshot, .sleepDisplay],
    ]

    var body: some View {
        Picker("Action", selection: $kind) {
            ForEach(Self.groups, id: \.first) { group in
                Section { ForEach(group) { Text($0.rawValue).tag($0) } }
            }
        }
        .onChange(of: kind) {
            text = ""
            apply()
            if kind == .openApp { DispatchQueue.main.async { chooseApp() } }  // a modal panel must not run inside a view update
        }

        if kind == .openApp {
            HStack {
                if text.isEmpty {
                    Text("No app chosen").foregroundStyle(.secondary)
                } else {
                    ActionIcon(action: .openApp(text), size: 20)
                    Text(((text as NSString).lastPathComponent as NSString).deletingPathExtension).lineLimit(1)
                }
                Spacer()
                Button("Choose…", action: chooseApp)
            }
        } else if let placeholder = kind.placeholder {
            TextField(kind == .shell ? "Command" : kind == .openURL ? "Address" : "Name", text: $text, prompt: Text(placeholder))
                .font(kind == .shell ? .body.monospaced() : .body)
                .onChange(of: text) { apply() }
        }

        if let p = action.requiredPermission, !p.granted {
            HStack {
                Label("Needs \(p.title)", systemImage: "lock.fill").foregroundStyle(Color.caution)
                Spacer()
                Button("Grant…") { p.request() }
            }
            .id(refresh)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh += 1 }
        }

        if action != .none {
            Button("Try It") { state.run(action, from: "Try it") }
        }
    }

    private func apply() { change(TapAction(kind: kind, text: text)) }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseDirectories = false
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        text = url.path
        apply()
    }
}
