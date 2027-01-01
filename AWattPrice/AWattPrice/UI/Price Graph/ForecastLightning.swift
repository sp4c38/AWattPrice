//
//  ForecastLightning.swift
//  AWattPriceApp
//

import SwiftUI

/// Reports where the forecast button is, so that the lightning can start there.
struct ForecastButtonCenterKey: PreferenceKey {
    static let defaultValue: Anchor<CGPoint>? = nil

    static func reduce(value: inout Anchor<CGPoint>?, nextValue: () -> Anchor<CGPoint>?) {
        value = value ?? nextValue()
    }
}

/// Anime-style lightning shooting out of the forecast button while the graph moves to the predicted prices.
struct ForecastLightning: View {
    static let duration: TimeInterval = 1.3

    let origin: CGPoint
    let startDate: Date

    @Environment(\.accessibilityDimFlashingLights) private var dimsFlashingLights

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, size in
                let time = timeline.date.timeIntervalSince(startDate)
                guard time >= 0, time < Self.duration else { return }

                if dimsFlashingLights == false {
                    drawFlash(at: time, in: &context, size: size)
                }
                drawFocusLines(at: time, in: &context, size: size)
                drawBolts(at: time, in: &context, size: size)
                drawImpactStar(at: time, in: &context)
                drawSparks(at: time, in: &context)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Bolts

private struct LightningBolt {
    /// The points the bolt runs through after the button, relative to the size of the screen.
    let corners: [UnitPoint]
    let start: TimeInterval
    let growth: TimeInterval
    let hold: TimeInterval
    let width: CGFloat
    let zigzag: CGFloat

    static let fade: TimeInterval = 0.16

    static let all = [
        LightningBolt(corners: [UnitPoint(x: 0.04, y: 0.52)], start: 0.02, growth: 0.09, hold: 0.24, width: 17, zigzag: 30),
        LightningBolt(corners: [UnitPoint(x: 0.62, y: 0.04)], start: 0.07, growth: 0.10, hold: 0.26, width: 20, zigzag: 34),
        // Jumps from one side of the screen to the other.
        LightningBolt(
            corners: [UnitPoint(x: 0.02, y: 0.74), UnitPoint(x: 0.98, y: 0.5), UnitPoint(x: 0.03, y: 0.27), UnitPoint(x: 0.9, y: 0.06)],
            start: 0.16, growth: 0.34, hold: 0.22, width: 22, zigzag: 24
        ),
        LightningBolt(corners: [UnitPoint(x: 0.97, y: 0.18)], start: 0.26, growth: 0.09, hold: 0.2, width: 14, zigzag: 22),
        LightningBolt(corners: [UnitPoint(x: 0.16, y: 0.1)], start: 0.38, growth: 0.11, hold: 0.24, width: 19, zigzag: 36),
        LightningBolt(corners: [UnitPoint(x: 0.3, y: 0.84)], start: 0.5, growth: 0.07, hold: 0.16, width: 11, zigzag: 18),
    ]
}

/// Random numbers that are the same for every frame showing the same drawing.
private struct DrawingRandom: RandomNumberGenerator {
    private var state: UInt64

    init(_ values: Int...) {
        state = values.reduce(0x9E37_79B9_7F4A_7C15) { ($0 ^ UInt64(bitPattern: Int64($1))) &* 0xBF58_476D_1CE4_E5B9 }
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

private extension ForecastLightning {
    static let outline = Color(red: 0.07, green: 0.2, blue: 0.8)
    static let electric = Color(red: 0.3, green: 0.76, blue: 1)

    /// Like in hand-drawn animation, the shapes only change several times a second instead of every frame.
    func drawing(at time: TimeInterval) -> Int {
        Int(time / 0.06)
    }

    func drawBolts(at time: TimeInterval, in context: inout GraphicsContext, size: CGSize) {
        var outlines = Path()
        var colors = Path()
        var cores = Path()

        for (index, bolt) in LightningBolt.all.enumerated() {
            let age = time - bolt.start
            guard age > 0, age < bolt.growth + bolt.hold + LightningBolt.fade else { continue }

            let progress = min(age / bolt.growth, 1)
            let fading = max(0, age - bolt.growth - bolt.hold) / LightningBolt.fade
            // Gets thinner instead of more transparent, which keeps the edges sharp.
            let width = bolt.width * (1 - fading)
            var random = DrawingRandom(index, drawing(at: time))

            let corners = [origin] + bolt.corners.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
            let spine = zigzag(through: corners, amount: bolt.zigzag, using: &random)
            var ribbons = [(spine: spine, width: width, progress: progress)]

            if progress == 1 {
                for _ in 0..<(bolt.corners.count + 2) {
                    ribbons.append((branch(of: spine, using: &random), width * 0.5, 1))
                }
            }

            for ribbon in ribbons {
                outlines.addPath(shape(along: ribbon.spine, width: ribbon.width + 5 * (1 - fading), progress: ribbon.progress))
                colors.addPath(shape(along: ribbon.spine, width: ribbon.width, progress: ribbon.progress))
                cores.addPath(shape(along: ribbon.spine, width: ribbon.width * 0.45, progress: ribbon.progress))
            }
        }
        guard outlines.isEmpty == false else { return }

        context.drawLayer { layer in
            layer.addFilter(.blur(radius: 16))
            layer.fill(outlines, with: .color(Self.electric.opacity(0.9)))
        }
        context.fill(outlines, with: .color(Self.outline))
        context.fill(colors, with: .color(Self.electric))
        context.fill(cores, with: .color(.white))
    }

    func zigzag(through corners: [CGPoint], amount: CGFloat, using random: inout DrawingRandom) -> [CGPoint] {
        var points = [corners[0]]
        for (start, end) in zip(corners, corners.dropFirst()) {
            let length = hypot(end.x - start.x, end.y - start.y)
            guard length > 0 else { continue }
            let normal = CGVector(dx: -(end.y - start.y) / length, dy: (end.x - start.x) / length)
            let count = max(4, Int(length / 48))

            for index in 1..<count {
                let position = (CGFloat(index) + .random(in: -0.3...0.3, using: &random)) / CGFloat(count)
                let side: CGFloat = index.isMultiple(of: 2) ? 1 : -1
                let offset = side * amount * .random(in: 0.35...1, using: &random)
                points.append(CGPoint(
                    x: start.x + (end.x - start.x) * position + normal.dx * offset,
                    y: start.y + (end.y - start.y) * position + normal.dy * offset
                ))
            }
            points.append(end)
        }
        return points
    }

    func branch(of spine: [CGPoint], using random: inout DrawingRandom) -> [CGPoint] {
        let index = Int.random(in: 1..<max(2, spine.count - 1), using: &random)
        let start = spine[index]
        let previous = spine[index - 1]
        let direction = atan2(start.y - previous.y, start.x - previous.x) + .random(in: -0.9...0.9, using: &random)
        let length = CGFloat.random(in: 50...130, using: &random)
        let end = CGPoint(x: start.x + cos(direction) * length, y: start.y + sin(direction) * length)
        return zigzag(through: [start, end], amount: 12, using: &random)
    }

    /// A closed shape following the points that ends in a tip.
    func shape(along spine: [CGPoint], width: CGFloat, progress: Double) -> Path {
        var points = [spine[0]]
        var distances: [CGFloat] = [0]
        let lengths = zip(spine, spine.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        let visibleLength = lengths.reduce(0, +) * progress

        for (index, length) in lengths.enumerated() {
            let distance = distances[distances.count - 1]
            guard distance < visibleLength, length > 0 else { break }
            let share = min(1, (visibleLength - distance) / length)
            points.append(CGPoint(
                x: spine[index].x + (spine[index + 1].x - spine[index].x) * share,
                y: spine[index].y + (spine[index + 1].y - spine[index].y) * share
            ))
            distances.append(distance + length * share)
        }
        guard points.count > 1, width > 0 else { return Path() }

        var left: [CGPoint] = []
        var right: [CGPoint] = []
        for index in points.indices {
            let before = points[max(index - 1, 0)]
            let after = points[min(index + 1, points.count - 1)]
            let length = max(hypot(after.x - before.x, after.y - before.y), 1)
            let half = width / 2 * pow(1 - distances[index] / visibleLength, 0.6)
            let normal = CGVector(dx: -(after.y - before.y) / length * half, dy: (after.x - before.x) / length * half)
            left.append(CGPoint(x: points[index].x + normal.dx, y: points[index].y + normal.dy))
            right.append(CGPoint(x: points[index].x - normal.dx, y: points[index].y - normal.dy))
        }

        var path = Path()
        path.addLines(left + right.reversed())
        path.closeSubpath()
        return path
    }
}

// MARK: - Impact

private extension ForecastLightning {
    /// One short flash. Several in a row could be dangerous for people with photosensitive epilepsy.
    func drawFlash(at time: TimeInterval, in context: inout GraphicsContext, size: CGSize) {
        let strength = max(0, 1 - time / 0.22)
        guard strength > 0 else { return }
        context.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .radialGradient(
                Gradient(colors: [.white.opacity(0.9 * strength), Self.electric.opacity(0.35 * strength), Self.electric.opacity(0.1 * strength)]),
                center: origin,
                startRadius: 0,
                endRadius: size.height * 0.75
            )
        )
    }

    /// The lines pointing at the action that are typical for manga.
    func drawFocusLines(at time: TimeInterval, in context: inout GraphicsContext, size: CGSize) {
        let strength = max(0, 1 - time / 0.42)
        guard strength > 0 else { return }
        var random = DrawingRandom(77, drawing(at: time))
        let outerRadius = hypot(size.width, size.height)
        var lines = Path()

        for _ in 0..<34 {
            let angle = Double.random(in: .pi * 0.95...(.pi * 1.6), using: &random)
            let halfWidth = Double.random(in: 0.004...0.014, using: &random)
            let innerRadius = CGFloat.random(in: 190...430, using: &random)
            lines.addLines([
                CGPoint(x: origin.x + cos(angle) * innerRadius, y: origin.y + sin(angle) * innerRadius),
                CGPoint(x: origin.x + cos(angle - halfWidth) * outerRadius, y: origin.y + sin(angle - halfWidth) * outerRadius),
                CGPoint(x: origin.x + cos(angle + halfWidth) * outerRadius, y: origin.y + sin(angle + halfWidth) * outerRadius),
            ])
            lines.closeSubpath()
        }
        context.fill(lines, with: .color(Self.outline.opacity(0.35 * strength)))
    }

    func drawImpactStar(at time: TimeInterval, in context: inout GraphicsContext) {
        let growth = min(time / 0.07, 1)
        let size = growth * max(0, 1 - max(0, time - 0.3) / 0.3)
        guard size > 0 else { return }

        for (scale, color) in [(1.18, Self.outline), (1, Self.electric), (0.62, .white)] {
            var random = DrawingRandom(5, drawing(at: time))
            var star = Path()
            let spikes = 13
            star.addLines((0..<spikes * 2).map { index in
                let angle = Double(index) / Double(spikes * 2) * 2 * .pi + .random(in: -0.08...0.08, using: &random)
                let length = index.isMultiple(of: 2) ? Double.random(in: 62...118, using: &random) : 34
                return CGPoint(x: origin.x + cos(angle) * length * scale * size, y: origin.y + sin(angle) * length * scale * size)
            })
            star.closeSubpath()
            context.fill(star, with: .color(color))
        }
    }

    func drawSparks(at time: TimeInterval, in context: inout GraphicsContext) {
        var random = DrawingRandom(11)
        var outlines = Path()
        var cores = Path()

        for _ in 0..<30 {
            let angle = Double.random(in: .pi * 0.98...(.pi * 1.62), using: &random)
            let speed = Double.random(in: 350...1500, using: &random)
            let start = Double.random(in: 0...0.35, using: &random)
            let life = Double.random(in: 0.4...0.85, using: &random)
            let length = Double.random(in: 9...24, using: &random)
            let age = time - start
            guard age > 0, age < life else { continue }

            let travelled = speed * (1 - exp(-3.2 * age)) / 3.2
            let position = CGPoint(x: origin.x + cos(angle) * travelled, y: origin.y + sin(angle) * travelled + 420 * age * age)
            let direction = atan2(sin(angle) * speed * exp(-3.2 * age) + 840 * age, cos(angle) * speed * exp(-3.2 * age))
            let remaining = 1 - age / life
            outlines.addPath(spark(at: position, direction: direction, length: length * remaining + 4, width: 7 * remaining + 2))
            cores.addPath(spark(at: position, direction: direction, length: length * remaining, width: 4 * remaining))
        }
        context.fill(outlines, with: .color(Self.outline))
        context.fill(cores, with: .color(.white))
    }

    func spark(at center: CGPoint, direction: Double, length: Double, width: Double) -> Path {
        let along = CGVector(dx: cos(direction) * length / 2, dy: sin(direction) * length / 2)
        let across = CGVector(dx: -sin(direction) * width / 2, dy: cos(direction) * width / 2)
        var path = Path()
        path.addLines([
            CGPoint(x: center.x + along.dx, y: center.y + along.dy),
            CGPoint(x: center.x + across.dx, y: center.y + across.dy),
            CGPoint(x: center.x - along.dx, y: center.y - along.dy),
            CGPoint(x: center.x - across.dx, y: center.y - across.dy),
        ])
        path.closeSubpath()
        return path
    }
}

/// Shakes the view for a moment, as if the lightning had hit it.
struct LightningShakeModifier: ViewModifier {
    let trigger: Date?

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: CGSize.zero, trigger: trigger) { view, offset in
            view.offset(offset)
        } keyframes: { _ in
            KeyframeTrack {
                LinearKeyframe(CGSize(width: -7, height: 4), duration: trigger == nil ? 0.001 : 0.04)
                LinearKeyframe(CGSize(width: 6, height: -5), duration: trigger == nil ? 0.001 : 0.05)
                LinearKeyframe(CGSize(width: -4, height: -2), duration: trigger == nil ? 0.001 : 0.05)
                LinearKeyframe(CGSize(width: 3, height: 2), duration: trigger == nil ? 0.001 : 0.05)
                LinearKeyframe(.zero, duration: trigger == nil ? 0.001 : 0.06)
            }
        }
    }
}
