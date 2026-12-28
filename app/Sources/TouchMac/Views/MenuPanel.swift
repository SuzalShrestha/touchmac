import SwiftUI

/// The menu bar panel: is it on, what did it feel, and the way into the app.
struct MenuPanel: View {
    @Environment(AppState.self) private var state
    @Environment(Updater.self) private var updater
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        @Bindable var state = state
        VStack(alignment: .leading, spacing: Space.m) {
            HStack {
                ListeningLabel()
                Spacer()
                Toggle("Detect taps", isOn: $state.enabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .help(state.enabled ? "Pause tap detection" : "Resume tap detection")
            }
            SignalTrace(showsThreshold: false).frame(height: 34)

            if let problem = SensorProblem(state.sensor) {
                VStack(alignment: .leading, spacing: Space.s) {
                    Text(problem.title).font(.callout.weight(.medium))
                    SensorProblemButton()
                }
            } else {
                VStack(alignment: .leading, spacing: Space.s) {
                    if state.events.isEmpty { Text("No taps yet").foregroundStyle(.secondary) }
                    ForEach(state.events.prefix(3)) { event in
                        HStack(spacing: Space.s) {
                            Image(systemName: event.kind.symbol).foregroundStyle(event.kind.color).frame(width: 16)
                            Text(event.text).lineLimit(1)
                            Spacer(minLength: Space.s)
                            Text(event.date, format: .dateTime.hour().minute()).foregroundStyle(.secondary)
                        }
                    }
                }
                .font(.callout)
            }

            Divider()
            if let version = updater.pendingVersion {
                Button("Install TouchMac \(version)…") { updater.checkForUpdates() }.primaryButton()
            }
            HStack {
                Button("Open TouchMac") {
                    openWindow(id: "main")
                    NSApp.activate()
                }
                Button("Settings…") {
                    openSettings()
                    NSApp.activate()
                }
                .keyboardShortcut(",")
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
        }
        .padding(Space.l)
        .frame(width: 320)
    }
}
