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

/// Pushes the bars of the bar graph together to make space for the forecast, and back.
///
/// The first picture of the forecast chart looks like the bar graph, so that one can take the place of the other unnoticed.
/// If the bar graph shows 15-minute prices, they are joined to hours on the way.
struct PriceGraphForecastTransition<Graph: View>: View, Animatable {
    private let prices: ForecastChartPrices
    private let graphShowsHours: Bool
    private let graph: Graph
    private var progress: CGFloat

    private static var explanationHeight: CGFloat { 36 }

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

    /// Makes space for the explanation together with the bars, so that the graph doesn't jump.
    private var explanation: some View {
        Text("New prices are published daily around 1 pm for the next day. The blue ones are estimated in advance by our AI.".localized())
            .font(.system(size: 12, design: .rounded))
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: Self.explanationHeight, alignment: .top)
            .padding(.leading, PricesLayout.graphLeadingPadding + PricesLayout.axisLabelSideInset)
            .padding(.trailing, PricesLayout.graphTrailingPadding)
            // Only visible once there is enough space for it.
            .opacity(reduceMotion ? progress : max(2 * progress - 1, 0))
            .frame(height: Self.explanationHeight * (reduceMotion ? 1 : progress), alignment: .top)
    }

    private var graphOpacity: CGFloat {
        if reduceMotion {
            return 1 - progress
        }
        return progress > 0 ? 0 : 1
    }

    var body: some View {
        ZStack {
            if progress > 0 {
                VStack(spacing: 0) {
                    explanation

                    ForecastChart(prices: prices, startsWithHours: graphShowsHours, progress: reduceMotion ? 1 : progress)
                        .padding(.leading, PricesLayout.graphLeadingPadding)
                        .padding(.trailing, PricesLayout.graphTrailingPadding)
                        .padding(.bottom, PricesLayout.graphBottomPadding)
                        .padding(.top, PricesLayout.graphTopPadding)
                        .opacity(reduceMotion ? progress : 1)
                        .allowsHitTesting(progress > 0.5)
                }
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
        /// The prices the one of the hour is the average of.
        let intervalPrices: [Double]
        let isForecast: Bool
        let hourOfDay: Int
        let startsOnFullHour: Bool
        let day: Date
        let isDayStart: Bool
        let timeText: String
        let intervalText: String
        let dayText: String
        let priceText: String
        let firstIntervalPriceText: String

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

        for (index, (price, intervalPrices)) in prices.enumerated() {
            let isForecast = index >= publishedHours.count
            let hourOfDay = calendar.component(.hour, from: price.startTime)
            let day = calendar.startOfDay(for: price.startTime)
            let startsOnFullHour = calendar.component(.minute, from: price.startTime) == 0
            // Decimals would suggest that the forecast is more exact than it is.
            let priceFormat = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(isForecast ? 0 : 2))
            let intervalText = "\(price.startTime.formatted(timeFormat))-\(price.endTime.formatted(timeFormat))"

            hours.append(Hour(
                index: index,
                price: price.marketprice,
                intervalPrices: intervalPrices,
                isForecast: isForecast,
                hourOfDay: hourOfDay,
                startsOnFullHour: startsOnFullHour,
                day: day,
                isDayStart: hours.last.map { $0.day != day } ?? false,
                timeText: startsOnFullHour ? String(format: "%02d", hourOfDay) : intervalText,
                intervalText: intervalText,
                dayText: price.startTime.formatted(dayFormat),
                priceText: price.marketprice.formatted(priceFormat),
                firstIntervalPriceText: (intervalPrices.first ?? price.marketprice).formatted(priceFormat)
            ))
        }

        self.hours = hours
        publishedCount = publishedHours.count
        publishedMetrics = EnergyPriceGraphMetrics(prices: published)
        metrics = EnergyPriceGraphMetrics(prices: published + forecast)
        publishedExtremes = Extremes(hours: hours.prefix(publishedHours.count))
        extremes = Extremes(hours: hours)
    }

    private static func hourlyPrices(_ prices: [EnergyPricePoint]) -> [(hour: EnergyPricePoint, intervalPrices: [Double])] {
        Dictionary(grouping: prices) { ($0.startTime.timeIntervalSince1970 / 3600).rounded(.down) }
            .values
            .compactMap { points in
                let points = points.sorted { $0.startTime < $1.startTime }
                guard var price = points.first else { return nil }
                price.endTime = points.map(\.endTime).max() ?? price.endTime
                price.marketprice = points.map(\.marketprice).reduce(0, +) / Double(points.count)
                return (price, points.map(\.marketprice))
            }
            .sorted { $0.hour.startTime < $1.hour.startTime }
    }
}

/// Shows the published prices and the forecast following them as bars from top to bottom.
///
/// All prices share one scale, so that they can be compared. The scale and the labels are the ones of the bar graph.
private struct ForecastChart: View {
    let prices: ForecastChartPrices
    /// Whether the bar graph shows hours instead of 15-minute prices.
    let startsWithHours: Bool
    /// 0: Like the bar graph. 1: The bars are pushed together from below, and all of the forecast is visible.
    let progress: CGFloat

    @State private var selectedIndex: Int?
    @State private var focus = ForecastChartFocus()

    var body: some View {
        ForecastPlot(
            prices: prices,
            startsWithHours: startsWithHours,
            progress: progress,
            selectedIndex: selectedIndex,
            focus: focus,
            select: select
        )
        .sensoryFeedback(.selection, trigger: selectedIndex) { _, newValue in newValue != nil }
    }

    private func select(_ index: Int?) {
        guard index != selectedIndex else { return }

        if let index, selectedIndex == nil {
            // The first touched hour grows where it is.
            focus.position = CGFloat(index)
        }
        selectedIndex = index

        // Like in the bar graph.
        withAnimation(.spring(response: 0.26, dampingFraction: 0.88, blendDuration: 0.06)) {
            if let index {
                focus.position = CGFloat(index)
            }
            focus.strength = index == nil ? 0 : 1
        }
    }
}

/// Which hour is enlarged. Between two hours, both are partly enlarged.
private struct ForecastChartFocus {
    var position: CGFloat = 0
    /// 0: No hour is enlarged. 1: The hour has its full size.
    var strength: CGFloat = 0

    /// The height of a row compared to the ones far away from the focus.
    func weight(at index: Int) -> CGFloat {
        let distance = abs(CGFloat(index) - position)
        let focused = EnergyPriceGraphLayout.focusedRowWeight - 1
        let adjacent = EnergyPriceGraphLayout.adjacentFocusedRowWeight - 1
        let growth = distance < 1
            ? focused + (adjacent - focused) * distance
            : adjacent * max(2 - distance, 0)
        return 1 + growth * max(strength, 0)
    }
}

private struct ForecastPlot: View, Animatable {
    private typealias Hour = ForecastChartPrices.Hour

    private static let labelHeight: CGFloat = 18
    /// The labels at the edges may stick out of the chart by this distance.
    private static let overflow: CGFloat = 6

    let prices: ForecastChartPrices
    let startsWithHours: Bool
    let progress: CGFloat
    let selectedIndex: Int?
    var focus: ForecastChartFocus
    let select: (Int?) -> Void

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(focus.position, focus.strength) }
        set { focus = ForecastChartFocus(position: newValue.first, strength: newValue.second) }
    }

    /// The hour with the large labels.
    private var focusedIndex: Int? {
        let index = Int(focus.position.rounded())
        return focus.strength > 0 && prices.hours.indices.contains(index) ? index : nil
    }

    /// For the labels that only have enough space in the bar graph.
    private var hourlyLabelOpacity: CGFloat {
        Self.fadingOut(progress / 0.35)
    }

    /// 0: One bar for each published hour. 1: One bar for each 15-minute price.
    private var split: CGFloat {
        startsWithHours ? 0 : Self.fadingOut(progress / 0.5)
    }

    private static func fadingOut(_ value: CGFloat) -> CGFloat {
        let value = min(value, 1)
        return 1 - value * value * (3 - 2 * value)
    }

    /// Where the hours are. While they are split, an hour that has already begun is less high than the others.
    private struct Rows {
        private let edges: [CGFloat]

        init(hours: [Hour], split: CGFloat, forecastProgress: CGFloat, focus: ForecastChartFocus, plotHeight: CGFloat) {
            let intervalCount = CGFloat(hours.map(\.intervalPrices.count).max() ?? 1)
            let weights = hours.map { hour in
                focus.weight(at: hour.index)
                    * (hour.isForecast ? 1 : 1 - split * (1 - CGFloat(hour.intervalPrices.count) / intervalCount))
            }
            let visibleWeight = zip(hours, weights).reduce(0) { $0 + $1.1 * ($1.0.isForecast ? forecastProgress : 1) }
            let unit = plotHeight / max(visibleWeight, 1)
            edges = weights.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1 * unit) }
        }

        func minY(of hour: Hour) -> CGFloat {
            edges[hour.index]
        }

        func height(of hour: Hour) -> CGFloat {
            edges[hour.index + 1] - edges[hour.index]
        }

        func index(at y: CGFloat) -> Int? {
            guard edges.count > 1 else { return nil }
            return min(max((edges.firstIndex { $0 > y } ?? edges.count) - 1, 0), edges.count - 2)
        }
    }

    private func rows(focus: ForecastChartFocus, plotHeight: CGFloat) -> Rows {
        Rows(hours: prices.hours, split: split, forecastProgress: progress, focus: focus, plotHeight: plotHeight)
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let plotHeight = max(
                geometry.size.height - EnergyPriceGraphLayout.axisHeight - EnergyPriceGraphLayout.plotTopPadding,
                0
            )
            let rows = rows(focus: focus, plotHeight: plotHeight)
            let finalRowHeight = plotHeight / CGFloat(max(prices.hours.count, 1))
            let metrics = prices.publishedMetrics.interpolated(to: prices.metrics, progress: progress)

            VStack(spacing: EnergyPriceGraphLayout.plotTopPadding) {
                EnergyPriceGraphAxis(metrics: metrics, plotWidth: width)

                ZStack(alignment: .topLeading) {
                    bars(metrics: metrics, width: width, rows: rows)

                    labels(
                        rows: rows,
                        plotHeight: plotHeight,
                        // How many hours need to be between two labels so that they don't touch each other.
                        minimumDistance: max(Int((Self.labelHeight / max(finalRowHeight, 1)).rounded(.up)), 1)
                    )

                    if let focusedIndex {
                        focusedLabels(for: prices.hours[focusedIndex], rows: rows)
                    }
                }
                .frame(width: width, height: plotHeight, alignment: .topLeading)
                .clipShape(Rectangle().inset(by: -Self.overflow))
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            // Where the hours are going to be, as they may still be moving.
                            let focus = selectedIndex.map { ForecastChartFocus(position: CGFloat($0), strength: 1) }
                            select(self.rows(focus: focus ?? ForecastChartFocus(), plotHeight: plotHeight).index(at: value.location.y))
                        }
                        .onEnded { _ in
                            select(nil)
                        }
                )
            }
            // Everything follows the animated focus and progress.
            .transaction { $0.animation = nil }
        }
    }

    // MARK: Bars

    private struct Bar {
        let price: Double
        let isForecast: Bool
        let minY: CGFloat
        let height: CGFloat
        let topRadius: CGFloat
        let bottomRadius: CGFloat
    }

    private func bars(metrics: EnergyPriceGraphMetrics, width: CGFloat, rows: Rows) -> some View {
        Canvas { context, _ in
            let zeroX = metrics.xPosition(for: 0, width: width)
            let maximumX = metrics.xPosition(for: metrics.upperBound, width: width)

            func gradient(_ colors: [Color]) -> GraphicsContext.Shading {
                .linearGradient(Gradient(colors: colors), startPoint: CGPoint(x: zeroX, y: 0), endPoint: CGPoint(x: maximumX, y: 0))
            }

            let bars = prices.hours.flatMap { bars(for: $0, rows: rows) }
            let published = bars.filter { $0.isForecast == false }
            let forecast = bars.filter(\.isForecast)

            for (bars, shading) in [
                (published.filter { $0.price >= 0 }, gradient(EnergyPriceGraphPalette.positiveColors)),
                (published.filter { $0.price < 0 }, .color(EnergyPriceGraphPalette.negativeFill)),
                (forecast.filter { $0.price >= 0 }, gradient(ForecastPalette.colors)),
                (forecast.filter { $0.price < 0 }, .color(ForecastPalette.accent)),
            ] {
                context.fill(path(for: bars, metrics: metrics, width: width), with: shading)
            }

            for hour in prices.hours {
                let highlight = focus.strength * (1 - abs(CGFloat(hour.index) - focus.position))
                guard highlight > 0 else { continue }
                context.fill(
                    path(for: self.bars(for: hour, rows: rows), metrics: metrics, width: width),
                    with: .color(selectedFill(for: hour).opacity(min(highlight, 1)))
                )
            }
        }
        .accessibilityHidden(true)
    }

    /// The bar of an hour, or the ones it is split into.
    private func bars(for hour: Hour, rows: Rows) -> [Bar] {
        let rowHeight = rows.height(of: hour)
        let height = Self.barHeight(forRowHeight: rowHeight)
        let minY = rows.minY(of: hour) + (rowHeight - height) / 2
        let radius = Self.cornerRadius(forBarHeight: height)

        guard hour.isForecast == false, split > 0, hour.intervalPrices.count > 1 else {
            return [Bar(price: hour.price, isForecast: hour.isForecast, minY: minY, height: height, topRadius: radius, bottomRadius: radius)]
        }

        let count = CGFloat(hour.intervalPrices.count)
        let intervalRowHeight = rowHeight / count
        let intervalHeight = Self.barHeight(forRowHeight: intervalRowHeight)
        let intervalRadius = Self.cornerRadius(forBarHeight: intervalHeight)

        return hour.intervalPrices.enumerated().map { index, price in
            let joinedMinY = minY + height / count * CGFloat(index)
            let separateMinY = rows.minY(of: hour) + intervalRowHeight * (CGFloat(index) + 0.5) - intervalHeight / 2

            return Bar(
                price: hour.price + (price - hour.price) * split,
                isForecast: false,
                minY: joinedMinY + (separateMinY - joinedMinY) * split,
                height: height / count + (intervalHeight - height / count) * split,
                topRadius: (index == 0 ? radius * (1 - split) : 0) + intervalRadius * split,
                bottomRadius: (index == hour.intervalPrices.count - 1 ? radius * (1 - split) : 0) + intervalRadius * split
            )
        }
    }

    private static func barHeight(forRowHeight rowHeight: CGFloat) -> CGFloat {
        max((rowHeight - 1) * 0.95, 3)
    }

    private static func cornerRadius(forBarHeight height: CGFloat) -> CGFloat {
        min(height * 0.35, 4)
    }

    private func path(for bars: [Bar], metrics: EnergyPriceGraphMetrics, width: CGFloat) -> Path {
        Path { path in
            for bar in bars {
                let frame = metrics.barFrame(for: bar.price, width: width)
                path.addRoundedRect(
                    in: CGRect(x: frame.x, y: bar.minY, width: frame.width, height: bar.height),
                    cornerRadii: RectangleCornerRadii(
                        topLeading: bar.topRadius,
                        bottomLeading: bar.bottomRadius,
                        bottomTrailing: bar.bottomRadius,
                        topTrailing: bar.topRadius
                    ),
                    style: .continuous
                )
            }
        }
    }

    // MARK: Labels

    /// Whether the time and the price of an hour are shown when all of the forecast is visible.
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

    private func labels(rows: Rows, plotHeight: CGFloat, minimumDistance: Int) -> some View {
        let visibleLabels = visibleLabels(minimumDistance: minimumDistance)

        return ForEach(prices.hours) { hour in
            // The labels of split hours are on the first 15 minutes.
            let position = 0.5 + (0.5 / CGFloat(hour.intervalPrices.count) - 0.5) * (hour.isForecast ? 0 : split)
            // The first hour is less high than its labels.
            let y = max(rows.minY(of: hour) + rows.height(of: hour) * position, Self.labelHeight / 2 * (1 - split))
            let (showsTime, showsPrice) = visibleLabels[hour.index] ?? (false, false)
            let focusOpacity = hour.index == focusedIndex ? 1 - min(focus.strength, 1) : 1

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
                // The 15-minute prices only have labels at full hours.
                .opacity(focusOpacity * (hour.startsOnFullHour ? 1 : 1 - split))
            }
        }
    }

    // MARK: Selection

    private func focusedLabels(for hour: Hour, rows: Rows) -> some View {
        HStack(spacing: 4) {
            timeBadge(hour.intervalText, isSelected: true)
            timeBadge(hour.dayText, isSelected: true)

            Spacer(minLength: 8)

            priceBadge(hour, isSelected: true)
        }
        .modifier(LabelRowModifier(height: Self.labelHeight, centerY: rows.minY(of: hour) + rows.height(of: hour) / 2))
        .opacity(min(focus.strength, 1))
        .allowsHitTesting(false)
    }

    private func selectedFill(for hour: Hour) -> Color {
        if hour.isForecast {
            return ForecastPalette.accent
        }
        return hour.price >= 0 ? EnergyPriceGraphPalette.selectedPositiveFill : EnergyPriceGraphPalette.selectedNegativeFill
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

            if hour.isForecast || split == 0 {
                Text(hour.priceText)
            } else {
                // Changes the text while it can't be seen.
                Text(split > 0.5 ? hour.firstIntervalPriceText : hour.priceText)
                    .opacity(abs(2 * split - 1))
            }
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
        let visibility = (prices.publishedExtremes[keyPath: extreme] == hour.index ? (1 - progress) * (1 - split) : 0)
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
