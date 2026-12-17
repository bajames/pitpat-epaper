import Foundation

/// What the widget and controls show. The app writes it; the widget reads it.
struct TreadmillSnapshot: Codable, Equatable {
    var connected = false
    var state = PitPat.RunState.stopped
    var speedMph = 0.0
    var targetMph = 1.0
    var distance = 0.0
    var distanceUnit = "mi"
    var durationSec = 0
    var steps = 0
    var updated = Date()

    var isWalking: Bool { state == .running || state == .starting }
    var startDate: Date { updated.addingTimeInterval(-Double(durationSec)) }

    static let preview = TreadmillSnapshot(connected: true, state: .running, speedMph: 1.6, targetMph: 1.6,
                                           distance: 0.84, durationSec: 1860, steps: 2140)
}

enum SharedStore {
    private static var defaults: UserDefaults {
        let group = Bundle.main.object(forInfoDictionaryKey: "AppGroupID") as? String ?? ""
        return UserDefaults(suiteName: group) ?? .standard
    }

    static func load() -> TreadmillSnapshot {
        guard let data = defaults.data(forKey: "snapshot"),
              let snap = try? JSONDecoder().decode(TreadmillSnapshot.self, from: data) else { return TreadmillSnapshot() }
        return snap
    }

    static func save(_ snap: TreadmillSnapshot) {
        if let data = try? JSONEncoder().encode(snap) { defaults.set(data, forKey: "snapshot") }
    }

    /// The treadmill found by the first scan, so later connections skip scanning.
    static var peripheralID: UUID? {
        get { defaults.string(forKey: "peripheralID").flatMap(UUID.init(uuidString:)) }
        set { defaults.set(newValue?.uuidString, forKey: "peripheralID") }
    }
}
