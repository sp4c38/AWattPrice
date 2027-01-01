//
//  ForecastLightning.swift
//  AWattPriceApp
//

import SwiftUI

/// Reports where the forecast button and the graph are, so that the lightning can go from one to the other.
struct ForecastLightningAnchorsKey: PreferenceKey {
    struct Anchors {
        var button: Anchor<CGPoint>?
        var graph: Anchor<CGRect>?
    }

    static let defaultValue = Anchors()

    static func reduce(value: inout Anchors, nextValue: () -> Anchors) {
        let next = nextValue()
        value.button = value.button ?? next.button
        value.graph = value.graph ?? next.graph
    }
}

/// Short anime-style lightning from the forecast button to the bottom of the graph, where the predicted prices come up.
struct ForecastLightning: View {
    static let duration: TimeInterval = 1.15
    /// When the lightning reaches the bottom of the graph.
    static let strikeTime: TimeInterval = 0.13

    let origin: CGPoint
    /// The lightning strikes at the bottom edge.
    let ground: CGRect
    let startDate: Date

    private var strike: CGPoint {
        CGPoint(x: ground.minX + ground.width * 0.42, y: ground.maxY - PricesLayout.graphBottomPadding)
    }

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, _ in
                let time = timeline.date.timeIntervalSince(startDate)
                guard time >= 0, time < Self.duration else { return }

                context.opacity = 0.88
                drawGlow(at: time - Self.strikeTime, in: &context)
                drawBolt(at: time, in: &context)
                drawImpactStar(at: time - Self.strikeTime, in: &context)
                drawSparks(at: time - Self.strikeTime, in: &context)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Bolt

/// Leaves the main bolt on its way down and ends in the air.
private struct LightningBranch {
    /// Where on the main bolt it starts.
    let position: Double
    /// Relative to the size of the graph.
    let direction: CGVector

    static let all = [
        LightningBranch(position: 0.2, direction: CGVector(dx: -0.52, dy: 0.15)),
        LightningBranch(position: 0.45, direction: CGVector(dx: 0.32, dy: 0.17)),
        LightningBranch(position: 0.58, direction: CGVector(dx: -0.36, dy: 0.18)),
        LightningBranch(position: 0.78, direction: CGVector(dx: 0.32, dy: 0.12)),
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

    func drawBolt(at time: TimeInterval, in context: inout GraphicsContext) {
        let hold = 0.29
        let fading = max(0, time - Self.strikeTime - hold) / 0.21
        guard fading < 1 else { return }

        let progress = min(time / Self.strikeTime, 1)
        // Gets thinner instead of more transparent, which keeps the edges sharp.
        let width = 11.5 * (1 - fading)
        var random = DrawingRandom(0, drawing(at: time))
        // The button is on the right, so the way down bends to the left to fill the graph more evenly.
        let main = zigzag(from: origin, to: strike, amount: 24, bend: ground.width * 0.13, using: &random)
        // Still wide where it strikes.
        var bolts = [(spine: main, width: width, taper: 0.25, progress: progress)]

        for branch in LightningBranch.all where progress > branch.position {
            let start = main[Int(Double(main.count - 1) * branch.position)]
            let end = CGPoint(x: start.x + branch.direction.dx * ground.width, y: start.y + branch.direction.dy * ground.height)
            let spine = zigzag(from: start, to: end, amount: 14, using: &random)
            bolts.append((spine, width * 0.55, 0.6, min((progress - branch.position) / (1 - branch.position), 1)))
        }

        var outlines = Path()
        var colors = Path()
        var cores = Path()
        for bolt in bolts {
            outlines.addPath(shape(along: bolt.spine, width: bolt.width + 3 * (1 - fading), taper: bolt.taper, progress: bolt.progress))
            colors.addPath(shape(along: bolt.spine, width: bolt.width, taper: bolt.taper, progress: bolt.progress))
            cores.addPath(shape(along: bolt.spine, width: bolt.width * 0.45, taper: bolt.taper, progress: bolt.progress))
        }

        context.drawLayer { layer in
            layer.addFilter(.blur(radius: 12))
            layer.fill(outlines, with: .color(Self.electric.opacity(0.6)))
        }
        context.fill(outlines, with: .color(Self.outline))
        context.fill(colors, with: .color(Self.electric))
        context.fill(cores, with: .color(.white))
    }

    func zigzag(
        from start: CGPoint,
        to end: CGPoint,
        amount: CGFloat,
        bend: CGFloat = 0,
        using random: inout DrawingRandom
    ) -> [CGPoint] {
        let length = max(hypot(end.x - start.x, end.y - start.y), 1)
        let normal = CGVector(dx: -(end.y - start.y) / length, dy: (end.x - start.x) / length)
        let count = max(4, Int(length / 48))

        let corners = (1..<count).map { index in
            let position = (CGFloat(index) + .random(in: -0.3...0.3, using: &random)) / CGFloat(count)
            let side: CGFloat = index.isMultiple(of: 2) ? 1 : -1
            let offset = side * amount * .random(in: 0.35...1, using: &random) + bend * sin(position * .pi)
            return CGPoint(
                x: start.x + (end.x - start.x) * position + normal.dx * offset,
                y: start.y + (end.y - start.y) * position + normal.dy * offset
            )
        }
        return [start] + corners + [end]
    }

    /// A closed shape following the points that ends in a tip.
    ///
    /// The lower the taper, the longer the shape stays wide.
    func shape(along spine: [CGPoint], width: CGFloat, taper: Double, progress: Double) -> Path {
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
            let half = width / 2 * pow(1 - distances[index] / visibleLength, taper)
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
    /// Lights up the place around the strike.
    func drawGlow(at time: TimeInterval, in context: inout GraphicsContext) {
        let strength = min(time / 0.07, 1) * (1 - max(0, time - 0.15) / 0.4)
        guard time > 0, strength > 0 else { return }

        let radius = ground.width * 0.6
        context.fill(
            Path(ellipseIn: CGRect(x: strike.x - radius, y: strike.y - radius, width: radius * 2, height: radius * 2)),
            with: .radialGradient(
                Gradient(colors: [Self.electric.opacity(0.4 * strength), Self.electric.opacity(0)]),
                center: strike,
                startRadius: 0,
                endRadius: radius
            )
        )
    }

    func drawImpactStar(at time: TimeInterval, in context: inout GraphicsContext) {
        guard time > 0 else { return }
        let growth = min(time / 0.07, 1)
        let size = growth * max(0, 1 - max(0, time - 0.27) / 0.25)
        guard size > 0 else { return }

        for (scale, color) in [(1.18, Self.outline), (1, Self.electric), (0.62, .white)] {
            var random = DrawingRandom(5, drawing(at: time))
            var star = Path()
            let spikes = 13
            star.addLines((0..<spikes * 2).map { index in
                let angle = Double(index) / Double(spikes * 2) * 2 * .pi + .random(in: -0.08...0.08, using: &random)
                let length = index.isMultiple(of: 2) ? Double.random(in: 36...66, using: &random) : 21
                // Flatter below the edge that the lightning hits.
                let height = sin(angle) * (sin(angle) > 0 ? 0.4 : 1)
                return CGPoint(x: strike.x + cos(angle) * length * scale * size, y: strike.y + height * length * scale * size)
            })
            star.closeSubpath()
            context.fill(star, with: .color(color))
        }
    }

    func drawSparks(at time: TimeInterval, in context: inout GraphicsContext) {
        var random = DrawingRandom(11)
        var outlines = Path()
        var cores = Path()

        for _ in 0..<25 {
            let angle = Double.random(in: .pi * 1.1...(.pi * 1.9), using: &random)
            let speed = Double.random(in: 280...1050, using: &random)
            let start = Double.random(in: 0...0.28, using: &random)
            let life = Double.random(in: 0.38...0.72, using: &random)
            let length = Double.random(in: 7...16, using: &random)
            let age = time - start
            guard age > 0, age < life else { continue }

            let travelled = speed * (1 - exp(-3.2 * age)) / 3.2
            let position = CGPoint(x: strike.x + cos(angle) * travelled, y: strike.y + sin(angle) * travelled + 420 * age * age)
            guard position.y < strike.y else { continue }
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
