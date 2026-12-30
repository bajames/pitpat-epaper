import Foundation
import CoreBluetooth

/// PitPat treadmill BLE protocol, ported from bajames/pitpat-epaper
/// (itself based on KeiranY/PitPat-WebBT, public domain).
enum PitPat {
    static let service = CBUUID(string: "0000FBA0-0000-1000-8000-00805F9B34FB")
    static let writeChar = CBUUID(string: "0000FBA1-0000-1000-8000-00805F9B34FB")
    static let notifyChar = CBUUID(string: "0000FBA2-0000-1000-8000-00805F9B34FB")

    /// Sent every second while connected, or the treadmill drops the link.
    static let heartbeat = Data([0x6a, 0x05, 0xfd, 0xf8, 0x43])

    enum Command: UInt8 { case stop = 0, pause = 2, start = 4 }

    // Speed limits for the app's controls, in mph.
    static let minMph = 0.6     // below ~0.6 mph the motor won't run reliably
    static let maxMph = 3.8     // change if your model goes faster
    static let stepMph = 0.2

    /// A cold start below this speed can stall at the motor's floor, so
    /// start at 2.0 mph first, then throttle down (see the repo's README).
    static let kickstartUnits: UInt16 = 3219

    /// Rounds to 0.1 mph and keeps the speed within the app's limits.
    static func clamp(mph: Double) -> Double {
        min(max((mph * 10).rounded() / 10, minMph), maxMph)
    }

    /// The outgoing speed is in kph x 1000, even on mph treadmills.
    static func units(mph: Double) -> UInt16 {
        UInt16((mph * 1.60934 * 1000).rounded())
    }

    static func packet(_ command: Command, units: UInt16) -> Data {
        var a = [UInt8](repeating: 0, count: 23)
        a[0] = 0x6a
        a[1] = 0x17
        a[6] = UInt8(units >> 8)
        a[7] = UInt8(units & 0xff)
        a[12] = command.rawValue & 0xf7
        var checksum: UInt8 = 0
        for i in 1...20 { checksum ^= a[i] }
        a[21] = checksum
        a[22] = 0x43
        return Data(a)
    }

    enum RunState: String, Codable { case stopped, starting, running, paused }

    struct Stats {
        var speed = 0.0           // km/h, whatever the unit flag says (spec I-2)
        var rawSpeed: UInt16 = 0  // echo of the last commanded speed in km/h x 1000, not a real tachometer
        var distance = 0.0        // miles or km, per `mph`
        var steps = 0
        var calories = 0
        var duration = 0          // seconds
        var state = RunState.stopped
        var mph = true            // the treadmill's display unit; applies to distance
        var received = false

        var speedMph: Double { speed / 1.60934 }
        /// The echo is already in the kph units used by commands.
        var commandedKphUnits: Int { Int(rawSpeed) }
    }

    static func parse(_ data: Data) -> Stats? {
        guard data.count >= 27 else { return nil }
        let b = [UInt8](data)
        func u16(_ o: Int) -> UInt32 { UInt32(b[o]) << 8 | UInt32(b[o + 1]) }
        func u32(_ o: Int) -> UInt32 {
            UInt32(b[o]) << 24 | UInt32(b[o + 1]) << 16 | UInt32(b[o + 2]) << 8 | UInt32(b[o + 3])
        }
        var s = Stats()
        s.rawSpeed = UInt16(u16(3))
        s.speed = Double(u16(3)) / 1000
        s.distance = Double(u32(7)) / 1000
        s.steps = Int(u32(14))
        s.calories = Int(u16(18))
        s.duration = Int(u32(20) / 1000)
        let flags = b[26]
        s.mph = flags & 0x80 != 0
        switch flags & 24 {
        case 24: s.state = .starting
        case 8: s.state = .running
        case 16: s.state = .paused
        default: s.state = .stopped
        }
        s.received = true
        return s
    }
}
