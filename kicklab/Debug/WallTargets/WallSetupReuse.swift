#if DEBUG || WALL_ARCADE
import CoreGraphics

/// In-memory evidence only. Never restored from saved preferences or recordings.
/// Compare against the original hold, not successive reanchors, to prevent drift.
nonisolated struct WallSetupReuse: Equatable, Sendable {
    let corners: [CGPoint]
    let frameSize: CGSize

    func accepts(corners observed: [CGPoint], frameSize current: CGSize) -> Bool {
        guard current == frameSize, current.width > 0, current.height > 0,
              WallBoard.validCalibration(corners), WallBoard.validCalibration(observed) else { return false }
        // The live alignment tracker reanchors small translations. Compare
        // the shape at that offset against the original measured surface.
        let dx = zip(corners, observed).reduce(0.0) { $0 + $1.1.x - $1.0.x } / 4
        let dy = zip(corners, observed).reduce(0.0) { $0 + $1.1.y - $1.0.y } / 4
        guard hypot(dx * current.width, dy * current.height) <= 8 else { return false }
        let translated = corners.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
        return WallBoardAlignment.displacement(translated, observed, size: current)
            <= WallBoardAlignment.tolerancePixels
    }
}
#endif
