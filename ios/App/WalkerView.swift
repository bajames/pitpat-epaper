import SwiftUI

/// The animated walker on its belt (spec I-12).
struct WalkerView: View {
    enum Mode: Equatable {
        case disconnected, waiting, paused
        case moving(mph: Double)
    }

    let mode: Mode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var clock = StrideClock()

    private var animates: Bool {
        if reduceMotion { return false }
        switch mode {
        case .waiting, .moving: return true
        case .disconnected, .paused: return false
        }
    }

    var body: some View {
        TimelineView(.animation(paused: !animates)) { timeline in
            Canvas { context, size in
                draw(in: &context, size: size, time: timeline.date.timeIntervalSinceReferenceDate)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Walker")
        .accessibilityValue(spokenState)
    }

    private var spokenState: String {
        switch mode {
        case .disconnected: return "not connected"
        case .waiting: return "tapping a foot, waiting to start"
        case .paused: return "paused"
        case .moving(let mph):
            let verb = WalkerPose.gait(mph: mph) >= 0.5 ? "jogging" : "walking"
            return "\(verb) at \(String(format: "%.1f", mph)) mph"
        }
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        let beltHeight = 0.6
        let unit = size.height / (10.5 + beltHeight + 0.4)
        let groundY = size.height - (beltHeight + 0.2) * unit
        let centreX = size.width / 2
        let ink: Color = mode == .disconnected ? .secondary : .primary

        // Pose and belt movement for this frame.
        let pose: WalkerPose
        var beltShift = 0.0
        switch mode {
        case .disconnected, .paused:
            pose = .standing()
        case .waiting:
            pose = .standing(tap: reduceMotion ? 0 : max(0, sin(2 * .pi * 2 * time)))
        case .moving(let mph):
            if reduceMotion {
                pose = .moving(mph: mph, phase: .pi / 2)
            } else {
                let phase = clock.advance(to: time, cyclesPerSecond: WalkerPose.cadence(mph: mph))
                pose = .moving(mph: mph, phase: phase)
                beltShift = (time * 1.4 * mph).truncatingRemainder(dividingBy: 1.6)
            }
        }

        func point(_ p: CGPoint) -> CGPoint { CGPoint(x: centreX + p.x * unit, y: groundY + p.y * unit) }

        // Belt: a capsule outline with slats scrolling left.
        let beltWidth = size.width * 0.7
        let belt = CGRect(x: centreX - beltWidth / 2, y: groundY, width: beltWidth, height: beltHeight * unit)
        let beltStyle = StrokeStyle(lineWidth: 0.2 * unit, lineCap: .round)
        context.stroke(Capsule().path(in: belt), with: .color(.teal), style: beltStyle)
        var slats = Path()
        var x = belt.minX + belt.height / 2 + (1.6 - beltShift) * unit
        while x < belt.maxX - belt.height / 2 {
            slats.move(to: CGPoint(x: x, y: belt.minY + 0.15 * unit))
            slats.addLine(to: CGPoint(x: x, y: belt.maxY - 0.15 * unit))
            x += 1.6 * unit
        }
        context.stroke(slats, with: .color(.teal.opacity(0.6)), style: beltStyle)

        // Figure: far side first, slightly faded, then the body and the near side.
        let style = StrokeStyle(lineWidth: 0.35 * unit, lineCap: .round, lineJoin: .round)
        func limbs(_ s: Int) -> Path {
            var path = Path()
            let side = pose.sides[s]
            path.addLines([point(pose.hip), point(side.knee), point(side.ankle), point(side.toe)])
            path.addLines([point(pose.shoulder), point(side.elbow), point(side.hand)])
            return path
        }
        context.stroke(limbs(1), with: .color(ink.opacity(0.45)), style: style)
        var torso = Path()
        torso.addLines([point(pose.hip), point(pose.shoulder)])
        let r = WalkerPose.headRadius * unit
        let head = point(pose.head)
        torso.addEllipse(in: CGRect(x: head.x - r, y: head.y - r, width: 2 * r, height: 2 * r))
        context.stroke(torso, with: .color(ink), style: style)
        context.stroke(limbs(0), with: .color(ink), style: style)
    }
}

/// Integrates the stride phase frame by frame, so a speed change alters the pace without a jump.
final class StrideClock {
    private var phase = 0.0
    private var last: TimeInterval?

    func advance(to time: TimeInterval, cyclesPerSecond: Double) -> Double {
        if let last { phase += 2 * .pi * cyclesPerSecond * min(max(time - last, 0), 0.1) }
        last = time
        phase = phase.truncatingRemainder(dividingBy: 2 * .pi)
        return phase
    }
}
