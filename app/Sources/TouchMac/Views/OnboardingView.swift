import SwiftUI
import TouchMacCore

/// First run: see the idea, feel a first tap, choose the spots, then calibrate.
struct OnboardingView: View {
    @Environment(AppState.self) private var state
    let done: () -> Void
    @State private var step: Int
    @State private var spots: Int?  // nil: keep the user's own layout
    @State private var tapsAtStart = 0

    init(startAt step: Int = 0, done: @escaping () -> Void) {
        self.done = done
        _step = State(initialValue: step)
    }

    private var felt: Bool { state.feltTaps > tapsAtStart }

    var body: some View {
        VStack(spacing: 0) {
            picture
                .frame(maxWidth: .infinity)
                .frame(height: 262)
                .background(Color.canvas)
                .overlay(alignment: .bottom) { Rectangle().fill(Color.hairline).frame(height: 1) }
            VStack(spacing: Space.s) {
                Text(title).font(.title.weight(.semibold))
                Text(detail).font(.title3).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if step == 1 { sensorStatus.padding(.top, Space.m) }
                if step == 2 { layoutChoice.padding(.top, Space.m) }
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, Space.xxl)
            .padding(.top, Space.xl)
            Spacer(minLength: 0)
            footer
        }
        .frame(width: 560, height: 560)
        .background(Color.surface)
        .onAppear {
            state.endTraining()
            state.isWelcoming = true
            // a new user starts with three; someone who comes back keeps what they have
            let isNew = state.config.zones.allSatisfy(\.samples.isEmpty)
            spots = isNew || Set(state.activeZones) == AppConfig.threeSpots ? 3 : state.activeZones.count == calibrationOrder.count ? 6 : nil
        }
        .onDisappear { state.isWelcoming = false }
        .motion(Motion.move, value: step)
        .motion(Motion.tap, value: felt)
    }

    @ViewBuilder private var picture: some View {
        switch step {
        case 0: DemoDesk(zones: Set(calibrationOrder))
        case 1: SignalTrace().frame(height: 130).padding(.horizontal, Space.xxl)
        default: DemoDesk(zones: spots == 3 ? AppConfig.threeSpots : spots == 6 ? Set(calibrationOrder) : Set(state.activeZones))
        }
    }

    private var title: String {
        switch step {
        case 0: return "Your desk is a set of buttons"
        case 1: return state.sensor == .unsupported ? "This Mac cannot feel taps" : felt ? "TouchMac felt that" : "Now tap your desk"
        default: return "How many spots?"
        }
    }

    private var detail: String {
        switch step {
        case 0:
            return
                "Tap the table beside your MacBook to open an app, change the volume or run a shortcut. The motion sensor inside your Mac feels the tap."
        case 1:
            return felt
                ? "That is all it takes."
                : SensorProblem(state.sensor)?.detail
                    ?? "Tap once with a finger, on the table beside your MacBook. Use about the strength of a knock."
        default: return "You can change this later. TouchMac now learns each spot from ten taps."
        }
    }

    @ViewBuilder private var sensorStatus: some View {
        if felt {
            StatusMark(kind: .good).font(.system(size: 34)).transition(.scale.combined(with: .opacity))
        } else if state.sensor == .starting {
            ProgressView().controlSize(.small)
        } else {
            SensorProblemButton().controlSize(.large)
        }
    }

    private var layoutChoice: some View {
        HStack(spacing: Space.m) {
            choice(3, "Three", "Right most often")
            choice(6, "Six", "More actions")
        }
    }

    private func choice(_ n: Int, _ title: String, _ detail: String) -> some View {
        let on = spots == n
        let shape = RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
        return Button {
            spots = n
        } label: {
            VStack(spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            .frame(width: 180)
            .padding(.vertical, Space.m)
            .background(on ? Color.tap.opacity(0.1) : .clear, in: shape)
            .overlay(shape.strokeBorder(on ? Color.tap : Color.hairline, lineWidth: on ? 2 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var footer: some View {
        HStack {
            if step > 0 { Button("Back") { step -= 1 } } else { Button("Not Now", action: done).keyboardShortcut(.cancelAction) }
            Spacer()
            HStack(spacing: 6) {
                ForEach(0..<3) { i in Circle().fill(i == step ? Color.tap : Color.primary.opacity(0.18)).frame(width: 7, height: 7) }
            }
            .accessibilityElement()
            .accessibilityLabel("Step \(step + 1) of 3")
            Spacer()
            switch step {
            case 0:
                Button("Continue") {
                    tapsAtStart = state.feltTaps
                    step = 1
                }
                .primaryButton().keyboardShortcut(.defaultAction)
            case 1:
                if state.sensor == .unsupported {
                    Button("Close", action: done).primaryButton().keyboardShortcut(.defaultAction)
                } else if felt {
                    Button("Continue") { step = 2 }.primaryButton().keyboardShortcut(.defaultAction)
                } else {
                    Button("Skip") { step = 2 }
                }
            default:
                Button(state.sensorAlive ? "Start Calibration" : "Finish") {
                    if let spots { state.useSpots(spots == 3 ? AppConfig.threeSpots : Set(calibrationOrder)) }
                    done()
                    state.isWelcoming = false
                    if state.sensorAlive { state.calibrate(state.activeZones) }
                }
                .primaryButton().keyboardShortcut(.defaultAction)
            }
        }
        .controlSize(.large)
        .padding(Space.xl)
    }
}

/// The desk with one spot after another being tapped.
private struct DemoDesk: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let zones: Set<String>
    @State private var beat = 0

    var body: some View {
        let order = calibrationOrder.filter(zones.contains)
        let current = order[beat % order.count]
        DeskMap(zones: zones, laptopWidth: 190, spacing: 26) { id in
            SpotPad(size: 40, isActive: id == current, pulses: id == current ? beat + 1 : 0)
        }
        .task(id: zones) {
            guard !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.1))
                beat += 1
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("A MacBook on a desk with \(zones.count) tap spots around it")
    }
}
