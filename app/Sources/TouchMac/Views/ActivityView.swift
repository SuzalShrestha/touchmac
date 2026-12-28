import SwiftUI

struct ActivityView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        if state.events.isEmpty {
            ContentUnavailableView(
                "No taps yet", systemImage: "hand.tap",
                description: Text("Tap the desk beside your MacBook. Each tap, action and problem appears here."))
        } else {
            VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(state.events) { event in
                            EventRow(event: event)
                            if event.id != state.events.last?.id { Divider().padding(.leading, 56) }
                        }
                    }
                    .card()
                    .padding(Space.xl)
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
                }
                HStack {
                    Text("The last 100 events since TouchMac started").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear") { state.events.removeAll() }
                }
                .padding(.horizontal, Space.xl)
                .padding(.vertical, Space.m)
                .background(Color.surface)
                .overlay(alignment: .top) { Rectangle().fill(Color.hairline).frame(height: 1) }
            }
        }
    }
}

struct EventRow: View {
    let event: TapEvent

    var body: some View {
        HStack(spacing: Space.m) {
            SymbolTile(symbol: event.kind.symbol, color: event.kind.color, size: 28)
            Text(event.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Space.s)
            Text(event.date, format: .dateTime.hour().minute().second()).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.s + 2)
        .accessibilityElement(children: .combine)
    }
}

extension TapEvent.Kind {
    var symbol: String {
        switch self {
        case .action: return "hand.tap.fill"
        case .unmatched: return "questionmark"
        case .error: return "exclamationmark.triangle.fill"
        case .info: return "info"
        }
    }

    var color: Color {
        switch self {
        case .action: return .tap
        case .unmatched, .info: return .secondary
        case .error: return .bad
        }
    }
}
