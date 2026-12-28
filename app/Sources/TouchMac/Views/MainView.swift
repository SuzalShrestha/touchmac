import SwiftUI
import TouchMacCore

enum Page: String, CaseIterable, Identifiable {
    case desk = "Desk"
    case activity = "Activity"
    var id: Self { self }
}

struct MainView: View {
    @Environment(AppState.self) private var state
    @AppStorage("onboarded") private var onboarded = false
    @State private var page: Page
    @State private var selected: String?

    init(page: Page = .desk, selected: String? = nil) {
        _page = State(initialValue: page)
        _selected = State(initialValue: selected)
    }

    var body: some View {
        @Bindable var state = state
        Group {
            if state.training != nil {
                TrainingView().transition(.opacity)
            } else {
                switch page {
                case .desk: DeskView(selected: $selected)
                case .activity: ActivityView()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.canvas)
        .motion(Motion.move, value: state.training == nil)
        .inspector(isPresented: inspectorShown) {
            Group {
                if let selected { SpotInspector(zone: state.zone(selected)).id(selected) }
            }
            .inspectorColumnWidth(min: 290, ideal: 310, max: 380)
        }
        .navigationTitle("TouchMac")
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("View", selection: $page) {
                    ForEach(Page.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(state.training != nil)
            }
            ToolbarItem(placement: .primaryAction) { Spacer() }  // or the switches stick to the picker
            ToolbarItemGroup(placement: .primaryAction) {
                Toggle(isOn: $state.testMode) { Label("Test Mode", systemImage: "eye").labelStyle(.titleAndIcon) }
                    .help("Test mode: spots light up, but no action runs")
                Toggle(isOn: Binding(get: { !state.enabled }, set: { state.enabled = !$0 })) {
                    Label("Pause", systemImage: "pause").labelStyle(.titleAndIcon)
                }
                .help(state.enabled ? "Pause tap detection" : "Resume tap detection")
            }
        }
        .frame(minWidth: 940, minHeight: 640)
        .sheet(isPresented: Binding(get: { !onboarded }, set: { onboarded = !$0 })) {
            OnboardingView { onboarded = true }
        }
        .onChange(of: page) { selected = nil }
        .onChange(of: state.activeZones) { if let selected, !state.activeZones.contains(selected) { self.selected = nil } }
    }

    private var inspectorShown: Binding<Bool> {
        Binding(get: { selected != nil && page == .desk && state.training == nil }, set: { if !$0 { selected = nil } })
    }
}

// MARK: - Desk

struct DeskView: View {
    @Environment(AppState.self) private var state
    @Binding var selected: String?

    var body: some View {
        VStack(spacing: 0) {
            SetupBanner()
                .padding(.horizontal, Space.xl)
                .padding(.top, Space.l)
            GeometryReader { geo in
                // three columns: card, MacBook, card; the MacBook takes what the cards leave
                let gap = geo.size.width > 800 ? Space.xl : Space.m
                let card = min(max(geo.size.width * 0.2, 142), 200)
                let laptop = min(geo.size.width - 2 * card - 4 * gap, (geo.size.height - 130) / 0.74 * 0.86, 430)
                DeskMap(zones: Set(state.activeZones), laptopWidth: max(laptop, 200), spacing: gap) { id in
                    SpotCard(zone: state.zone(id), isSelected: selected == id) { selected = selected == id ? nil : id }
                        .frame(width: card)
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .motion(Motion.move, value: state.activeZones)
            StatusBar()
        }
        .contentShape(Rectangle())
        .onTapGesture { selected = nil }
    }
}

/// One spot: what a tap there does. A desk tap lights it, a click edits it.
struct SpotCard: View {
    @Environment(AppState.self) private var state
    let zone: ZoneConfig
    let isSelected: Bool
    let select: () -> Void
    @State private var hovering = false
    @State private var pulses = 0

    var body: some View {
        let lit = state.flashZone == zone.id
        let shape = RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
        Button(action: select) {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(spacing: Space.s) {
                    ActionIcon(action: zone.action, size: 28)
                    Spacer(minLength: 0)
                    if !zone.isCalibrated {
                        Text("Calibrate").font(.caption.weight(.medium)).foregroundStyle(Color.caution)
                    } else if zone.doubleAction != .none {
                        HStack(spacing: Space.xs) {
                            Text("2×").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            ActionIcon(action: zone.doubleAction, size: 20)
                        }
                        .help("Double tap: \(zone.doubleAction.label)")
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(zone.action.label).font(.body.weight(.semibold)).lineLimit(1)
                    Text(zone.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .padding(Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.surface, in: shape)
            .background(
                shape.fill(Color.black.opacity(0.001)).shadow(
                    color: .black.opacity(hovering ? 0.14 : 0.06), radius: hovering ? 9 : 4, y: hovering ? 4 : 2)
            )
            .overlay(shape.fill(Color.tap.opacity(lit ? 0.16 : 0)))
            .overlay(shape.strokeBorder(isSelected || lit ? Color.tap : Color.hairline, lineWidth: isSelected || lit ? 2 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .background { Ripple(shape: shape, trigger: pulses) }
        .scaleEffect(lit ? 0.97 : 1)
        .motion(Motion.tap, value: lit)
        .motion(Motion.quick, value: hovering)
        .onHover { hovering = $0 }
        .onChange(of: state.tapCount) { if state.flashZone == zone.id { pulses += 1 } }
        .accessibilityLabel("\(zone.name): \(zone.action.label)" + (zone.doubleAction == .none ? "" : ", double tap: \(zone.doubleAction.label)"))
        .accessibilityValue(zone.isCalibrated ? "" : "Not calibrated")
        .accessibilityHint("Edit this spot")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The app's own icon for "Open app", else a symbol.
struct ActionIcon: View {
    let action: TapAction
    var size: CGFloat = 28

    var body: some View {
        if case .openApp(let path) = action {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: size, height: size).accessibilityHidden(true)
        } else {
            SymbolTile(symbol: action.symbol, color: action == .none ? .secondary : .tap, size: size)
        }
    }
}

/// The one thing to do next, or nothing at all.
struct SetupBanner: View {
    @Environment(AppState.self) private var state
    @State private var refresh = 0

    var body: some View {
        Group {
            if let notice = state.notice {
                banner(.caution, notice, nil) { Button("Dismiss") { state.notice = nil } }
            } else if let problem = SensorProblem(state.sensor) {
                banner(.bad, problem.title, problem.detail) { SensorProblemButton() }
            } else if !state.uncalibrated.isEmpty {
                let all = state.uncalibrated.count == state.activeZones.count
                let old = state.uncalibrated.contains { state.zone($0).hasOldCalibration }
                banner(
                    old ? .caution : .idle,
                    old
                        ? "Calibrate again for better accuracy"
                        : all ? "Teach TouchMac your desk" : "\(state.uncalibrated.count) of your spots cannot be felt yet",
                    old
                        ? "TouchMac now reads taps in a more exact way, so your earlier calibration no longer fits. Your actions are kept."
                        : all
                            ? "Tap each spot ten times. It takes about \(state.activeZones.count > 3 ? "two minutes" : "a minute")."
                            : "Calibrate them to use them."
                ) {
                    Button("Calibrate") { state.calibrate(state.uncalibrated) }.primaryButton().disabled(!state.sensorAlive)
                }
            } else if let p = missingPermission {
                banner(.caution, "\(p.title) permission is off", p.purpose) { Button("Grant…") { p.request() } }
            } else if state.testMode {
                banner(.idle, "Test mode", "Tap the desk. Spots light up, but no action runs.") { Button("Turn Off") { state.testMode = false } }
            }
        }
        .motion(Motion.move, value: state.sensor)
        .id(refresh)  // permissions change outside the app: look again when the user comes back
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh += 1 }
    }

    private var missingPermission: Permission? {
        state.activeZones.map(state.zone).flatMap { [$0.action, $0.doubleAction] }.compactMap(\.requiredPermission).first { !$0.granted }
    }

    private func banner<B: View>(_ kind: StatusMark.Kind, _ title: String, _ detail: String?, @ViewBuilder button: () -> B) -> some View {
        HStack(spacing: Space.m) {
            StatusMark(kind: kind).font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                if let detail { Text(detail).font(.callout).foregroundStyle(.secondary) }
            }
            Spacer(minLength: Space.m)
            button()
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.m)
        .card()
        .accessibilityElement(children: .contain)
    }
}

/// Words for every way the sensor can fail, shared by the banner, the settings and the welcome guide.
struct SensorProblem {
    let title: String
    let detail: String

    init?(_ state: SensorState) {
        switch state {
        case .live, .starting: return nil
        case .unsupported:
            title = "This Mac has no supported motion sensor"
            detail = "TouchMac needs a MacBook with Apple silicon that has the built-in accelerometer."
        case .needsHelper:
            title = "Install the sensor helper"
            detail = "This version of macOS lets only the system read the motion sensor. A small helper does it. You enter your password once."
        case .helperOutdated:
            title = "Update the sensor helper"
            detail = "The installed helper belongs to an older TouchMac. You enter your password once."
        case .stalled:
            title = "No data from the motion sensor"
            detail = "TouchMac keeps trying. If this stays, restart the sensor, or restart your Mac."
        }
    }
}

struct SensorProblemButton: View {
    @Environment(AppState.self) private var state

    var body: some View {
        switch state.sensor {
        case .needsHelper: Button("Install Helper…") { state.installHelper() }.primaryButton().disabled(state.helperBusy)
        case .helperOutdated: Button("Update Helper…") { state.installHelper() }.primaryButton().disabled(state.helperBusy)
        case .stalled: Button("Restart Sensor") { state.restartSensor() }
        case .live, .starting, .unsupported: EmptyView()
        }
    }
}

/// Bottom line of the desk: is it listening, what does it feel, and how accurate is it.
struct StatusBar: View {
    @Environment(AppState.self) private var state

    var body: some View {
        HStack(spacing: Space.l) {
            ListeningLabel()
            SignalTrace(showsThreshold: false).frame(maxWidth: 150).frame(height: 26)
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.l) {
                    lastEvent; accuracyLabel
                }
                accuracyLabel
                Color.clear.frame(width: 0, height: 0)
            }
            Menu("Calibrate") {
                Button("All Spots") { state.calibrate(state.activeZones) }
                ForEach(state.activeZones, id: \.self) { id in Button(state.zone(id).name) { state.calibrate([id]) } }
            }
            .fixedSize()
            .disabled(!state.sensorAlive)
            Button("Check Accuracy") { state.checkAccuracy() }
                .fixedSize()
                .disabled(!state.sensorAlive || state.config.trainingSet.isEmpty)
                .help("Tap the spots you are shown, and see how many taps are read correctly")
        }
        .padding(.horizontal, Space.xl)
        .padding(.vertical, Space.m)
        .background(Color.surface)
        .overlay(alignment: .top) { Rectangle().fill(Color.hairline).frame(height: 1) }
    }

    private var lastEvent: some View {
        Text(state.events.first?.text ?? "").font(.callout).foregroundStyle(.secondary).lineLimit(1).fixedSize()
    }

    @ViewBuilder private var accuracyLabel: some View {
        if let summary = accuracy {
            Text(summary.text).font(.callout.weight(.medium).monospacedDigit()).help(summary.help).fixedSize()
        }
    }

    private var accuracy: (text: String, help: String)? {
        if let check = state.config.lastCheck {
            let t = check.report.total
            return (
                "\(t.right) of \(t.total) right",
                "Accuracy check, \(check.date.formatted(date: .abbreviated, time: .shortened)): \(t.right) right, \(t.ignored) ignored, \(t.wrong) wrong"
            )
        }
        guard let t = state.quality?.total, t.total > 0 else { return nil }
        return (
            "About \(Int((t.rightShare * 100).rounded()))% recognized",
            "An estimate from your calibration taps: \(t.right) right, \(t.ignored) ignored, \(t.wrong) wrong. Check Accuracy measures it with fresh taps."
        )
    }
}

struct ListeningLabel: View {
    @Environment(AppState.self) private var state

    var body: some View {
        HStack(spacing: Space.s) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(.callout.weight(.medium)).fixedSize()
        }
        .accessibilityElement(children: .combine)
    }

    private var text: String {
        switch state.sensor {
        case .live: return !state.enabled ? "Paused" : state.testMode ? "Test mode" : "Listening"
        case .starting: return "Starting…"
        default: return "Sensor offline"
        }
    }

    private var color: Color {
        switch state.sensor {
        case .live: return state.enabled ? .good : .secondary
        case .starting: return .secondary
        default: return .bad
        }
    }
}
