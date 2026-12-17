import Foundation
import CoreBluetooth
import WidgetKit

enum TreadmillError: LocalizedError {
    case bluetoothOff, notFound, timeout

    var errorDescription: String? {
        switch self {
        case .bluetoothOff: return "Bluetooth is off, or PitPat isn't allowed to use it."
        case .notFound: return "Couldn't find the treadmill. Make sure it's on, and that the PitPat app isn't connected to it."
        case .timeout: return "The treadmill didn't answer. Make sure it's on and nearby."
        }
    }
}

/// Owns the Bluetooth link to the treadmill. Runs only in the app's process:
/// widget and control taps reach it through LiveActivityIntents, which iOS
/// runs in the app (launching it in the background if needed).
@MainActor
final class TreadmillManager: NSObject, ObservableObject {
    static let shared = TreadmillManager()

    enum Link: Equatable { case idle, searching, connecting, connected }

    @Published private(set) var link: Link = .idle
    @Published private(set) var stats = PitPat.Stats()
    @Published private(set) var targetMph: Double
    @Published var lastError: String?

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var notifyChar: CBCharacteristic?
    private var heartbeatTimer: Timer?
    private var lastHeartbeat = Date.distantPast
    private var lastPublished = TreadmillSnapshot()
    private var lastReload = Date.distantPast

    var isReady: Bool { link == .connected && writeChar != nil }
    var isWalking: Bool { stats.state == .running || stats.state == .starting }

    private override init() {
        targetMph = SharedStore.load().targetMph
        super.init()
        central = CBCentralManager(delegate: self, queue: nil, options: [
            CBCentralManagerOptionRestoreIdentifierKey: "pitpat-remote-central",
            CBCentralManagerOptionShowPowerAlertKey: true,
        ])
    }

    // MARK: - Commands (used by the app and by the intents)

    func startWalk(mph: Double? = nil) async throws {
        try await ensureConnected()
        let target = Self.clamp(mph ?? targetMph)
        setTarget(target)
        let units = PitPat.units(mph: target)
        if units < PitPat.kickstartUnits && !isWalking {
            send(.start, units: PitPat.kickstartUnits)
            try await Task.sleep(for: .milliseconds(800))
        }
        try await sendVerified(units)
    }

    func stopWalk() async throws {
        try await ensureConnected()
        send(.stop, units: 0)
    }

    func toggleWalk() async throws {
        try await ensureConnected()
        _ = await wait(seconds: 1.5) { self.stats.received }
        if isWalking { try await stopWalk() } else { try await startWalk() }
    }

    func changeSpeed(by delta: Double) async throws {
        try await setSpeed(mph: targetMph + delta)
    }

    /// Changes the belt's speed if it's moving; otherwise sets the speed for the next start.
    func setSpeed(mph: Double) async throws {
        setTarget(Self.clamp(mph))
        try await ensureConnected()
        _ = await wait(seconds: 1.5) { self.stats.received }
        if isWalking { try await sendVerified(PitPat.units(mph: targetMph)) }
    }

    /// Runs a command from the app's own buttons and shows any error.
    func run(_ work: @escaping () async throws -> Void) async {
        do {
            try await work()
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func disconnect() {
        if let p = peripheral { central.cancelPeripheralConnection(p) }
        dropLink()
    }

    func forget() {
        disconnect()
        peripheral = nil
        SharedStore.peripheralID = nil
    }

    // MARK: - Connection

    func ensureConnected() async throws {
        if isReady { return }
        guard await wait(seconds: 5, until: { self.central.state == .poweredOn }) else { throw TreadmillError.bluetoothOff }
        if isReady { return }
        if link == .idle {
            if let id = SharedStore.peripheralID, let known = central.retrievePeripherals(withIdentifiers: [id]).first {
                attach(known)
            } else {
                link = .searching
                central.scanForPeripherals(withServices: [PitPat.service])
            }
        }
        guard await wait(seconds: 20, until: { self.isReady }) else {
            let wasSearching = link == .searching
            central.stopScan()
            if let p = peripheral { central.cancelPeripheralConnection(p) }
            dropLink()
            throw wasSearching ? TreadmillError.notFound : TreadmillError.timeout
        }
    }

    private func attach(_ p: CBPeripheral) {
        peripheral = p
        p.delegate = self
        link = .connecting
        central.connect(p)
    }

    private func dropLink() {
        writeChar = nil
        notifyChar = nil
        link = .idle
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        stats.received = false
        publish(force: true)
    }

    private func wait(seconds: Double, until done: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            if Date() >= end { return false }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return true
    }

    // MARK: - Writing

    private func send(_ command: PitPat.Command, units: UInt16) {
        write(PitPat.packet(command, units: units))
    }

    private func write(_ data: Data) {
        guard let p = peripheral, let c = writeChar else { return }
        p.writeValue(data, for: c, type: c.properties.contains(.write) ? .withResponse : .withoutResponse)
    }

    /// The treadmill sometimes ignores a speed command, so check its echo and resend.
    private func sendVerified(_ units: UInt16) async throws {
        for _ in 0..<4 {
            send(.start, units: units)
            try await Task.sleep(for: .milliseconds(800))
            if abs(stats.commandedKphUnits - Int(units)) <= 60 { return }
        }
    }

    private func beatIfDue() {
        guard isReady, Date().timeIntervalSince(lastHeartbeat) >= 1 else { return }
        lastHeartbeat = Date()
        write(PitPat.heartbeat)
    }

    private func startHeartbeat() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.beatIfDue() }
        }
    }

    // MARK: - Sharing state with the widget

    private func setTarget(_ mph: Double) {
        targetMph = mph
        publish(force: true)
    }

    private func publish(force: Bool = false) {
        let snap = TreadmillSnapshot(connected: isReady, state: stats.state, speedMph: stats.speedMph,
                                     targetMph: targetMph, distance: stats.distance,
                                     distanceUnit: stats.mph ? "mi" : "km", durationSec: stats.duration,
                                     steps: stats.steps, updated: Date())
        SharedStore.save(snap)
        let changed = snap.connected != lastPublished.connected || snap.state != lastPublished.state
            || snap.targetMph != lastPublished.targetMph
        if force || changed || Date().timeIntervalSince(lastReload) > 60 {
            lastReload = Date()
            WidgetCenter.shared.reloadAllTimelines()
            ControlCenter.shared.reloadAllControls()
        }
        lastPublished = snap
    }

    static func clamp(_ mph: Double) -> Double {
        min(max((mph * 10).rounded() / 10, PitPat.minMph), PitPat.maxMph)
    }
}

// MARK: - CoreBluetooth delegates (delivered on the main queue)

extension TreadmillManager: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            if central.state != .poweredOn {
                dropLink()
            } else if let p = peripheral, p.state == .connected, writeChar == nil {
                link = .connecting
                p.discoverServices([PitPat.service])
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        MainActor.assumeIsolated {
            if let p = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?.first {
                peripheral = p
                p.delegate = self
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        MainActor.assumeIsolated {
            guard link == .searching else { return }
            central.stopScan()
            SharedStore.peripheralID = peripheral.identifier
            attach(peripheral)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated { peripheral.discoverServices([PitPat.service]) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated { dropLink() }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated { dropLink() }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            guard let service = peripheral.services?.first(where: { $0.uuid == PitPat.service }) else {
                central.cancelPeripheralConnection(peripheral)
                return
            }
            peripheral.discoverCharacteristics([PitPat.writeChar, PitPat.notifyChar], for: service)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            writeChar = service.characteristics?.first(where: { $0.uuid == PitPat.writeChar })
            notifyChar = service.characteristics?.first(where: { $0.uuid == PitPat.notifyChar })
            guard writeChar != nil, let n = notifyChar else {
                central.cancelPeripheralConnection(peripheral)
                return
            }
            peripheral.setNotifyValue(true, for: n)
            link = .connected
            startHeartbeat()
            publish(force: true)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard characteristic.uuid == PitPat.notifyChar, let data = characteristic.value else { return }
            if let s = PitPat.parse(data) {
                stats = s
                publish()
            }
            // Stats arrive ~10 times a second, even with the app in the background,
            // so they also drive the heartbeat when the timer is suspended.
            beatIfDue()
        }
    }
}
