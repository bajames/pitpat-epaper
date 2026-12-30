import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var t: TreadmillManager

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Label(status, systemImage: t.isReady ? "dot.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right.slash")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(t.isReady ? Color.green : Color.secondary)

                WalkerView(mode: walkerMode)
                    .frame(maxWidth: .infinity)
                    .frame(height: 150)

                VStack(spacing: 2) {
                    Text(String(format: "%.1f", t.isWalking ? t.stats.speedMph : t.targetMph))
                        .font(.system(size: 72, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text(t.isWalking ? "mph" : "mph when you start")
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 20) {
                    roundButton("minus", label: "Slower") { try await t.changeSpeed(by: -PitPat.stepMph) }
                    Button {
                        act {
                            if t.isWalking { try await t.stopWalk() } else { try await t.startWalk() }
                        }
                    } label: {
                        Image(systemName: t.isWalking ? "stop.fill" : "play.fill")
                            .font(.system(size: 34, weight: .bold))
                            .frame(width: 96, height: 96)
                            .background(t.isWalking ? Color.red : Color.green, in: Circle())
                            .foregroundStyle(.white)
                    }
                    .accessibilityLabel(t.isWalking ? "Stop" : "Start")
                    roundButton("plus", label: "Faster") { try await t.changeSpeed(by: PitPat.stepMph) }
                }

                Grid(horizontalSpacing: 32, verticalSpacing: 16) {
                    GridRow {
                        stat("Time", duration(t.stats.duration))
                        stat("Distance", String(format: "%.2f %@", t.stats.distance, t.stats.mph ? "mi" : "km"))
                    }
                    GridRow {
                        stat("Steps", "\(t.stats.steps)")
                        stat("Calories", "\(t.stats.calories)")
                    }
                }

                if let error = t.lastError {
                    Text(error).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
                }
                Spacer()
            }
            .padding()
            .navigationTitle("PitPat")
            .toolbar {
                Menu {
                    Button("Connect", systemImage: "link") { act { try await t.ensureConnected() } }
                    Button("Disconnect", systemImage: "xmark.circle") { t.disconnect() }
                    Button("Forget Treadmill", systemImage: "trash", role: .destructive) { t.forget() }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .task { await t.run { try await t.ensureConnected() } }
    }

    private var status: String {
        switch t.link {
        case .idle: return "Not connected"
        case .searching: return "Looking for treadmill…"
        case .connecting: return "Connecting…"
        case .connected:
            switch t.stats.state {
            case .running: return "Walking"
            case .starting: return "Starting…"
            case .paused: return "Paused"
            case .stopped: return "Connected · Stopped"
            }
        }
    }

    private var walkerMode: WalkerView.Mode {
        guard t.isReady else { return .disconnected }
        switch t.stats.state {
        case .running, .starting: return .moving(mph: max(t.stats.speedMph, PitPat.minMph))
        case .paused: return .paused
        case .stopped: return .waiting
        }
    }

    private func act(_ work: @escaping () async throws -> Void) {
        Task { await t.run(work) }
    }

    private func roundButton(_ icon: String, label: String, _ work: @escaping () async throws -> Void) -> some View {
        Button { act(work) } label: {
            Image(systemName: icon)
                .font(.system(size: 26, weight: .bold))
                .frame(width: 64, height: 64)
                .background(Color(.secondarySystemFill), in: Circle())
        }
        .accessibilityLabel(label)
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func duration(_ s: Int) -> String {
        s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}
