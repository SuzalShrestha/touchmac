import AppKit
import SwiftUI

/// The whole design system. System type styles and native controls, neutral surfaces, and one accent
/// that means "this spot": selected, being tapped, or waiting for your tap.
extension Color {
    static let canvas = dynamic(light: 0xF4F4F6, dark: 0x1B1B1E)
    static let surface = dynamic(light: 0xFFFFFF, dark: 0x29292D)
    static let hairline = Color.primary.opacity(0.1)
    static let tap = dynamic(light: 0x4B4FD9, dark: 0x8F92FF)
    /// The accent behind white text: dark enough in both modes.
    static let tapFill = dynamic(light: 0x4B4FD9, dark: 0x5B5FE3)

    // status only
    static let good = dynamic(light: 0x16794A, dark: 0x4CD08A)
    static let caution = dynamic(light: 0xA85B00, dark: 0xFFB054)
    static let bad = dynamic(light: 0xC2331F, dark: 0xFF7A66)

    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                NSColor(hex: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light)
            })
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

enum Space {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 36
}

enum Radius {
    static let small: CGFloat = 8
    static let card: CGFloat = 14
}

enum Motion {
    static let quick = Animation.easeOut(duration: 0.15)
    static let move = Animation.smooth(duration: 0.35)
    static let tap = Animation.spring(response: 0.28, dampingFraction: 0.6)
}

extension View {
    /// Animates, unless the user asked for less motion.
    func motion<V: Equatable>(_ animation: Animation, value: V) -> some View { modifier(CalmAnimation(animation: animation, value: value)) }

    func card(radius: CGFloat = Radius.card) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(Color.surface, in: shape).overlay(shape.strokeBorder(Color.hairline))
    }
}

private struct CalmAnimation<V: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let animation: Animation
    let value: V
    func body(content: Content) -> some View { content.animation(reduceMotion ? nil : animation, value: value) }
}

/// The one main action of a screen.
extension View {
    func primaryButton() -> some View { buttonStyle(.borderedProminent).tint(Color.tapFill) }
}

/// A round status mark. The symbol differs per state, so colour is never the only signal.
struct StatusMark: View {
    enum Kind { case good, caution, bad, idle }
    let kind: Kind

    var body: some View {
        Image(systemName: symbol).foregroundStyle(color).accessibilityHidden(true)
    }

    private var symbol: String {
        switch kind {
        case .good: return "checkmark.circle.fill"
        case .caution: return "exclamationmark.circle.fill"
        case .bad: return "exclamationmark.triangle.fill"
        case .idle: return "circle.dashed"
        }
    }

    private var color: Color {
        switch kind {
        case .good: return .good
        case .caution: return .caution
        case .bad: return .bad
        case .idle: return .secondary
        }
    }
}

/// Symbols for the four settings tabs, the empty states and the banner share one look.
struct SymbolTile: View {
    let symbol: String
    var color = Color.tap
    var size: CGFloat = 32

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.46, weight: .medium))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .accessibilityHidden(true)
    }
}
