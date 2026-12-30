import XCTest

/// Checks the walker's pose math (spec I-12, verification V-9..V-11).
final class WalkerPoseTests: XCTestCase {
    private func cycle(_ mph: Double) -> [WalkerPose] {
        (0..<100).map { WalkerPose.moving(mph: mph, phase: Double($0) / 100 * 2 * .pi) }
    }

    // V-9
    func testWalkKeepsAFootOnTheBelt() {
        for mph in [1.0, 2.0] {
            for pose in cycle(mph) {
                let lower = max(pose.sides[0].ankle.y, pose.sides[1].ankle.y)
                XCTAssertEqual(lower, 0, accuracy: 0.001, "\(mph) mph")
            }
        }
    }

    // V-10
    func testJogHasAirborneMoments() {
        func airborne(_ mph: Double) -> Bool {
            cycle(mph).contains { max($0.sides[0].ankle.y, $0.sides[1].ankle.y) <= -0.3 }
        }
        XCTAssertTrue(airborne(3.8))
        XCTAssertFalse(airborne(1.0))
    }

    // V-11
    func testFootTapLiftsOnlyTheToe() {
        let tapped = WalkerPose.standing(tap: 1)
        for side in tapped.sides { XCTAssertEqual(side.ankle.y, 0, accuracy: 0.001) }
        XCTAssertLessThan(tapped.sides[0].toe.y, -0.1)
        XCTAssertEqual(tapped.sides[1].toe.y, 0, accuracy: 0.001)

        let still = WalkerPose.standing(tap: 0)
        for side in still.sides { XCTAssertEqual(side.toe.y, 0, accuracy: 0.001) }
    }
}
