import WidgetKit
import SwiftUI
import AppIntents

@main
struct PitPatWidgetBundle: WidgetBundle {
    var body: some Widget {
        TreadmillWidget()
        WalkControl()
        SpeedUpControl()
        SpeedDownControl()
    }
}

// MARK: - Home Screen widget

struct TreadmillEntry: TimelineEntry {
    let date: Date
    let snap: TreadmillSnapshot
}

struct TreadmillProvider: TimelineProvider {
    func placeholder(in context: Context) -> TreadmillEntry { TreadmillEntry(date: .now, snap: .preview) }

    func getSnapshot(in context: Context, completion: @escaping (TreadmillEntry) -> Void) {
        completion(TreadmillEntry(date: .now, snap: context.isPreview ? .preview : SharedStore.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TreadmillEntry>) -> Void) {
        // The app reloads the widget whenever the treadmill's state changes.
        completion(Timeline(entries: [TreadmillEntry(date: .now, snap: SharedStore.load())], policy: .never))
    }
}

struct TreadmillWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PitPatTreadmill", provider: TreadmillProvider()) { entry in
            TreadmillWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Treadmill")
        .description("Start, stop and change the speed of your PitPat.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct TreadmillWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TreadmillEntry
    private var s: TreadmillSnapshot { entry.snap }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(status, systemImage: "figure.walk")
                .font(.caption.weight(.semibold))
                .foregroundStyle(s.isWalking ? Color.green : Color.secondary)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(String(format: "%.1f", s.isWalking ? s.speedMph : s.targetMph))
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .contentTransition(.numericText())
                    Text(s.isWalking ? "mph" : "mph when started")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if family == .systemMedium {
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        if s.isWalking {
                            Text(s.startDate, style: .timer).multilineTextAlignment(.trailing)
                        }
                        Text(String(format: "%.2f %@", s.distance, s.distanceUnit))
                        Text("\(s.steps) steps")
                    }
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Button(intent: ChangeSpeedIntent(delta: -PitPat.stepMph)) {
                    Image(systemName: "minus").frame(maxWidth: .infinity, minHeight: 28)
                }
                .accessibilityLabel("Slower")
                Button(intent: ToggleWalkIntent()) {
                    Image(systemName: s.isWalking ? "stop.fill" : "play.fill").frame(maxWidth: .infinity, minHeight: 28)
                }
                .tint(s.isWalking ? .red : .green)
                .accessibilityLabel(s.isWalking ? "Stop" : "Start")
                Button(intent: ChangeSpeedIntent(delta: PitPat.stepMph)) {
                    Image(systemName: "plus").frame(maxWidth: .infinity, minHeight: 28)
                }
                .accessibilityLabel("Faster")
            }
            .buttonStyle(.bordered)
            .font(.headline)
        }
    }

    private var status: String {
        if !s.connected { return "Treadmill" }
        switch s.state {
        case .running: return "Walking"
        case .starting: return "Starting"
        case .paused: return "Paused"
        case .stopped: return "Stopped"
        }
    }
}

// MARK: - Control Center, Lock Screen and Action button controls

struct WalkStateProvider: ControlValueProvider {
    var previewValue: Bool { false }
    func currentValue() async throws -> Bool { SharedStore.load().isWalking }
}

struct WalkControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "PitPatWalk", provider: WalkStateProvider()) { walking in
            ControlWidgetToggle("Treadmill", isOn: walking, action: SetWalkingIntent()) { on in
                Label(on ? "Walking" : "Stopped", systemImage: "figure.walk")
            }
        }
        .displayName("Treadmill Walk")
        .description("Start or stop your PitPat.")
    }
}

struct SpeedUpControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "PitPatFaster") {
            ControlWidgetButton(action: ChangeSpeedIntent(delta: PitPat.stepMph)) {
                Label("Treadmill Faster", systemImage: "plus.circle")
            }
        }
        .displayName("Treadmill Faster")
    }
}

struct SpeedDownControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "PitPatSlower") {
            ControlWidgetButton(action: ChangeSpeedIntent(delta: -PitPat.stepMph)) {
                Label("Treadmill Slower", systemImage: "minus.circle")
            }
        }
        .displayName("Treadmill Slower")
    }
}
