import SwiftUI

/// The live vibration signal, mirrored around its axis on a log scale, with the level a tap must reach.
struct SignalTrace: View {
    @Environment(AppState.self) private var state
    var showsThreshold = true

    var body: some View {
        TraceView(state: state, showsThreshold: showsThreshold, isLive: state.sensorAlive)
            .opacity(state.sensorAlive ? 1 : 0.35)
            .accessibilityElement()
            .accessibilityLabel("Live sensor signal")
            .accessibilityValue(state.sensorAlive ? "Receiving data" : "No data")
    }
}

/// An AppKit view on purpose. A SwiftUI timeline laid out the whole window for each frame, and went on
/// doing so after the window closed: 20 % of a core, all day, for a menu bar app.
private struct TraceView: NSViewRepresentable {
    let state: AppState
    let showsThreshold: Bool
    let isLive: Bool

    func makeNSView(context: Context) -> TraceNSView { TraceNSView() }

    func updateNSView(_ view: TraceNSView, context: Context) {
        view.state = state
        view.showsThreshold = showsThreshold
        view.isLive = isLive
        view.needsDisplay = true
    }
}

private final class TraceNSView: NSView {
    weak var state: AppState?
    var showsThreshold = true
    var isLive = false { didSet { updateTimer() } }
    private var timer: Timer?
    private var observer: NSObjectProtocol?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observer.map(NotificationCenter.default.removeObserver)
        observer = window.map {
            NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: $0, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.updateTimer() }
            }
        }
        updateTimer()
    }

    /// Runs only while someone can see it.
    private func updateTimer() {
        let visible = isLive && window?.occlusionState.contains(.visible) == true
        guard visible != (timer != nil) else { return }
        timer?.invalidate()
        timer = nil
        guard visible else { return }
        let timer = Timer(timeInterval: 1.0 / 25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.state?.pollSignal()
                self?.needsDisplay = true
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let h = state?.signal, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let mid = bounds.midY
        func amp(_ g: Double) -> CGFloat {  // 1 mg ... 1 g, half height
            mid * 0.94 * CGFloat(min(max((log10(max(g, 0.001)) + 3) / 3, 0), 1))
        }
        let step = bounds.width / CGFloat(SignalHistory.length), accent = NSColor(Color.tap)
        func bars(_ color: NSColor, where isIncluded: (Double) -> Bool) {
            for (i, v) in h.values.enumerated() where isIncluded(v) {
                let a = max(amp(v), 0.75)
                ctx.addRect(CGRect(x: (CGFloat(i) + 0.2) * step, y: mid - a, width: step * 0.6, height: 2 * a))
            }
            ctx.setFillColor(color.cgColor)
            ctx.fillPath()
        }
        bars(NSColor.labelColor.withAlphaComponent(0.28)) { $0 <= h.threshold }
        bars(accent) { $0 > h.threshold }
        guard showsThreshold else { return }
        for y in [mid - amp(h.threshold), mid + amp(h.threshold)] {
            ctx.move(to: CGPoint(x: 0, y: y))
            ctx.addLine(to: CGPoint(x: bounds.width, y: y))
        }
        ctx.setStrokeColor(accent.withAlphaComponent(0.7).cgColor)
        ctx.setLineDash(phase: 0, lengths: [3, 4])
        ctx.setLineWidth(1)
        ctx.strokePath()
    }
}
