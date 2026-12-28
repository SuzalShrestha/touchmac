import SwiftUI

/// The order calibration walks through the spots: clockwise from the far left.
let calibrationOrder = ["L2", "R2", "R1", "F2", "F1", "L1"]

/// The desk from above: the MacBook in the middle, and one view per spot where you would tap it.
/// The main page, calibration and the welcome guide all use this one map, so a spot never moves.
struct DeskMap<Spot: View>: View {
    let zones: Set<String>
    var laptopWidth: CGFloat = 330
    var spacing: CGFloat = Space.xl
    @ViewBuilder let spot: (String) -> Spot

    var body: some View {
        Grid(horizontalSpacing: spacing, verticalSpacing: spacing) {
            GridRow {
                column(["L2", "L1"])
                Laptop().frame(width: laptopWidth, height: laptopWidth * 0.74)
                column(["R2", "R1"])
            }
            GridRow {
                Color.clear.frame(width: 1, height: 1)
                HStack(spacing: spacing * 0.6) { spots(["F1", "F2"]) }
                Color.clear.frame(width: 1, height: 1)
            }
        }
    }

    private func column(_ ids: [String]) -> some View {
        VStack(spacing: spacing * 0.6) { spots(ids) }
    }

    private func spots(_ ids: [String]) -> some View {
        ForEach(ids.filter(zones.contains), id: \.self) { spot($0) }
    }
}

/// A plain drawing of an open MacBook from above.
struct Laptop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        Canvas { ctx, size in
            let w = size.width, h = size.height
            func box(_ x: CGFloat, _ y: CGFloat, _ bw: CGFloat, _ bh: CGFloat, _ r: CGFloat) -> Path {
                Path(roundedRect: CGRect(x: x * w, y: y * h, width: bw * w, height: bh * h), cornerRadius: r * w, style: .continuous)
            }
            let metal = Color(white: dark ? 0.27 : 0.90), edge = Color(white: dark ? 0.38 : 0.76)
            // lid, leaning back: seen from above it is a short, dark band
            ctx.fill(box(0.015, 0, 0.97, 0.16, 0.035), with: .color(Color(white: dark ? 0.08 : 0.17)))
            if dark { ctx.stroke(box(0.015, 0, 0.97, 0.16, 0.035), with: .color(edge), lineWidth: 1) }
            ctx.fill(
                box(0.035, 0.018, 0.93, 0.105, 0.02),
                with: .linearGradient(
                    Gradient(colors: [Color.tap.opacity(0.75), Color.tap.opacity(0.3)]),
                    startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: w, y: h * 0.12)))
            // deck
            let deck = box(0, 0.135, 1, 0.865, 0.045)
            ctx.fill(deck, with: .color(metal))
            ctx.stroke(deck, with: .color(edge), lineWidth: 1)
            // keyboard: six rows, the last with a space bar
            let left = 0.085, right = 0.915, top = 0.2, rows = 6, rowH = 0.066
            let key = Color(white: dark ? 0.12 : 0.24)
            for r in 0..<rows {
                let y = top + Double(r) * rowH
                let weights: [Double] = r == rows - 1 ? [1, 1, 1, 1.3, 5.4, 1.3, 1, 1, 1] : Array(repeating: 1, count: 14)
                let unit = (right - left) / weights.reduce(0, +)
                var x = left
                for k in weights {
                    ctx.fill(box(x + 0.004, y + 0.006, k * unit - 0.008, rowH - 0.012, 0.007), with: .color(key))
                    x += k * unit
                }
            }
            let pad = box(0.31, 0.655, 0.38, 0.285, 0.022)
            ctx.fill(pad, with: .color(Color(white: dark ? 0.31 : 0.94)))
            ctx.stroke(pad, with: .color(edge.opacity(0.8)), lineWidth: 0.75)
        }
        .shadow(color: .black.opacity(dark ? 0.4 : 0.14), radius: 14, y: 8)
        .accessibilityHidden(true)
    }
}

/// Rings that run out from a spot each time it is tapped.
struct Ripple<S: InsettableShape>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let shape: S
    let trigger: Int
    var reach: CGFloat = 26

    var body: some View {
        if !reduceMotion {
            KeyframeAnimator(initialValue: 0.0, trigger: trigger) { t in
                ZStack {
                    ring(t)
                    ring(t - 0.25)
                }
            } keyframes: { _ in
                MoveKeyframe(0)
                LinearKeyframe(1.25, duration: 0.85, timingCurve: .easeOut)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func ring(_ t: Double) -> some View {
        let t = min(max(t, 0), 1)
        return shape.inset(by: -reach * t)
            .stroke(Color.tap, lineWidth: 2)
            .opacity(t > 0 && t < 1 ? (1 - t) * 0.8 : 0)
    }
}

/// A round target, for calibration and for the pictures in the welcome guide.
struct SpotPad: View {
    var size: CGFloat = 92
    /// 0...1 around the edge.
    var progress: Double = 0
    var isActive = false
    var label = ""
    var pulses = 0

    var body: some View {
        ZStack {
            Circle().fill(isActive ? Color.tap.opacity(0.16) : Color.primary.opacity(0.05))
            Circle().strokeBorder(
                isActive ? Color.tap.opacity(0.35) : Color.primary.opacity(0.16),
                style: StrokeStyle(lineWidth: isActive ? 5 : 1.5, dash: isActive ? [] : [4, 4]))
            Circle().inset(by: 2.5).trim(from: 0, to: progress)
                .stroke(Color.tap, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .motion(Motion.tap, value: progress)
            Text(label)
                .font(.system(size: size * 0.32, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(Color.tap)
                .contentTransition(.numericText())
                .motion(Motion.tap, value: label)
        }
        .frame(width: size, height: size)
        .background { Ripple(shape: Circle(), trigger: pulses, reach: size * 0.35) }
    }
}
