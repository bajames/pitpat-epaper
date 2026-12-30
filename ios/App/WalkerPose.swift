import Foundation
import CoreGraphics

/// Pose of the animated walker (spec I-12). Side view facing right, in figure units,
/// belt surface at y = 0, y pointing down. Pure math, no UI, so it can be unit-tested.
struct WalkerPose {
    struct Limb { var knee, ankle, toe, elbow, hand: CGPoint }

    var hip: CGPoint
    var shoulder: CGPoint
    var head: CGPoint
    var sides: [Limb]   // 0 = near side, 1 = far side

    static let thigh = 2.4, shin = 2.4, foot = 0.8, torso = 3.0, neck = 1.5, headRadius = 0.9
    static let upperArm = 1.8, forearm = 1.7

    /// 0 = walk, 1 = jog.
    static func gait(mph: Double) -> Double { min(max((mph - 2.6) / 0.8, 0), 1) }

    /// Walk cycles per second.
    static func cadence(mph: Double) -> Double { 0.55 + 0.35 * mph + 0.25 * gait(mph: mph) }

    /// Standing; `tap` 0...1 lifts the near toe.
    static func standing(tap: Double = 0) -> WalkerPose {
        build(thighs: [0.1, -0.1], knees: [0, 0], lean: 0,
              arms: [-0.6, 0.08], elbows: [1.9, 0.1], lift: 0, toeLift: [0.7 * tap, 0])
    }

    /// Walking or jogging at `mph`, at `phase` (radians) of the stride.
    static func moving(mph: Double, phase: Double) -> WalkerPose {
        let r = gait(mph: mph)
        func mix(_ walk: Double, _ jog: Double) -> Double { walk + (jog - walk) * r }
        let rad = Double.pi / 180
        let swing = mix(16 + 4 * min(mph, 2.6), 40) * rad, bend = mix(35, 95) * rad, lean = mix(3, 12) * rad
        let armSwing = mix(20, 35) * rad, elbow = mix(15, 85) * rad, lift = mix(0, 0.6)
        let ps = [phase, phase + .pi]
        return build(thighs: ps.map { swing * sin($0) },
                     knees: ps.map { bend * max(0, cos($0)) },
                     lean: lean,
                     arms: ps.map { -armSwing * sin($0) },
                     elbows: [elbow, elbow],
                     lift: lift * max(0, sin(2 * phase)),
                     toeLift: [0, 0])
    }

    private static func build(thighs: [Double], knees: [Double], lean: Double, arms: [Double],
                              elbows: [Double], lift: Double, toeLift: [Double]) -> WalkerPose {
        func along(_ p: CGPoint, _ length: Double, _ angle: Double) -> CGPoint {
            CGPoint(x: p.x + length * sin(angle), y: p.y + length * cos(angle))
        }
        // Legs relative to a hip at the origin.
        var knee = [CGPoint](), ankle = [CGPoint](), toe = [CGPoint]()
        for s in 0..<2 {
            let k = along(.zero, thigh, thighs[s])
            let a = along(k, shin, thighs[s] - knees[s])
            knee.append(k)
            ankle.append(a)
            toe.append(CGPoint(x: a.x + foot * cos(toeLift[s]), y: a.y - foot * sin(toeLift[s])))
        }
        // Put the lower ankle on the belt, then lift for airborne moments.
        let drop = -(max(ankle[0].y, ankle[1].y)) - lift
        func moved(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: p.y + drop) }
        let hip = CGPoint(x: 0, y: drop)
        let up = Double.pi - lean   // pointing up, tilted forward by `lean`
        let shoulder = along(hip, torso, up)
        let head = along(shoulder, neck, up)
        var sides = [Limb]()
        for s in 0..<2 {
            let e = along(shoulder, upperArm, arms[s])
            let h = along(e, forearm, arms[s] + elbows[s])
            sides.append(Limb(knee: moved(knee[s]), ankle: moved(ankle[s]), toe: moved(toe[s]), elbow: e, hand: h))
        }
        return WalkerPose(hip: hip, shoulder: shoulder, head: head, sides: sides)
    }
}
