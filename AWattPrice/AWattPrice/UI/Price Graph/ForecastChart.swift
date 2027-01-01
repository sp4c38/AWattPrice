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

/// Shows the published prices and the forecast following them as bars from top to bottom.
///
/// All prices share one scale, so that they can be compared. The scale and the labels are the ones of the bar graph.
private struct ForecastChart: View {
    private typealias Hour = ForecastChartPrices.Hour

    private static let labelHeight: CGFloat = 18
    /// The labels at the edges may stick out of the chart by this distance.
    private static let overflow: CGFloat = 6
    /// The touched bar is thicker, so that its labels fit on it.
    private static let selectedBarHeight: CGFloat = 24

    let prices: ForecastChartPrices
    /// 0: Like the bar graph. 1: The bars are pushed together from below, and all of the forecast is visible.
    let progress: CGFloat

    @State private var selectedIndex: Int?

    /// For the labels that only have enough space in the bar graph.
    private var hourlyLabelOpacity: CGFloat {
        let value = min(progress / 0.35, 1)
        return 1 - value * value * (3 - 2 * value)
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
                    bars(metrics: metrics, width: width, rowHeight: rowHeight)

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
                .clipShape(Rectangle().inset(by: -Self.overflow))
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

    // MARK: Bars

    private func bars(metrics: EnergyPriceGraphMetrics, width: CGFloat, rowHeight: CGFloat) -> some View {
        Canvas { context, _ in
            let zeroX = metrics.xPosition(for: 0, width: width)
            let maximumX = metrics.xPosition(for: metrics.upperBound, width: width)

            func gradient(_ colors: [Color]) -> GraphicsContext.Shading {
                .linearGradient(Gradient(colors: colors), startPoint: CGPoint(x: zeroX, y: 0), endPoint: CGPoint(x: maximumX, y: 0))
            }

            drawDayLines(in: context, metrics: metrics, width: width, rowHeight: rowHeight)

            let published = prices.hours.prefix(prices.publishedCount)
            let forecast = prices.hours.dropFirst(prices.publishedCount)

            for (hours, shading) in [
                (published.filter { $0.price >= 0 }, gradient(EnergyPriceGraphPalette.positiveColors)),
                (published.filter { $0.price < 0 }, .color(EnergyPriceGraphPalette.negativeFill)),
                (forecast.filter { $0.price >= 0 }, gradient(ForecastPalette.colors)),
                (forecast.filter { $0.price < 0 }, .color(ForecastPalette.accent)),
            ] {
                context.fill(barPath(for: hours, metrics: metrics, width: width, rowHeight: rowHeight), with: shading)
            }
        }
        .accessibilityHidden(true)
    }

    private func barPath(for hours: [Hour], metrics: EnergyPriceGraphMetrics, width: CGFloat, rowHeight: CGFloat) -> Path {
        let height = max((rowHeight - 1) * 0.95, 3)
        let cornerRadius = min(height * 0.35, 4)

        return Path { path in
            for hour in hours {
                let bar = metrics.barFrame(for: hour.price, width: width)
                path.addRoundedRect(
                    in: CGRect(x: bar.x, y: (CGFloat(hour.index) + 0.5) * rowHeight - height / 2, width: bar.width, height: height),
                    cornerSize: CGSize(width: cornerRadius, height: cornerRadius),
                    style: .continuous
                )
            }
        }
    }

    private func drawDayLines(in context: GraphicsContext, metrics: EnergyPriceGraphMetrics, width: CGFloat, rowHeight: CGFloat) {
        let height = EnergyPriceGraphLayout.dayLineHeight

        for (lastHour, firstHour) in zip(prices.hours, prices.hours.dropFirst()) where firstHour.isDayStart {
            guard let line = metrics.dayLine(between: lastHour.price, and: firstHour.price, width: width) else { continue }
            context.fill(
                Path(CGRect(x: line.x, y: CGFloat(firstHour.index) * rowHeight - height / 2, width: line.width, height: height)),
                with: .color(EnergyPriceGraphPalette.dayLine)
            )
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
        let bar = metrics.barFrame(for: hour.price, width: width)
        let maximumY = CGFloat(prices.hours.count) * rowHeight - Self.selectedBarHeight / 2
        let centerY = min(max((CGFloat(index) + 0.5) * rowHeight, Self.selectedBarHeight / 2), maximumY)

        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(selectedFill(for: hour))
                .frame(width: bar.width, height: Self.selectedBarHeight)
                .offset(x: bar.x, y: centerY - Self.selectedBarHeight / 2)

            HStack(spacing: 4) {
                timeBadge(hour.intervalText, isSelected: true)
                timeBadge(hour.dayText, isSelected: true)

                Spacer(minLength: 8)

                priceBadge(hour, isSelected: true)
            }
            .contentTransition(.identity)
            .modifier(LabelRowModifier(height: Self.labelHeight, centerY: centerY))
        }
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
