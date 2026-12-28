import SwiftUI
import TouchMacCore

/// Calibration and the accuracy check: one instruction, the desk, and the spot to tap.
struct TrainingView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        if let run = state.training {
            Group {
                if run.isFinished && !run.isPaused {
                    switch run.goal {
                    case .calibrate: CalibrationSummary(run: run)
                    case .check: CheckSummary(run: run)
                    }
                } else {
                    guide(run)
                }
            }
            .padding(Space.xxl)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func guide(_ run: Training) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: Space.s) {
                Text(title(run)).font(.largeTitle.weight(.semibold)).foregroundStyle(titleColor(run))
                Text(detail(run)).font(.title3).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
            Spacer(minLength: Space.l)
            DeskMap(zones: Set(run.goal == .check ? run.steps : state.activeZones + run.steps), laptopWidth: 340, spacing: Space.xxl) { id in
                let active = run.shownZone == id
                SpotPad(
                    progress: progress(run, id), isActive: active,
                    label: active && run.goal == .calibrate && !run.isPaused ? "\(Training.tapsPerZone - run.taps.count)" : "",
                    pulses: active ? state.tapCount : 0)
            }
            Spacer(minLength: Space.l)
            footer(run)
        }
    }

    private func footer(_ run: Training) -> some View {
        VStack(spacing: Space.l) {
            if !state.sensorAlive {
                Label("The sensor stopped. Your taps are kept; this continues when data arrives.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color.bad)
            }
            ProgressView(value: Double(run.index) + Double(run.taps.count) / Double(Training.tapsPerZone), total: Double(run.steps.count))
                .tint(Color.tap)
                .frame(width: 260)
                .accessibilityLabel(run.goal == .calibrate ? "Spots finished" : "Taps finished")
            HStack(spacing: Space.m) {
                Button("Cancel") { state.endTraining() }.keyboardShortcut(.cancelAction)
                if run.goal == .calibrate {
                    Button("Start This Spot Again") { state.restartZone() }.disabled(run.taps.isEmpty)
                }
            }
            .controlSize(.large)
        }
    }

    private func progress(_ run: Training, _ id: String) -> Double {
        guard run.goal == .calibrate, let i = run.steps.firstIndex(of: id) else { return 0 }
        return i < run.index ? 1 : i == run.index ? Double(run.taps.count) / Double(Training.tapsPerZone) : 0
    }

    private func title(_ run: Training) -> String {
        switch run.answer {
        case .right: return "Right"
        case .wrong(let id): return "Read as \(state.zone(id).name)"
        case .ignored: return "Too unclear, ignored"
        case nil:
            guard let id = run.zone else { return "All done" }
            let name = state.zone(id).name
            return run.isPaused && run.index > 0 ? "Next: \(name)" : "Tap \(name)"
        }
    }

    private func titleColor(_ run: Training) -> Color {
        switch run.answer {
        case .right: return .good
        case .wrong: return .bad
        case .ignored: return .caution
        case nil: return .primary
        }
    }

    private func detail(_ run: Training) -> String {
        switch run.goal {
        case .calibrate:
            return run.isPaused && run.index > 0
                ? "Move your hand to the next spot." : "Tap the same place on the desk about once a second, as hard as you will every day."
        case .check: return "Tap the spot that lights up, once, the way you normally would."
        }
    }
}

/// One row per spot, with how its taps were read.
private struct TallyTable: View {
    @Environment(AppState.self) private var state
    let report: Classifier.Report

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: Space.l, verticalSpacing: Space.m) {
            ForEach(calibrationOrder.filter { report.perZone[$0] != nil }, id: \.self) { id in
                let t = report.perZone[id]!
                GridRow {
                    Text(state.zone(id).name).font(.body.weight(.medium))
                    TallyBar(tally: t).frame(width: 150, height: 8)
                    Text("\(t.right) of \(t.total)").monospacedDigit()
                    Text(note(t)).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(Space.l)
        .card()
    }

    private func note(_ t: Classifier.Report.Tally) -> String {
        var parts: [String] = []
        if t.wrong > 0 { parts.append("\(t.wrong) wrong" + (t.confusedWith.map { ", as \(state.zone($0).name)" } ?? "")) }
        if t.ignored > 0 { parts.append("\(t.ignored) ignored") }
        return parts.joined(separator: " · ")
    }
}

private struct TallyBar: View {
    let tally: Classifier.Report.Tally

    var body: some View {
        GeometryReader { geo in
            let unit = geo.size.width / CGFloat(max(tally.total, 1))
            HStack(spacing: 0) {
                Rectangle().fill(Color.good).frame(width: unit * CGFloat(tally.right))
                Rectangle().fill(Color.primary.opacity(0.18)).frame(width: unit * CGFloat(tally.ignored))
                Rectangle().fill(Color.bad).frame(width: unit * CGFloat(tally.wrong))
            }
        }
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }
}

private struct SummaryLayout<Buttons: View>: View {
    let kind: StatusMark.Kind
    let title: String
    let detail: String
    let report: Classifier.Report?
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(spacing: Space.xl) {
            StatusMark(kind: kind).font(.system(size: 44))
            VStack(spacing: Space.s) {
                Text(title).font(.largeTitle.weight(.semibold))
                Text(detail).font(.title3).foregroundStyle(.secondary).frame(maxWidth: 520)
            }
            .multilineTextAlignment(.center)
            if let report { TallyTable(report: report) }
            HStack(spacing: Space.m) { buttons }.controlSize(.large)
        }
    }
}

private struct CalibrationSummary: View {
    @Environment(AppState.self) private var state
    let run: Training

    var body: some View {
        let weak = state.activeZones.filter { (state.quality?.perZone[$0]?.rightShare ?? 1) < 0.8 }
        SummaryLayout(
            kind: weak.isEmpty ? .good : .caution, title: weak.isEmpty ? "Your desk is ready" : "Some spots feel alike",
            detail: detail(weak), report: state.quality
        ) {
            if !weak.isEmpty { Button("Redo \(weak.count == 1 ? state.zone(weak[0]).name : "Unclear Spots")") { state.calibrate(weak) } }
            Button("Check Accuracy") { state.checkAccuracy() }
            Button("Done") { state.endTraining() }.primaryButton().keyboardShortcut(.defaultAction)
        }
    }

    private func detail(_ weak: [String]) -> String {
        var text = "This is an estimate from your calibration taps. Check Accuracy measures it with fresh ones."
        if !weak.isEmpty {
            text = "Move unclear spots further apart, tap a little firmer, or remove one. TouchMac ignores a tap it is not sure about."
        }
        if run.strayTaps > 0 { text += " \(run.strayTaps) stray \(run.strayTaps == 1 ? "tap was" : "taps were") left out." }
        return text
    }
}

private struct CheckSummary: View {
    @Environment(AppState.self) private var state
    let run: Training

    var body: some View {
        let t = run.report.total
        SummaryLayout(
            kind: t.wrong == 0 ? .good : .caution, title: "\(t.right) of \(t.total) taps right",
            detail: detail(t), report: run.report
        ) {
            Button("Learn From These Taps") { state.learnFromCheck() }
                .help("Add these taps to the calibration. More examples make the spots clearer.")
            Button("Check Again") { state.checkAccuracy() }
            Button("Done") { state.endTraining() }.primaryButton().keyboardShortcut(.defaultAction)
        }
    }

    private func detail(_ t: Classifier.Report.Tally) -> String {
        let ignored = t.ignored == 0 ? "" : " \(t.ignored) unclear \(t.ignored == 1 ? "tap was" : "taps were") ignored, so no action would run."
        return t.wrong == 0
            ? "No tap was read as the wrong spot.\(ignored)"
            : "\(t.wrong) \(t.wrong == 1 ? "tap was" : "taps were") read as the wrong spot.\(ignored) Learn From These Taps can improve this."
    }
}
