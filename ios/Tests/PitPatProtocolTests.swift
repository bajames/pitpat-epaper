import XCTest

/// Checks the treadmill protocol against byte vectors computed from the
/// reference implementation in web/treadmill.js. See spec/verification.md.
final class PitPatProtocolTests: XCTestCase {
    private func bytes(_ data: Data) -> [UInt8] { [UInt8](data) }

    // V1
    func testStartPacketAtOneMph() {
        XCTAssertEqual(PitPat.units(mph: 1.0), 1609)
        XCTAssertEqual(bytes(PitPat.packet(.start, units: 1609)),
                       [0x6a, 0x17, 0, 0, 0, 0, 0x06, 0x49, 0, 0, 0, 0, 0x04, 0, 0, 0, 0, 0, 0, 0, 0, 0x5c, 0x43])
    }

    // V2
    func testKickstartPacket() {
        XCTAssertEqual(PitPat.units(mph: 2.0), PitPat.kickstartUnits)
        XCTAssertEqual(bytes(PitPat.packet(.start, units: 3219)),
                       [0x6a, 0x17, 0, 0, 0, 0, 0x0c, 0x93, 0, 0, 0, 0, 0x04, 0, 0, 0, 0, 0, 0, 0, 0, 0x8c, 0x43])
    }

    // V3
    func testStopPacket() {
        XCTAssertEqual(bytes(PitPat.packet(.stop, units: 0)),
                       [0x6a, 0x17, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x17, 0x43])
    }

    // V4
    func testHeartbeat() {
        XCTAssertEqual(bytes(PitPat.heartbeat), [0x6a, 0x05, 0xfd, 0xf8, 0x43])
    }

    // V5
    func testParseRunningMph() throws {
        var b = [UInt8](repeating: 0, count: 27)
        b[3] = 0x06; b[4] = 0x49                                   // speed 1609 km/h x 1000 -> 1.0 mph
        b[7] = 0; b[8] = 0; b[9] = 0x03; b[10] = 0x4d             // distance 845 -> 0.845
        b[14] = 0; b[15] = 0; b[16] = 0x08; b[17] = 0x5c          // steps 2140
        b[18] = 0x00; b[19] = 0x55                                 // calories 85
        b[20] = 0x00; b[21] = 0x1c; b[22] = 0x61; b[23] = 0xa0   // duration 1,860,000 ms -> 1860 s
        b[26] = 0x80 | 8                                           // mph, running
        let s = try XCTUnwrap(PitPat.parse(Data(b)))
        XCTAssertEqual(s.speed, 1.609, accuracy: 0.0001)
        XCTAssertEqual(s.speedMph, 1.0, accuracy: 0.001)
        XCTAssertEqual(s.distance, 0.845, accuracy: 0.0001)
        XCTAssertEqual(s.steps, 2140)
        XCTAssertEqual(s.calories, 85)
        XCTAssertEqual(s.duration, 1860)
        XCTAssertTrue(s.mph)
        XCTAssertEqual(s.state, .running)
        XCTAssertEqual(s.commandedKphUnits, 1609)
    }

    // V6
    func testParseStates() throws {
        func state(_ flags: UInt8) throws -> PitPat.RunState {
            var b = [UInt8](repeating: 0, count: 27)
            b[26] = flags
            return try XCTUnwrap(PitPat.parse(Data(b))).state
        }
        XCTAssertEqual(try state(0), .stopped)
        XCTAssertEqual(try state(8), .running)
        XCTAssertEqual(try state(16), .paused)
        XCTAssertEqual(try state(24), .starting)
        XCTAssertFalse(try XCTUnwrap(PitPat.parse(Data(count: 27))).mph)
    }

    // V7
    func testShortNotificationIsIgnored() {
        XCTAssertNil(PitPat.parse(Data(count: 26)))
    }

    // V8
    func testClamp() {
        XCTAssertEqual(PitPat.clamp(mph: 0.2), 0.6)
        XCTAssertEqual(PitPat.clamp(mph: 9), 3.8)
        XCTAssertEqual(PitPat.clamp(mph: 1.04), 1.0)
        XCTAssertEqual(PitPat.clamp(mph: 1.26), 1.3)
    }
}
