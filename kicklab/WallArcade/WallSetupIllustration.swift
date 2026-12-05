#if WALL_ARCADE
import SwiftUI

enum WallSetupStep: Int, CaseIterable {
    case connect, frame, hold

    var label: LocalizedStringKey {
        switch self {
        case .connect: "Connect"
        case .frame: "Frame"
        case .hold: "Ball hold"
        }
    }
}

/// A looping illustration of the instructions. Connection and camera status come from the guide.
struct WallSetupIllustration: View {
    let step: WallSetupStep
    var enabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var visible = false
    @State private var start = Date.now

    var body: some View {
        let animate = enabled && visible && !reduceMotion && scenePhase == .active
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !animate)) { tick in
            let time = max(0, tick.date.timeIntervalSince(start))
            let phase = animate ? time.truncatingRemainder(dividingBy: 6) / 6 : 0.72
            Canvas { context, size in
                WallSetupDrawing(scene: step, phase: phase).draw(in: context, size: size)
            }
        }
        .onScrollVisibilityChange(threshold: 0.15) { visible = $0 }
        .onChange(of: enabled) { _, active in if active { start = .now } }
        .accessibilityHidden(true)
    }
}

private struct WallSetupDrawing {
    let scene: WallSetupStep
    let phase: CGFloat
    let cyan = WallArcadeStyle.cyan
    let lime = TrainingHomeStyle.lime
    let navy = Color(red: 0.035, green: 0.12, blue: 0.18)
    let steel = Color(red: 0.37, green: 0.52, blue: 0.57)

    func draw(in canvas: GraphicsContext, size: CGSize) {
        let bounds = CGRect(origin: .zero, size: size)
        canvas.fill(Path(bounds), with: .linearGradient(Gradient(colors: [navy, .black]),
                    startPoint: CGPoint(x: size.width * 0.55, y: 0), endPoint: CGPoint(x: size.width * 0.3, y: size.height * 1.4)))
        var art = canvas
        let scale = min(size.width / 400, size.height / 164)
        art.translateBy(x: (size.width - 400 * scale) / 2, y: (size.height - 164 * scale) / 2)
        art.scaleBy(x: scale, y: scale)
        glow(in: art, at: CGPoint(x: 258, y: 57), radius: 165, color: cyan.opacity(0.17))
        switch scene {
        case .connect: installation(in: art)
        case .frame:
            var phone = art
            phone.translateBy(x: 201, y: 76)
            phone.scaleBy(x: 2.85, y: 2.85)
            drawPhone(in: phone, alignment: motion(from: 0.14, to: 0.56))
        case .hold: ballHold(in: art)
        }
    }

    // Each movement reaches a resting pose, holds, then eases back before the loop repeats.
    private func motion(from start: CGFloat, to end: CGFloat) -> CGFloat {
        func ease(_ x: CGFloat) -> CGFloat {
            let t = min(1, max(0, x))
            return t * t * (3 - 2 * t)
        }
        return ease((phase - start) / (end - start)) * (1 - ease((phase - 0.85) / 0.15))
    }

    private func path(_ points: [CGPoint], closed: Bool = false) -> Path {
        Path { line in
            guard let first = points.first else { return }
            line.move(to: first)
            for point in points.dropFirst() { line.addLine(to: point) }
            if closed { line.closeSubpath() }
        }
    }

    private func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat) -> Path {
        Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: radius)
    }

    private func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x, y: y, width: w, height: h))
    }

    private func glow(in context: GraphicsContext, at point: CGPoint, radius: CGFloat, color: Color) {
        context.fill(oval(point.x - radius, point.y - radius, 2 * radius, 2 * radius),
                     with: .radialGradient(Gradient(colors: [color, color.opacity(0)]),
                                           center: point, startRadius: 0, endRadius: radius))
    }

    private func panel(in context: GraphicsContext, shape: Path, colors: [Color], from: CGPoint, to: CGPoint) {
        context.fill(shape, with: .linearGradient(Gradient(colors: colors), startPoint: from, endPoint: to))
    }

    private func installation(in art: GraphicsContext) {
        let light = 0.28 + 0.72 * motion(from: 0.01, to: 0.31)
        let alignment = motion(from: 0.30, to: 0.62)
        let lens = CGPoint(x: 143, y: 101)
        let topLeft = CGPoint(x: 196, y: 28), topRight = CGPoint(x: 342, y: 13)
        let bottomRight = CGPoint(x: 342, y: 85), bottomLeft = CGPoint(x: 196, y: 100)
        let screen = path([topLeft, topRight, bottomRight, bottomLeft], closed: true)
        panel(in: art, shape: screen, colors: [cyan.opacity(0.24 + 0.34 * light), navy],
              from: topLeft, to: bottomRight)
        art.stroke(screen, with: .color(cyan.opacity(0.24 + 0.56 * light)), lineWidth: 1)
        let beam = path([lens, topLeft, topRight, bottomRight], closed: true)
        panel(in: art, shape: beam, colors: [.white.opacity(0.63 * light), cyan.opacity(0.22 * light), cyan.opacity(0.03 * light)],
              from: lens, to: CGPoint(x: 314, y: 48))
        art.stroke(path([lens, topLeft]), with: .color(cyan.opacity(0.38 * light)), lineWidth: 0.8)
        var board = art
        board.concatenate(CGAffineTransform(a: 1, b: -15 / 146.0, c: 0, d: 1, tx: 196, ty: 28))
        markers(in: board, rect: CGRect(x: 11, y: 9, width: 124, height: 54), radius: 2.7)
        cross(in: board, center: CGPoint(x: 73, y: 36), radius: 6, color: .white.opacity(0.55))
        drawProjector(in: art)
        glow(in: art, at: lens, radius: 14, color: cyan.opacity(0.60 * light))
        // The landscape phone pivots on its mount to frame all four wall markers.
        let mount = CGPoint(x: 278, y: 136)
        for foot in [CGPoint(x: 253, y: 157), CGPoint(x: 299, y: 159), CGPoint(x: 277, y: 153)] {
            art.stroke(path([mount, foot]), with: .color(steel), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
        var phone = art
        phone.translateBy(x: mount.x, y: mount.y)
        phone.rotate(by: .degrees(-11 * (1 - alignment)))
        phone.translateBy(x: 0, y: -16)
        drawPhone(in: phone, alignment: alignment)
    }

    private func drawProjector(in art: GraphicsContext) {
        art.fill(oval(46, 125, 108, 13), with: .color(.black.opacity(0.6)))
        let near = CGPoint(x: 45, y: 102), far = CGPoint(x: 122, y: 109)
        let top = path([near, CGPoint(x: 74, y: 82), CGPoint(x: 150, y: 88), far], closed: true)
        let side = path([near, far, CGPoint(x: 122, y: 131), CGPoint(x: 45, y: 124)], closed: true)
        let front = path([far, CGPoint(x: 150, y: 88), CGPoint(x: 150, y: 111), CGPoint(x: 122, y: 131)], closed: true)
        panel(in: art, shape: top, colors: [.white, steel], from: near, to: CGPoint(x: 120, y: 82))
        panel(in: art, shape: side, colors: [steel, navy], from: near, to: CGPoint(x: 83, y: 140))
        panel(in: art, shape: front, colors: [steel, navy], from: CGPoint(x: 142, y: 87), to: CGPoint(x: 133, y: 124))
        for i in 0..<11 {
            let x = 52 + CGFloat(i) * 4.2
            let y = 110 + CGFloat(i) * 0.35
            art.stroke(path([CGPoint(x: x, y: y), CGPoint(x: x, y: y + 7)]), with: .color(navy), lineWidth: 2)
        }
        art.fill(oval(104, 115, 3, 2), with: .color(lime))
        var lens = art
        lens.translateBy(x: 142, y: 102)
        lens.rotate(by: .degrees(27))
        lens.fill(oval(-5.3, -9, 10.6, 18), with: .color(.black))
        lens.stroke(oval(-5.3, -9, 10.6, 18), with: .color(.white.opacity(0.8)), lineWidth: 1)
        lens.fill(oval(-3.1, -6.1, 6.2, 12.2), with: .color(cyan))
        lens.fill(oval(-1.6, -4.5, 3.2, 9), with: .color(.white))
    }

    private func markers(in art: GraphicsContext, rect: CGRect, radius: CGFloat) {
        for x in [rect.minX, rect.maxX] {
            for y in [rect.minY, rect.maxY] {
                art.fill(oval(x - radius, y - radius, 2 * radius, 2 * radius), with: .color(.white))
            }
        }
    }

    private func cross(in art: GraphicsContext, center: CGPoint, radius: CGFloat, color: Color) {
        let x = center.x, y = center.y
        art.stroke(path([CGPoint(x: x - radius, y: y), CGPoint(x: x + radius, y: y)]), with: .color(color), lineWidth: 1)
        art.stroke(path([CGPoint(x: x, y: y - radius), CGPoint(x: x, y: y + radius)]), with: .color(color), lineWidth: 1)
    }

    private func drawPhone(in art: GraphicsContext, alignment: CGFloat) {
        let bezel = rounded(-44, -21, 88, 42, 7)
        art.fill(bezel, with: .color(.black))
        art.stroke(bezel, with: .color(steel), lineWidth: 1.9)
        let glass = rounded(-40.6, -17.9, 81.2, 35.8, 4.8)
        panel(in: art, shape: glass, colors: [navy, cyan.opacity(0.37)], from: .zero, to: CGPoint(x: 23, y: 19))
        var view = art
        view.clip(to: glass)
        view.translateBy(x: -9 * (1 - alignment), y: 3 * (1 - alignment))
        let framing = CGRect(x: -25, y: -10, width: 50, height: 20)
        view.stroke(Path(framing), with: .color(cyan.opacity(0.45)), lineWidth: 0.55)
        markers(in: view, rect: framing, radius: 1.05)
        for dx: CGFloat in [-1, 1] {
            for dy: CGFloat in [-1, 1] {
                let x = dx * (28.5 + 2.5 * (1 - alignment)), y = dy * (13 + (1 - alignment))
                art.stroke(path([CGPoint(x: x - dx * 3.5, y: y), CGPoint(x: x, y: y), CGPoint(x: x, y: y - dy * 3.5)]),
                           with: .color(lime), lineWidth: 0.95)
            }
        }
        cross(in: art, center: .zero, radius: 2.4, color: .white.opacity(0.8))
        art.fill(rounded(-39, -4.2, 2.4, 8.4, 1.2), with: .color(.black))
    }

    private func ballHold(in art: GraphicsContext) {
        let arrival = motion(from: 0.02, to: 0.33)
        let fill = motion(from: 0.33, to: 0.72)
        let center = CGPoint(x: 205, y: 80)
        let frame = CGRect(x: 76, y: 17, width: 258, height: 126)
        art.stroke(Path(frame), with: .color(cyan.opacity(0.42)), lineWidth: 1)
        markers(in: art, rect: frame, radius: 2.5)
        glow(in: art, at: center, radius: 72, color: cyan.opacity(0.26))
        let ring = oval(center.x - 39, center.y - 39, 78, 78)
        art.stroke(ring, with: .color(.white.opacity(0.24)), lineWidth: 3.5)
        var progress = Path()
        progress.addArc(center: center, radius: 39, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * fill), clockwise: false)
        art.stroke(progress, with: .color(lime), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
        cross(in: art, center: center, radius: 5, color: .white)
        let x = center.x - 76 * (1 - arrival), y = center.y + 26 * (1 - arrival)
        let ball = CGRect(x: x - 27, y: y - 27, width: 54, height: 54)
        var symbol = art.resolve(Image(systemName: "soccerball"))
        symbol.shading = .color(navy)
        art.fill(Path(ellipseIn: ball.insetBy(dx: 1, dy: 1)), with: .radialGradient(
            Gradient(colors: [.white, .white, steel]), center: CGPoint(x: x - 9, y: y - 13), startRadius: 0, endRadius: 43))
        art.draw(symbol, in: ball)
    }
}
#endif
