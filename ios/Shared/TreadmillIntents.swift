import AppIntents

// Each intent is a LiveActivityIntent so that iOS runs it in the app's process
// (which holds the Bluetooth connection), not in the widget extension.

struct StartWalkIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Start Treadmill Walk"

    @MainActor
    func perform() async throws -> some IntentResult {
        try await TreadmillManager.shared.startWalk()
        return .result()
    }
}

struct StopWalkIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Stop Treadmill Walk"

    @MainActor
    func perform() async throws -> some IntentResult {
        try await TreadmillManager.shared.stopWalk()
        return .result()
    }
}

struct ToggleWalkIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Start or Stop Treadmill Walk"

    @MainActor
    func perform() async throws -> some IntentResult {
        try await TreadmillManager.shared.toggleWalk()
        return .result()
    }
}

struct ChangeSpeedIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Change Treadmill Speed"

    @Parameter(title: "Change (mph)", default: 0.2)
    var delta: Double

    init() {}
    init(delta: Double) { self.delta = delta }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await TreadmillManager.shared.changeSpeed(by: delta)
        return .result()
    }
}

struct SetSpeedIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Set Treadmill Speed"

    @Parameter(title: "Speed (mph)", default: 1.5, inclusiveRange: (0.6, 3.8))
    var mph: Double

    @MainActor
    func perform() async throws -> some IntentResult {
        try await TreadmillManager.shared.setSpeed(mph: mph)
        return .result()
    }
}

/// For the Control Center toggle.
struct SetWalkingIntent: SetValueIntent, LiveActivityIntent {
    static var title: LocalizedStringResource = "Treadmill Walking"

    @Parameter(title: "Walking")
    var value: Bool

    @MainActor
    func perform() async throws -> some IntentResult {
        if value { try await TreadmillManager.shared.startWalk() } else { try await TreadmillManager.shared.stopWalk() }
        return .result()
    }
}
