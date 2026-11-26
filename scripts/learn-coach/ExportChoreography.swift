import Foundation
import simd

/// Compile with LearnCurriculum.swift and CoachChoreography.swift. This exports
/// the same lesson/contact clock used by the in-app fallback for offline renders.
@main
struct ExportChoreography {
    static func main() throws {
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        func vector(_ v: SIMD3<Float>) -> [Float] { [v.x, -v.z, v.y] }
        var manifest: [[String: Any]] = []
        var exported: Set<CoachMotion> = []
        // One file per built-in move, named after the first lesson that has it as its own move
        // (a fallback such as Find your laces borrowing touch-and-catch is not exported twice).
        for lesson in LearnLesson.all {
            guard let motion = CoachMotion(rawValue: lesson.move.rawValue), motion != .lowTouches,
                  exported.insert(motion).inserted else { continue }
            let plan = CoachChoreography(motion)
            let fps = 30
            let count = Int(ceil(Double(plan.duration) * Double(fps)))
            var samples: [[String: Any]] = []
            func encode(_ t: Float, playbackTime: Double) -> [String: Any] {
                let pose = plan.sample(seconds: t)
                var row: [String: Any] = [
                    "time": playbackTime, "sourceTime": t,
                    "ball": vector(pose.ball), "pelvis": vector(pose.pelvis),
                    "lean": pose.lean, "roll": pose.roll, "twist": pose.twist,
                    "held": pose.held, "grip": pose.grip, "readiness": pose.handReadiness,
                    "catchTarget": vector(pose.catchTarget), "headPitch": pose.headPitch,
                    "headYaw": pose.headYaw, "spin": pose.spin, "phase": pose.phase
                ]
                for side in CoachSide.allCases {
                    let key = side == .left ? "negative" : "positive"
                    row[key] = ["foot": vector(pose.foot(side).position), "pitch": pose.foot(side).pitch,
                                "hand": vector(pose.hand(side)), "knee": vector(pose.knee(side))]
                }
                return row
            }
            for i in 0...count {
                let t = Float(i) / Float(count) * plan.duration
                samples.append(encode(t, playbackTime: Double(i) / Double(fps)))
            }
            let contacts: [[String: Any]] = plan.contacts.map {
                ["time": $0.time, "side": $0.side.sign, "kind": String(describing: $0.kind), "point": vector(plan.contactPosition($0)), "pose": encode($0.time, playbackTime: Double($0.time))]
            }
            let data: [String: Any] = ["id": lesson.id, "motion": motion.rawValue, "title": lesson.title,
                "fps": fps, "frameCount": count, "duration": Double(count) / Double(fps),
                "sourceDuration": plan.duration, "release": plan.release, "catchTime": plan.catchTime as Any? ?? NSNull(),
                "contacts": contacts, "frames": samples]
            try JSONSerialization.data(withJSONObject: data, options: [.prettyPrinted, .sortedKeys])
                .write(to: output.appendingPathComponent(motion.rawValue + ".json"))
            manifest.append(["id": lesson.id, "motion": motion.rawValue, "frames": count, "duration": Double(count) / Double(fps)])
        }
        try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
            .write(to: output.appendingPathComponent("manifest.json"))
        print("Exported \(manifest.count) lesson choreographies; low touches retains its cleaned capture.")
    }
}
