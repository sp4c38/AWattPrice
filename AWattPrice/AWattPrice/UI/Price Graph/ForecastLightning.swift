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

/// Short anime-style lightning shooting out of the forecast button while the graph moves to the predicted prices.
struct ForecastLightning: View {
    static let duration: TimeInterval = 0.85

    let origin: CGPoint
    let startDate: Date

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, size in
                let time = timeline.date.timeIntervalSince(startDate)
                guard time >= 0, time < Self.duration else { return }

                context.opacity = 0.85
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
        LightningBolt(corners: [UnitPoint(x: 0.72, y: 0.3)], start: 0.02, growth: 0.12, hold: 0.18, width: 9, zigzag: 20),
        // Jumps from one side of the screen to the other.
        LightningBolt(
            corners: [UnitPoint(x: 0.08, y: 0.68), UnitPoint(x: 0.92, y: 0.44)],
            start: 0.08, growth: 0.26, hold: 0.16, width: 9, zigzag: 18
        ),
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
                for _ in 0..<bolt.corners.count {
                    ribbons.append((branch(of: spine, using: &random), width * 0.5, 1))
                }
            }

            for ribbon in ribbons {
                outlines.addPath(shape(along: ribbon.spine, width: ribbon.width + 3 * (1 - fading), progress: ribbon.progress))
                colors.addPath(shape(along: ribbon.spine, width: ribbon.width, progress: ribbon.progress))
                cores.addPath(shape(along: ribbon.spine, width: ribbon.width * 0.45, progress: ribbon.progress))
            }
        }
        guard outlines.isEmpty == false else { return }

        context.drawLayer { layer in
            layer.addFilter(.blur(radius: 10))
            layer.fill(outlines, with: .color(Self.electric.opacity(0.6)))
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
    func drawImpactStar(at time: TimeInterval, in context: inout GraphicsContext) {
        let growth = min(time / 0.07, 1)
        let size = growth * max(0, 1 - max(0, time - 0.14) / 0.22)
        guard size > 0 else { return }

        for (scale, color) in [(1.18, Self.outline), (1, Self.electric), (0.62, .white)] {
            var random = DrawingRandom(5, drawing(at: time))
            var star = Path()
            let spikes = 13
            star.addLines((0..<spikes * 2).map { index in
                let angle = Double(index) / Double(spikes * 2) * 2 * .pi + .random(in: -0.08...0.08, using: &random)
                let length = index.isMultiple(of: 2) ? Double.random(in: 30...54, using: &random) : 18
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

        for _ in 0..<14 {
            let angle = Double.random(in: .pi * 0.98...(.pi * 1.62), using: &random)
            let speed = Double.random(in: 250...900, using: &random)
            let start = Double.random(in: 0...0.15, using: &random)
            let life = Double.random(in: 0.35...0.65, using: &random)
            let length = Double.random(in: 6...14, using: &random)
            let age = time - start
            guard age > 0, age < life else { continue }

            let travelled = speed * (1 - exp(-3.2 * age)) / 3.2
            let position = CGPoint(x: origin.x + cos(angle) * travelled, y: origin.y + sin(angle) * travelled + 420 * age * age)
            let direction = atan2(sin(angle) * speed * exp(-3.2 * age) + 840 * age, cos(angle) * speed * exp(-3.2 * age))
            let remaining = 1 - age / life
            outlines.addPath(spark(at: position, direction: direction, length: length * remaining + 4, width: 5 * remaining + 1.5))
            cores.addPath(spark(at: position, direction: direction, length: length * remaining, width: 3 * remaining))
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
