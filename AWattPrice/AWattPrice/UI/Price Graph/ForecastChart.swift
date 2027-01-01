//
//  ForecastChart.swift
//  AWattPriceApp
//

import SwiftUI

enum ForecastPalette {
    static let accent = Color(red: 0.16, green: 0.42, blue: 0.95)
    static let colors = [Color(red: 0.36, green: 0.78, blue: 0.98), Color(red: 0.24, green: 0.36, blue: 0.94)]
    static let gradient = LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
}

/// Turns the bar graph into the curve with the forecast and back.
///
/// The first picture of the forecast chart looks like the bar graph, so that one can take the place of the other unnoticed.
struct PriceGraphForecastTransition<Graph: View>: View, Animatable {
    private let prices: ForecastChartPrices
    private let graphShowsHours: Bool
    private let graph: Graph
    private var progress: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    init(
        publishedPrices: [EnergyPricePoint],
        forecastPrices: [EnergyPricePoint],
        showsForecast: Bool,
        graphShowsHours: Bool,
        @ViewBuilder graph: () -> Graph
    ) {
        prices = ForecastChartPrices(published: publishedPrices, forecast: forecastPrices)
        progress = showsForecast ? 1 : 0
        self.graphShowsHours = graphShowsHours
        self.graph = graph()
    }

    private var graphOpacity: CGFloat {
        if reduceMotion {
            return 1 - progress
        }
        // The chart has no 15-minute bars.
        return graphShowsHours ? (progress > 0 ? 0 : 1) : max(1 - progress * 6, 0)
    }

    var body: some View {
        ZStack {
            if progress > 0 {
                ForecastChart(prices: prices, progress: reduceMotion ? 1 : progress)
                    .padding(.leading, PricesLayout.graphLeadingPadding)
                    .padding(.trailing, PricesLayout.graphTrailingPadding)
                    .padding(.bottom, PricesLayout.graphBottomPadding)
                    .padding(.top, PricesLayout.graphTopPadding)
                    .opacity(reduceMotion ? progress : 1)
                    .allowsHitTesting(progress > 0.5)
            }

            graph
                .opacity(graphOpacity)
                .animation(nil, value: progress > 0)
                .allowsHitTesting(progress == 0)
                .accessibilityHidden(progress > 0)
        }
    }
}

struct ForecastChartPrices {
    struct Hour: Identifiable {
        let index: Int
        let price: Double
        let isForecast: Bool
        let hourOfDay: Int
        let day: Date
        let isDayStart: Bool
        let timeText: String
        let intervalText: String
        let dayText: String
        let priceText: String

        var id: Int { index }
    }

    /// The hours with the lowest and the highest price.
    struct Extremes {
        let lowest: Int?
        let highest: Int?

        init(hours: some Collection<Hour>) {
            lowest = hours.min { $0.price < $1.price }?.index
            highest = hours.max { $0.price < $1.price }?.index
        }
    }

    let hours: [Hour]
    let publishedCount: Int
    let publishedMetrics: EnergyPriceGraphMetrics
    let metrics: EnergyPriceGraphMetrics
    /// The ones the bar graph shows.
    let publishedExtremes: Extremes
    let extremes: Extremes

    init(published: [EnergyPricePoint], forecast: [EnergyPricePoint]) {
        let publishedHours = Self.hourlyPrices(published)
        let prices = publishedHours + Self.hourlyPrices(forecast)
        let calendar = Calendar.market
        let timeFormat = Date.FormatStyle.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).inMarketTimeZone
        let dayFormat = Date.FormatStyle.dateTime.weekday(.abbreviated).day().inMarketTimeZone
        var hours: [Hour] = []

        for (index, price) in prices.enumerated() {
            let isForecast = index >= publishedHours.count
            let hourOfDay = calendar.component(.hour, from: price.startTime)
            let day = calendar.startOfDay(for: price.startTime)
            let intervalText = "\(price.startTime.formatted(timeFormat))-\(price.endTime.formatted(timeFormat))"

            hours.append(Hour(
                index: index,
                price: price.marketprice,
                isForecast: isForecast,
                hourOfDay: hourOfDay,
                day: day,
                isDayStart: hours.last.map { $0.day != day } ?? false,
                timeText: calendar.component(.minute, from: price.startTime) == 0 ? String(format: "%02d", hourOfDay) : intervalText,
                intervalText: intervalText,
                dayText: price.startTime.formatted(dayFormat),
                // Decimals would suggest that the forecast is more exact than it is.
                priceText: price.marketprice.formatted(.number.precision(.fractionLength(isForecast ? 0 : 2)))
            ))
        }

        self.hours = hours
        publishedCount = publishedHours.count
        publishedMetrics = EnergyPriceGraphMetrics(prices: published)
        metrics = EnergyPriceGraphMetrics(prices: published + forecast)
        publishedExtremes = Extremes(hours: hours.prefix(publishedHours.count))
        extremes = Extremes(hours: hours)
    }

    private static func hourlyPrices(_ prices: [EnergyPricePoint]) -> [EnergyPricePoint] {
        Dictionary(grouping: prices) { ($0.startTime.timeIntervalSince1970 / 3600).rounded(.down) }
            .values
            .compactMap { points in
                guard var price = points.min(by: { $0.startTime < $1.startTime }) else { return nil }
                price.endTime = points.map(\.endTime).max() ?? price.endTime
                price.marketprice = points.map(\.marketprice).reduce(0, +) / Double(points.count)
                return price
            }
            .sorted { $0.startTime < $1.startTime }
    }
}

/// Shows the published prices and the forecast following them as one curve from top to bottom.
///
/// All prices share one scale, so that they can be compared. The scale and the labels are the ones of the bar graph.
private struct ForecastChart: View {
    private typealias Hour = ForecastChartPrices.Hour

    private static let labelHeight: CGFloat = 18
    /// The line and the points may stick out of the chart by this distance.
    private static let overflow: CGFloat = 6
    /// How far the curve goes on above and below the chart while it fades out.
    private static let fadeDistance: CGFloat = 10
    /// How far inside the chart the curve starts to fade out.
    private static let innerFadeDistance: CGFloat = 8
    /// The colors of the published prices and the forecast blend into each other this far before and after the change.
    private static let colorBlendDistance: CGFloat = 6
    private static let selectionPointSize: CGFloat = 14

    let prices: ForecastChartPrices
    /// 0: Like the bar graph. Then the bars are pushed together from below, and at the end they melt into the curve.
    let progress: CGFloat

    @State private var selectedIndex: Int?

    private var curveOpacity: CGFloat { smoothStep((progress - 0.45) / 0.55) }
    /// For the labels that only have enough space in the bar graph.
    private var hourlyLabelOpacity: CGFloat { 1 - smoothStep(progress / 0.35) }

    private func smoothStep(_ value: CGFloat) -> CGFloat {
        let value = min(max(value, 0), 1)
        return value * value * (3 - 2 * value)
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let plotHeight = max(
                geometry.size.height - EnergyPriceGraphLayout.axisHeight - EnergyPriceGraphLayout.plotTopPadding,
                0
            )
            let forecastCount = prices.hours.count - prices.publishedCount
            let rowHeight = plotHeight / max(CGFloat(prices.publishedCount) + CGFloat(forecastCount) * progress, 1)
            let finalRowHeight = plotHeight / CGFloat(max(prices.hours.count, 1))
            let metrics = prices.publishedMetrics.interpolated(to: prices.metrics, progress: progress)

            VStack(spacing: EnergyPriceGraphLayout.plotTopPadding) {
                EnergyPriceGraphAxis(metrics: metrics, plotWidth: width)

                ZStack(alignment: .topLeading) {
                    drawing(metrics: metrics, width: width, plotHeight: plotHeight, rowHeight: rowHeight)

                    labels(
                        rowHeight: rowHeight,
                        plotHeight: plotHeight,
                        // How many hours need to be between two labels so that they don't touch each other.
                        minimumDistance: max(Int((Self.labelHeight / max(finalRowHeight, 1)).rounded(.up)), 1)
                    )

                    if let selectedIndex {
                        selection(at: selectedIndex, metrics: metrics, width: width, rowHeight: rowHeight)
                    }
                }
                .frame(width: width, height: plotHeight, alignment: .topLeading)
                .clipShape(Rectangle().inset(by: -Self.fadeDistance))
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard rowHeight > 0, prices.hours.isEmpty == false else { return }
                            selectedIndex = min(max(Int(value.location.y / rowHeight), 0), prices.hours.count - 1)
                        }
                        .onEnded { _ in
                            selectedIndex = nil
                        }
                )
                .animation(.easeOut(duration: 0.12), value: selectedIndex)
            }
        }
        .sensoryFeedback(.selection, trigger: selectedIndex) { _, newValue in newValue != nil }
    }

    // MARK: Bars and curve

    private func drawing(metrics: EnergyPriceGraphMetrics, width: CGFloat, plotHeight: CGFloat, rowHeight: CGFloat) -> some View {
        Canvas { context, _ in
            context.translateBy(x: Self.overflow, y: Self.fadeDistance)

            let forecastY = CGFloat(prices.publishedCount) * rowHeight
            let height = CGFloat(prices.hours.count) * rowHeight
            let zeroX = metrics.xPosition(for: 0, width: width)
            let maximumX = metrics.xPosition(for: metrics.upperBound, width: width)

            func shading(_ colors: [Color]) -> GraphicsContext.Shading {
                .linearGradient(Gradient(colors: colors), startPoint: CGPoint(x: zeroX, y: 0), endPoint: CGPoint(x: maximumX, y: 0))
            }

            let parts = [
                (isForecast: false, positive: shading(EnergyPriceGraphPalette.positiveColors), negative: GraphicsContext.Shading.color(EnergyPriceGraphPalette.negativeFill)),
                (isForecast: true, positive: shading(ForecastPalette.colors), negative: GraphicsContext.Shading.color(ForecastPalette.accent)),
            ]

            drawDayLines(in: context, metrics: metrics, width: width, rowHeight: rowHeight)

            if curveOpacity < 1 {
                var bars = context
                bars.clip(to: Path(CGRect(x: 0, y: 0, width: width, height: plotHeight).insetBy(dx: -Self.overflow, dy: -Self.overflow)))
                bars.opacity = 1 - curveOpacity
                for part in parts {
                    let hours = prices.hours.filter { $0.isForecast == part.isForecast }
                    bars.fill(barPath(for: hours.filter { $0.price >= 0 }, metrics: metrics, width: width, rowHeight: rowHeight), with: part.positive)
                    bars.fill(barPath(for: hours.filter { $0.price < 0 }, metrics: metrics, width: width, rowHeight: rowHeight), with: part.negative)
                }
            }

            if curveOpacity > 0 {
                let curve = PriceCurve(
                    points: prices.hours.map {
                        CGPoint(x: metrics.xPosition(for: $0.price, width: width), y: (CGFloat($0.index) + 0.5) * rowHeight)
                    },
                    minY: -Self.fadeDistance,
                    maxY: height + Self.fadeDistance
                )
                let area = curve.area(from: zeroX)
                let everything = Path(CGRect(x: 0, y: 0, width: width, height: max(height, plotHeight)).insetBy(dx: -Self.overflow, dy: -Self.fadeDistance))

                // Without negative prices, zero is at the edge, and the line may stick out there.
                let halves = zeroX > 0
                    ? [(isPositive: false, minX: -Self.overflow, maxX: zeroX), (isPositive: true, minX: zeroX, maxX: width + Self.overflow)]
                    : [(isPositive: true, minX: -Self.overflow, maxX: width + Self.overflow)]

                func keep(_ colors: [Color], from startY: CGFloat, to endY: CGFloat, in layer: GraphicsContext) {
                    var layer = layer
                    layer.blendMode = .destinationIn
                    layer.fill(everything, with: .linearGradient(
                        Gradient(colors: colors),
                        startPoint: CGPoint(x: 0, y: startY),
                        endPoint: CGPoint(x: 0, y: endY)
                    ))
                }

                var curveContext = context
                curveContext.opacity = curveOpacity
                curveContext.drawLayer { layer in
                    for part in parts {
                        var partContext = layer
                        partContext.blendMode = .plusLighter
                        partContext.drawLayer { partLayer in
                            for half in halves {
                                var halfContext = partLayer
                                let shading = half.isPositive ? part.positive : part.negative
                                halfContext.clip(to: Path(CGRect(
                                    x: half.minX,
                                    y: everything.boundingRect.minY,
                                    width: half.maxX - half.minX,
                                    height: everything.boundingRect.height
                                )))
                                halfContext.opacity = 0.75
                                halfContext.fill(area, with: shading)
                                halfContext.opacity = 1
                                halfContext.stroke(curve.path, with: shading, style: StrokeStyle(lineWidth: 3.5, lineCap: .butt, lineJoin: .round))
                            }
                            keep(
                                part.isForecast ? [.clear, .black] : [.black, .clear],
                                from: forecastY - Self.colorBlendDistance,
                                to: forecastY + Self.colorBlendDistance,
                                in: partLayer
                            )
                        }
                    }
                    let fade = [0, 0.16, 0.5, 0.84, 1].map { Color.black.opacity($0) }
                    keep(fade, from: -Self.fadeDistance, to: Self.innerFadeDistance, in: layer)
                    keep(fade, from: plotHeight + Self.fadeDistance, to: plotHeight - Self.innerFadeDistance, in: layer)
                }
            }
        }
        .padding(.horizontal, -Self.overflow)
        .padding(.vertical, -Self.fadeDistance)
        .accessibilityHidden(true)
    }

    private func barPath(for hours: [Hour], metrics: EnergyPriceGraphMetrics, width: CGFloat, rowHeight: CGFloat) -> Path {
        // The gaps between the bars close while the bars become the curve.
        let barHeight = max((rowHeight - 1) * 0.95, 3)
        let height = barHeight + (rowHeight - barHeight) * curveOpacity
        let cornerRadius = min(barHeight * 0.35, 4) * (1 - curveOpacity)

        return Path { path in
            for hour in hours {
                let bar = metrics.barFrame(for: hour.price, width: width)
                let minY = (CGFloat(hour.index) + 0.5) * rowHeight - height / 2
                path.addRoundedRect(
                    in: CGRect(x: bar.x, y: minY, width: bar.width, height: height),
                    cornerSize: CGSize(width: cornerRadius, height: cornerRadius),
                    style: .continuous
                )
            }
        }
    }

    private func drawDayLines(in context: GraphicsContext, metrics: EnergyPriceGraphMetrics, width: CGFloat, rowHeight: CGFloat) {
        for hour in prices.hours where hour.isDayStart {
            let bar = metrics.barFrame(for: hour.price, width: width)
            let minX = bar.x + bar.width + 3
            guard minX < width else { continue }
            context.fill(
                Path(CGRect(x: minX, y: CGFloat(hour.index) * rowHeight - 0.65, width: width - minX, height: 1.3)),
                with: .color(.secondary.opacity(0.45))
            )
        }
    }

    // MARK: Labels

    /// Whether the time and the price of an hour are shown when the curve is complete.
    private func visibleLabels(minimumDistance: Int) -> [Int: (time: Bool, price: Bool)] {
        let interval = minimumDistance <= 3 ? 3 : 6
        let extremes = Set([prices.extremes.lowest, prices.extremes.highest].compactMap { $0 })
        let dayStarts = prices.hours.filter { $0.index == 0 || $0.isDayStart }.map(\.index)
        // A shown hour must not touch the start of a day.
        let extremesWithTime = extremes.filter { extreme in
            dayStarts.allSatisfy { $0 == extreme || abs($0 - extreme) >= minimumDistance }
        }
        var labels: [Int: (time: Bool, price: Bool)] = [:]

        for hour in prices.hours {
            func keepsDistance(to indices: some Collection<Int>) -> Bool {
                indices.allSatisfy { abs($0 - hour.index) >= minimumDistance }
            }

            let isExtreme = extremes.contains(hour.index)
            let isRegularTime = hour.hourOfDay.isMultiple(of: interval) && hour.index >= minimumDistance && keepsDistance(to: extremesWithTime)
            let showsTime = dayStarts.contains(hour.index) || extremesWithTime.contains(hour.index) || isRegularTime
            labels[hour.index] = (showsTime, isExtreme || (showsTime && keepsDistance(to: extremes)))
        }

        return labels
    }

    private func labels(rowHeight: CGFloat, plotHeight: CGFloat, minimumDistance: Int) -> some View {
        let visibleLabels = visibleLabels(minimumDistance: minimumDistance)

        return ForEach(prices.hours) { hour in
            // The first hour is less high than its labels.
            let y = max((CGFloat(hour.index) + 0.5) * rowHeight, Self.labelHeight / 2)
            let (showsTime, showsPrice) = visibleLabels[hour.index] ?? (false, false)
            let isCovered = selectedIndex.map { abs($0 - hour.index) <= minimumDistance } ?? false

            if y < plotHeight + Self.labelHeight, showsTime || showsPrice || hourlyLabelOpacity > 0 {
                HStack(spacing: 4) {
                    timeBadge(hour.timeText)
                        .opacity(showsTime ? 1 : hourlyLabelOpacity)
                        .accessibilityHidden(showsTime == false)

                    if hour.isDayStart {
                        timeBadge(hour.dayText)
                    }
                    if hour.index == prices.publishedCount {
                        forecastBadge
                    }

                    Spacer(minLength: 8)

                    priceBadge(hour)
                        .opacity(showsPrice ? 1 : hourlyLabelOpacity)
                        .accessibilityHidden(showsPrice == false)
                }
                .modifier(LabelRowModifier(height: Self.labelHeight, centerY: y))
                .opacity(isCovered ? 0 : 1)
            }
        }
    }

    // MARK: Selection

    private func selection(at index: Int, metrics: EnergyPriceGraphMetrics, width: CGFloat, rowHeight: CGFloat) -> some View {
        let hour = prices.hours[index]
        let y = (CGFloat(index) + 0.5) * rowHeight
        let maximumLabelY = CGFloat(prices.hours.count) * rowHeight - Self.labelHeight / 2

        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(.primary.opacity(0.5))
                .frame(width: width, height: 1)
                .offset(y: y - 0.5)

            Circle()
                .fill(hour.isForecast ? ForecastPalette.accent : EnergyPriceGraphPalette.selectedPositiveFill)
                .stroke(.white, lineWidth: 2)
                .frame(width: Self.selectionPointSize, height: Self.selectionPointSize)
                .offset(
                    x: metrics.xPosition(for: hour.price, width: width) - Self.selectionPointSize / 2,
                    y: y - Self.selectionPointSize / 2
                )

            HStack(spacing: 4) {
                timeBadge(hour.intervalText, isSelected: true)
                timeBadge(hour.dayText, isSelected: true)

                Spacer(minLength: 8)

                priceBadge(hour, isSelected: true)
            }
            .contentTransition(.identity)
            .modifier(LabelRowModifier(height: Self.labelHeight, centerY: min(max(y, Self.labelHeight / 2), maximumLabelY)))
        }
        .allowsHitTesting(false)
    }

    // MARK: Badges

    private struct LabelRowModifier: ViewModifier {
        let height: CGFloat
        let centerY: CGFloat

        func body(content: Content) -> some View {
            content
                .padding(.leading, EnergyPriceGraphLayout.overlayLeadingPadding)
                .padding(.trailing, EnergyPriceGraphLayout.overlayTrailingPadding)
                .frame(height: height)
                // Keeps a changing text on its background while the row moves.
                .geometryGroup()
                .offset(y: centerY - height / 2)
                .allowsHitTesting(false)
        }
    }

    private func timeBadge(_ text: String, isSelected: Bool = false) -> some View {
        Text(text)
            .modifier(BadgeModifier(isSelected: isSelected, background: EnergyPriceGraphPalette.timeLabelBackground))
    }

    private var forecastBadge: some View {
        Text("AI Forecast".localized())
            .foregroundStyle(.white)
            .modifier(BadgeModifier(isSelected: false, background: ForecastPalette.accent))
    }

    private func priceBadge(_ hour: Hour, isSelected: Bool = false) -> some View {
        HStack(spacing: 0) {
            extremeIcon("arrow.down.circle.fill", color: EnergyPriceGraphPalette.negativeFill, for: hour, extreme: \.lowest)
                .accessibilityLabel("Lowest price")
            extremeIcon("arrow.up.circle.fill", color: EnergyPriceGraphPalette.selectedPositiveFill, for: hour, extreme: \.highest)
                .accessibilityLabel("Highest price")

            Text(hour.priceText)
        }
        .modifier(BadgeModifier(isSelected: isSelected, background: EnergyPriceGraphPalette.valueLabelBackground))
    }

    /// Moves from the extreme of the published prices to the one of all prices.
    @ViewBuilder
    private func extremeIcon(
        _ systemImage: String,
        color: Color,
        for hour: Hour,
        extreme: KeyPath<ForecastChartPrices.Extremes, Int?>
    ) -> some View {
        let visibility = (prices.publishedExtremes[keyPath: extreme] == hour.index ? 1 - progress : 0)
            + (prices.extremes[keyPath: extreme] == hour.index ? progress : 0)

        if visibility > 0 {
            Image(systemName: systemImage)
                .foregroundStyle(color)
                .opacity(visibility)
                .frame(width: 17 * visibility, alignment: .leading)
        }
    }

    private struct BadgeModifier: ViewModifier {
        let isSelected: Bool
        let background: Color

        func body(content: Content) -> some View {
            content
                .font(.system(size: isSelected ? 13 : 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(background, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
    }
}

/// A smooth line from top to bottom through all points. It never goes beyond the prices of neighboring points.
private struct PriceCurve {
    let path: Path
    private let minY: CGFloat
    private let maxY: CGFloat

    /// - Parameters:
    ///   - minY: Where the line starts, above the first point.
    ///   - maxY: Where the line ends, below the last point.
    init(points: [CGPoint], minY: CGFloat, maxY: CGFloat) {
        self.minY = minY
        self.maxY = maxY

        guard let first = points.first, let last = points.last else {
            path = Path()
            return
        }

        let slopes = zip(points, points.dropFirst()).map { ($1.x - $0.x) / max($1.y - $0.y, 0.001) }
        let tangents = points.indices.map { index -> CGFloat in
            guard index > 0, index < points.count - 1 else {
                // The line goes on a bit in its direction.
                let slope = (index == 0 ? slopes.first : slopes.last) ?? 0
                return min(max(slope / 2, -1), 1)
            }
            let before = slopes[index - 1]
            let after = slopes[index]
            // The harmonic mean keeps the line between the two prices.
            return before * after > 0 ? 2 * before * after / (before + after) : 0
        }

        path = Path { path in
            path.move(to: CGPoint(x: first.x - tangents[0] * (first.y - minY), y: minY))
            path.addLine(to: first)

            for index in points.indices.dropFirst() {
                let start = points[index - 1]
                let end = points[index]
                let third = (end.y - start.y) / 3

                path.addCurve(
                    to: end,
                    control1: CGPoint(x: start.x + tangents[index - 1] * third, y: start.y + third),
                    control2: CGPoint(x: end.x - tangents[index] * third, y: end.y - third)
                )
            }

            path.addLine(to: CGPoint(x: last.x + tangents[points.count - 1] * (maxY - last.y), y: maxY))
        }
    }

    func area(from x: CGFloat) -> Path {
        var area = path
        area.addLine(to: CGPoint(x: x, y: maxY))
        area.addLine(to: CGPoint(x: x, y: minY))
        area.closeSubpath()
        return area
    }
}
