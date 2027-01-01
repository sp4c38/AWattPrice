//
//  EnergyPriceGraph.swift
//  AwattarApp
//
//  Created by Léon Becker on 08.09.20.
//

import SwiftUI
import UIKit

enum PriceGraphDisplayInterval: String, CaseIterable, Identifiable {
    case fifteenMinutes
    case sixtyMinutes

    static let defaultInterval: PriceGraphDisplayInterval = .sixtyMinutes

    var id: Self { self }

    var title: String {
        switch self {
        case .fifteenMinutes:
            return "15m"
        case .sixtyMinutes:
            return "60m"
        }
    }
}

private struct EnergyPriceGraphMetrics {
    let lowerBound: Double
    let upperBound: Double
    let minPrice: Double
    let maxPrice: Double

    init(prices: [EnergyPricePoint]) {
        let priceValues = prices.map(\.marketprice)
        let localMinPrice = priceValues.min() ?? 0
        let localMaxPrice = priceValues.max() ?? 0

        minPrice = localMinPrice
        maxPrice = localMaxPrice

        let tightLowerBound = min(localMinPrice, 0)
        let tightUpperBound = max(localMaxPrice, 0)

        if tightLowerBound == tightUpperBound {
            lowerBound = tightLowerBound
            upperBound = tightUpperBound + 1
        } else {
            lowerBound = tightLowerBound
            upperBound = tightUpperBound
        }
    }

    var axisTicks: [Double] {
        let range = upperBound - lowerBound
        let step = range > 30 ? 10.0 : 5.0
        let firstTick = ceil(lowerBound / step) * step
        var ticks: [Double] = []
        var tick = firstTick

        while tick <= upperBound {
            ticks.append(tick)
            tick += step
        }

        if ticks.contains(0) == false, lowerBound <= 0, upperBound >= 0 {
            ticks.append(0)
        }

        if ticks.isEmpty {
            ticks = [lowerBound, upperBound]
        }

        ticks.sort()
        return ticks
    }

    func xPosition(for price: Double, width: CGFloat) -> CGFloat {
        guard upperBound > lowerBound else { return 0 }

        let position = (price - lowerBound) / (upperBound - lowerBound)
        return CGFloat(position) * width
    }

    func barFrame(for price: Double, width: CGFloat) -> (x: CGFloat, width: CGFloat) {
        let zeroX = xPosition(for: 0, width: width)
        guard price != 0 else { return (zeroX, 0) }

        let valueX = xPosition(for: price, width: width)
        return (min(zeroX, valueX), max(abs(valueX - zeroX), 2))
    }
}

private struct EnergyPriceHourGroup: Identifiable {
    let hourStartTime: Date
    let startTime: Date
    let endTime: Date
    let pricePoints: [EnergyPricePoint]
    let averagePrice: Double

    var id: Date { hourStartTime }

    init(hourStartTime: Date, pricePoints: [EnergyPricePoint]) {
        let sortedPricePoints = pricePoints.sorted { $0.startTime < $1.startTime }

        self.hourStartTime = hourStartTime
        self.startTime = sortedPricePoints.first?.startTime ?? hourStartTime
        self.endTime = sortedPricePoints.last?.endTime ?? hourStartTime
        self.pricePoints = sortedPricePoints

        if sortedPricePoints.isEmpty {
            averagePrice = 0
        } else {
            let priceSum = sortedPricePoints.reduce(0) { $0 + $1.marketprice }
            averagePrice = priceSum / Double(sortedPricePoints.count)
        }
    }
}

private struct EnergyPriceGraphDisplayRow: Identifiable {
    let id: String
    let groupIndex: Int
    let startTime: Date
    let endTime: Date
    let price: Double
    let showsDayChange: Bool
    let showsTimeLabel: Bool
    let isExpandedInterval: Bool
    let isFocused: Bool
    let showsPrice: Bool
    let showsExtremePriceText: Bool
    let showsSelectedOverlay: Bool
    let isLowestPrice: Bool
    let isHighestPrice: Bool

    var timeLabel: String {
        let calendar = Calendar.market
        let startsOnFullHour = calendar.component(.minute, from: startTime) == 0

        if isExpandedInterval || isFocused || !startsOnFullHour {
            return "\(formattedTime(startTime))-\(formattedTime(endTime))"
        }

        let hour = calendar.component(.hour, from: startTime)
        return String(format: "%02d", hour)
    }

    private func formattedTime(_ date: Date) -> String {
        date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).inMarketTimeZone)
    }
}

private struct EnergyPriceGraphLayout {
    static let axisHeight: CGFloat = 18
    static let overlayLeadingPadding: CGFloat = 6
    static let overlayTrailingPadding: CGFloat = 6
    static let rowSpacing: CGFloat = 0.1
    static let focusedRowWeight: CGFloat = 3.6
    static let adjacentFocusedRowWeight: CGFloat = 1.9
    static let expandedHourlyIntervalWeight: CGFloat = 1.7
    static let adjacentExpandedHourlyIntervalWeight: CGFloat = 1.25
    static let focusedHourlyRowWeight: CGFloat = 2.6
    static let adjacentFocusedHourlyRowWeight: CGFloat = 1.55
    static let plotTopPadding: CGFloat = 10

    static let axisFontSize: CGFloat = 11
    static let axisUnitFontSize: CGFloat = 10
    static let dayBadgeFontSize: CGFloat = 11

    let plotHeight: CGFloat
    let rowHeights: [CGFloat]

    init(rowWeights: [CGFloat], availableHeight: CGFloat) {
        let localPlotHeight = max(availableHeight - Self.axisHeight - Self.plotTopPadding, 0)
        let totalSpacing = Self.rowSpacing * CGFloat(max(rowWeights.count - 1, 0))
        let availableRowsHeight = max(localPlotHeight - totalSpacing, 0)
        let totalWeight = rowWeights.reduce(0, +)

        plotHeight = localPlotHeight
        rowHeights = totalWeight > 0 ? rowWeights.map { availableRowsHeight * $0 / totalWeight } : []
    }

    func rowHeight(at index: Int) -> CGFloat {
        guard rowHeights.indices.contains(index) else { return 0 }
        return rowHeights[index]
    }

    func rowCenterY(at index: Int) -> CGFloat {
        guard rowHeights.indices.contains(index) else { return 0 }

        let precedingRowsHeight = rowHeights.prefix(index).reduce(0, +)
        let precedingSpacing = Self.rowSpacing * CGFloat(index)
        return precedingRowsHeight + precedingSpacing + (rowHeights[index] / 2)
    }

    func index(at locationY: CGFloat) -> Int? {
        let plotY = max(locationY - Self.axisHeight - Self.plotTopPadding, 0)
        guard locationY >= EnergyPriceGraph.headerHeight, plotY <= plotHeight else { return nil }

        var rowMinY: CGFloat = 0

        for index in rowHeights.indices {
            let rowHeight = rowHeights[index]
            let rowMaxY = rowMinY + rowHeight

            if plotY >= rowMinY, plotY <= rowMaxY {
                return index
            }

            rowMinY = rowMaxY + Self.rowSpacing
        }

        return nil
    }
}

private struct EnergyPriceGraphAxis: View {
    let metrics: EnergyPriceGraphMetrics
    let plotWidth: CGFloat
    private static let unitReservedWidth: CGFloat = 46

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
                .frame(width: plotWidth, height: EnergyPriceGraphLayout.axisHeight)

            ForEach(metrics.axisTicks, id: \.self) { tick in
                Text(tickText(for: tick))
                    .font(.system(size: EnergyPriceGraphLayout.axisFontSize, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .fixedSize()
                    .position(
                        x: clampedXPosition(for: tick),
                        y: 8
                    )
            }

            Text("ct/kWh")
                .font(.system(size: EnergyPriceGraphLayout.axisUnitFontSize, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .fixedSize()
                .position(
                    x: max(plotWidth - (Self.unitReservedWidth / 2), Self.unitReservedWidth / 2),
                    y: 8
                )
        }
        .frame(width: plotWidth, height: EnergyPriceGraphLayout.axisHeight, alignment: .topLeading)
    }

    private func tickText(for tick: Double) -> String {
        tick == 0 ? "0" : String(format: "%.0f", tick)
    }

    private func clampedXPosition(for tick: Double) -> CGFloat {
        let rawPosition = metrics.xPosition(for: tick, width: plotWidth)
        let inset = min(PricesLayout.axisLabelSideInset, plotWidth / 2)
        let leadingInset = tick == 0 ? min(4, plotWidth / 2) : inset
        let trailingInset = min(inset + Self.unitReservedWidth, plotWidth / 2)
        return min(max(rawPosition, leadingInset), max(plotWidth - trailingInset, leadingInset))
    }
}

private struct EnergyPriceValueText: View {
    let value: String
    let isFocused: Bool

    private var valueFontSize: CGFloat {
        isFocused ? 13 : 11
    }

    var body: some View {
        Text(value)
            .font(.system(size: valueFontSize, weight: .semibold, design: .rounded))
            .monospacedDigit()
    }
}

enum EnergyPriceGraphPalette {
    static let forecastAccent = Color(red: 0.16, green: 0.42, blue: 0.95)

    static var forecastGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 0.36, green: 0.78, blue: 0.98),
                Color(red: 0.24, green: 0.36, blue: 0.94),
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    static var positiveGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 1.00, green: 0.76, blue: 0.24),
                Color(red: 0.85, green: 0.34, blue: 0.24),
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    static let selectedPositiveFill = Color(red: 0.88, green: 0.36, blue: 0.26)
    static let negativeFill = Color(red: 0.20, green: 0.70, blue: 0.38)
    static let selectedNegativeFill = Color(red: 0.02, green: 0.80, blue: 0.24)

    // The bars shine through these. Real materials are too slow to move this many labels smoothly.
    static let timeLabelBackground = labelBackground(
        light: UIColor(red: 0.97, green: 0.965, blue: 0.965, alpha: 0.68),
        dark: UIColor(white: 0.165, alpha: 0.68)
    )
    static let valueLabelBackground = labelBackground(
        light: UIColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 0.78),
        dark: UIColor(white: 0.15, alpha: 0.78)
    )

    private static func labelBackground(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }
}

private struct EnergyPriceValueBadge: View {
    @Environment(\.colorScheme) private var colorScheme

    let row: EnergyPriceGraphDisplayRow
    var showsForecast = false

    private var priceText: String {
        // Decimals would suggest that the forecast is more exact than it is.
        if showsForecast {
            return "~" + row.price.formatted(.number.precision(.fractionLength(0)))
        }
        return row.price.priceString.flatMap { $0.isEmpty ? nil : $0 } ?? "0.00"
    }

    private var valueBadgeShadowOpacity: Double {
        guard row.showsSelectedOverlay || row.isLowestPrice || row.isHighestPrice else { return 0 }
        return colorScheme == .dark ? 0.24 : 0.12
    }

    private var valueBadgeHighlightOpacity: Double {
        colorScheme == .dark && (row.showsSelectedOverlay || row.isLowestPrice || row.isHighestPrice) ? 0.3 : 0
    }

    var body: some View {
        HStack(spacing: 4) {
            if row.isLowestPrice {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(EnergyPriceGraphPalette.negativeFill)
                    .accessibilityLabel("Lowest price")
            } else if row.isHighestPrice {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(EnergyPriceGraphPalette.selectedPositiveFill)
                    .accessibilityLabel("Highest price")
            }

            EnergyPriceValueText(value: priceText, isFocused: row.isFocused)
                .foregroundStyle(.primary)
                .opacity(row.showsPrice || row.showsExtremePriceText ? 1 : 0)
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(EnergyPriceGraphPalette.valueLabelBackground)
                .shadow(color: .black.opacity(valueBadgeShadowOpacity), radius: colorScheme == .dark ? 4 : 4, y: 1)
                .shadow(color: .white.opacity(valueBadgeHighlightOpacity), radius: 3)
        }
        .opacity(row.showsPrice || row.isLowestPrice || row.isHighestPrice ? 1 : 0)
    }
}

private struct EnergyPriceBarRow: View {
    @Environment(\.colorScheme) private var colorScheme

    let row: EnergyPriceGraphDisplayRow
    let metrics: EnergyPriceGraphMetrics
    let rowHeight: CGFloat
    let plotWidth: CGFloat
    var showsForecast = false

    private let trackHeightFactor: CGFloat = 0.95

    private var dayBadgeText: String {
        row.startTime.formatted(.dateTime.weekday(.abbreviated).day().inMarketTimeZone)
    }

    private var timeLabelFontSize: CGFloat {
        row.isFocused ? 13 : 11
    }

    private var liftsValueBadge: Bool {
        (row.isLowestPrice || row.isHighestPrice) && row.isFocused == false && row.showsTimeLabel == false
    }

    private var selectedFill: Color {
        if showsForecast {
            return EnergyPriceGraphPalette.forecastAccent
        }
        return row.price >= 0 ? EnergyPriceGraphPalette.selectedPositiveFill : EnergyPriceGraphPalette.selectedNegativeFill
    }

    private var selectedLabelShadowOpacity: Double {
        guard row.showsSelectedOverlay else { return 0 }
        return colorScheme == .dark ? 0.24 : 0.12
    }

    private var selectedLabelHighlightOpacity: Double {
        colorScheme == .dark && row.showsSelectedOverlay ? 0.3 : 0
    }

    var body: some View {
        let trackHeight = max((rowHeight - 1) * trackHeightFactor, 3)
        let barFrame = metrics.barFrame(for: row.price, width: plotWidth)
        let zeroX = metrics.xPosition(for: 0, width: plotWidth)
        let positiveGradientWidth = max(metrics.xPosition(for: metrics.upperBound, width: plotWidth) - zeroX, 1)

        ZStack(alignment: .leading) {
            Color.clear
                .frame(width: plotWidth, height: rowHeight)

            if barFrame.width > 0 {
                if row.showsSelectedOverlay {
                    barFill(
                        trackHeight: trackHeight,
                        barFrame: barFrame,
                        fill: selectedFill
                    )
                } else if row.price >= 0 {
                    positiveBar(
                        trackHeight: trackHeight,
                        barFrame: barFrame,
                        positiveGradientWidth: positiveGradientWidth,
                        zeroX: zeroX
                    )
                } else {
                    barFill(trackHeight: trackHeight, barFrame: barFrame, fill: EnergyPriceGraphPalette.negativeFill)
                }
            }

            if row.showsDayChange {
                dayChangeSeparator(around: barFrame)
            }

            HStack(spacing: 8) {
                if row.showsTimeLabel || row.showsDayChange {
                    HStack(spacing: 4) {
                        if row.showsTimeLabel {
                            Text(row.timeLabel)
                                .font(.system(size: timeLabelFontSize, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background {
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(EnergyPriceGraphPalette.timeLabelBackground)
                                        .shadow(color: .black.opacity(selectedLabelShadowOpacity), radius: colorScheme == .dark ? 4 : 2, y: 1)
                                        .shadow(color: .white.opacity(selectedLabelHighlightOpacity), radius: 3)
                                }
                        }

                        if row.showsDayChange {
                            Text(dayBadgeText)
                                .font(.system(size: EnergyPriceGraphLayout.dayBadgeFontSize, weight: .semibold, design: .rounded))
                                .fixedSize()
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    EnergyPriceGraphPalette.timeLabelBackground,
                                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                                )
                        }
                    }
                }

                Spacer(minLength: 8)

                if liftsValueBadge == false {
                    EnergyPriceValueBadge(row: row, showsForecast: showsForecast)
                }
            }
            .padding(.leading, EnergyPriceGraphLayout.overlayLeadingPadding)
            .padding(.trailing, EnergyPriceGraphLayout.overlayTrailingPadding)
            .frame(width: plotWidth, height: rowHeight)
        }
        .frame(width: plotWidth, height: rowHeight, alignment: .leading)
    }

    private func dayChangeSeparator(around barFrame: (x: CGFloat, width: CGFloat)) -> some View {
        let gap: CGFloat = 3
        let leadingWidth = max(barFrame.x - gap, 0)
        let trailingStart = min(barFrame.x + barFrame.width + gap, plotWidth)
        let trailingWidth = max(plotWidth - trailingStart, 0)

        return ZStack(alignment: .leading) {
            separatorSegment(width: leadingWidth, x: leadingWidth / 2)
            separatorSegment(width: trailingWidth, x: trailingStart + trailingWidth / 2)
        }
        .frame(width: plotWidth, height: 1.1, alignment: .leading)
        .position(x: plotWidth / 2, y: 0)
    }

    private func separatorSegment(width: CGFloat, x: CGFloat) -> some View {
        Rectangle()
            .fill(.secondary.opacity(0.45))
            .frame(width: width, height: 1.3)
            .position(x: x, y: 0.65)
    }

    @ViewBuilder
    private func positiveBar(
        trackHeight: CGFloat,
        barFrame: (x: CGFloat, width: CGFloat),
        positiveGradientWidth: CGFloat,
        zeroX: CGFloat
    ) -> some View {
        let cornerRadius = min(trackHeight * 0.35, 4)
        let bar = (showsForecast ? EnergyPriceGraphPalette.forecastGradient : EnergyPriceGraphPalette.positiveGradient)
            .frame(width: positiveGradientWidth, height: trackHeight)
            .offset(x: zeroX - barFrame.x)
            .frame(width: barFrame.width, height: trackHeight, alignment: .leading)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .frame(width: barFrame.width, height: trackHeight)
            .offset(x: barFrame.x)

        bar
    }

    @ViewBuilder
    private func barFill(
        trackHeight: CGFloat,
        barFrame: (x: CGFloat, width: CGFloat),
        fill: Color
    ) -> some View {
        RoundedRectangle(cornerRadius: min(trackHeight * 0.35, 4), style: .continuous)
            .fill(fill)
            .frame(width: barFrame.width, height: trackHeight)
            .offset(x: barFrame.x)
    }
}

private struct ExpandedIntervalTransitionModifier: ViewModifier, Animatable {
    let collapsedOffsetY: CGFloat
    var positionProgress: CGFloat
    var revealProgress: CGFloat
    var opacity: CGFloat

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get {
            AnimatablePair(
                positionProgress,
                AnimatablePair(revealProgress, opacity)
            )
        }
        set {
            positionProgress = newValue.first
            revealProgress = newValue.second.first
            opacity = newValue.second.second
        }
    }

    func body(content: Content) -> some View {
        let scaleY = 0.08 + (0.92 * revealProgress)

        content
            .mask(
                Rectangle()
                    .scaleEffect(x: 1, y: scaleY, anchor: .center)
            )
            .offset(y: collapsedOffsetY * (1 - positionProgress))
            .opacity(opacity)
    }
}

/// Moves the graph like a timeline when it changes to another time range.
///
/// If the time ranges have no hours in common, the new one becomes a page above or below the old one on a strip,
/// and the strip moves as one piece. Otherwise the common rows stay and the other rows move in or out next to them.
///
/// This is a reference type because the transition of a removed view is the one from its last update,
/// at which the new time range wasn't known yet.
private final class EnergyPriceGraphTimeline {
    struct Row {
        let id: String
        let startTime: Date
        let minY: CGFloat
        let maxY: CGFloat
    }

    struct Content {
        let displayInterval: PriceGraphDisplayInterval
        let startTimes: [Date]
        let rows: [Row]
        let height: CGFloat
    }

    static let animationDuration: TimeInterval = 0.7
    static let animation = Animation.smooth(duration: animationDuration)

    private(set) var pageID = "page"
    /// The place of the current page on the strip.
    private(set) var pageMinY: CGFloat = 0

    private var content: Content?
    /// The distance from the place of a row to its place before it appears or after it disappears.
    private var offsets: [String: CGFloat] = [:]
    private var lastPageMoveTime: TimeInterval?

    func offset(for rowID: String) -> CGFloat? {
        offsets[rowID]
    }

    /// Lets the row fade instead of move the next time it appears or disappears.
    func removeOffset(for rowID: String) {
        offsets[rowID] = nil
    }

    func update(to newContent: Content, movesRows: Bool) {
        defer { content = newContent }

        guard let content, content.displayInterval == newContent.displayInterval, movesRows else {
            offsets.removeAll()
            return
        }

        guard
            content.startTimes != newContent.startTimes,
            let oldFirstRow = content.rows.first,
            let newFirstRow = newContent.rows.first
        else { return }

        let oldRows = Dictionary(content.rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let keptRows = newContent.rows.filter { oldRows[$0.id] != nil }

        if
            let firstKeptRow = keptRows.first,
            let lastKeptRow = keptRows.last,
            let oldFirstKeptRow = oldRows[firstKeptRow.id],
            let oldLastKeptRow = oldRows[lastKeptRow.id],
            isMovingPages == false
        {
            moveRows(
                from: content.rows,
                to: newContent.rows,
                distanceBefore: firstKeptRow.minY - oldFirstKeptRow.minY,
                distanceAfter: lastKeptRow.maxY - oldLastKeptRow.maxY,
                firstKeptTime: firstKeptRow.startTime
            )
        } else {
            movePage(
                to: "page-\(newFirstRow.id)",
                height: newContent.height,
                forward: newFirstRow.startTime > oldFirstRow.startTime
            )
        }
    }

    private var isMovingPages: Bool {
        guard let lastPageMoveTime else { return false }
        return ProcessInfo.processInfo.systemUptime - lastPageMoveTime < Self.animationDuration
    }

    private func movePage(to newPageID: String, height: CGFloat, forward: Bool) {
        guard newPageID != pageID else { return }

        let distance = height + EnergyPriceGraphLayout.rowSpacing

        pageID = newPageID
        pageMinY += forward ? distance : -distance
        lastPageMoveTime = ProcessInfo.processInfo.systemUptime
    }

    private func moveRows(
        from oldRows: [Row],
        to newRows: [Row],
        distanceBefore: CGFloat,
        distanceAfter: CGFloat,
        firstKeptTime: Date
    ) {
        let oldRowIDs = Set(oldRows.map(\.id))
        let newRowIDs = Set(newRows.map(\.id))

        for row in oldRows where newRowIDs.contains(row.id) == false {
            offsets[row.id] = row.startTime < firstKeptTime ? distanceBefore : distanceAfter
        }
        for row in newRows where oldRowIDs.contains(row.id) == false {
            offsets[row.id] = row.startTime < firstKeptTime ? -distanceBefore : -distanceAfter
        }
    }
}

/// Fades rows on the last points of their way out and on the first points of their way in.
///
/// The space above the rows is visible, so that they would otherwise vanish there abruptly.
private struct TimelineEdgeFadeModifier: ViewModifier, Animatable {
    private static let fadeDistance: CGFloat = 16

    var progress: CGFloat
    let distance: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let fadeDistance = min(Self.fadeDistance, abs(distance))
        let remainingDistance = (1 - progress) * abs(distance)

        content.opacity(fadeDistance > 0 ? min(max(remainingDistance / fadeDistance, 0), 1) : 1 - progress)
    }
}

private struct TimelineRowTransitionModifier: ViewModifier {
    let rowID: String
    let timeline: EnergyPriceGraphTimeline
    let isOutside: Bool

    func body(content: Content) -> some View {
        let offset = timeline.offset(for: rowID) ?? 0

        content
            .offset(y: isOutside ? offset : 0)
            .modifier(TimelineEdgeFadeModifier(progress: isOutside ? 1 : 0, distance: offset))
    }
}

/// Lets the bars of the forecast light up one after the other when they appear.
private struct ForecastRevealModifier: ViewModifier {
    let isEnabled: Bool
    let index: Int

    @State private var isRevealed = false

    private var delay: TimeInterval { 0.18 + Double(index) * 0.022 }

    func body(content: Content) -> some View {
        let isHidden = isEnabled && isRevealed == false

        content
            .mask(alignment: .leading) {
                Rectangle()
                    .scaleEffect(x: isHidden ? 0.02 : 1, anchor: .leading)
            }
            .brightness(isHidden ? 0.5 : 0)
            .opacity(isHidden ? 0 : 1)
            .onAppear {
                guard isEnabled else { return }
                withAnimation(.spring(response: 0.55, dampingFraction: 0.82).delay(delay)) {
                    isRevealed = true
                }
            }
    }
}

/// The graph drawn on the prices screen displaying the price for each upcoming hour.
struct EnergyPriceGraph: View {
    /// The upper part of the axis, where touches don't select prices.
    ///
    /// Touches below it already select the first price, so that it is as easy to reach as the others.
    static let headerHeight = EnergyPriceGraphLayout.axisHeight / 2

    private static let minimumHapticInterval: TimeInterval = 0.035

    @EnvironmentObject private var energyDataService: EnergyDataService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let prices: [EnergyPricePoint]?
    let displayInterval: PriceGraphDisplayInterval
    let allowsHourlyExpansion: Bool
    let enlargesHourlyPricesOnInteraction: Bool
    let showsForecast: Bool

    init(
        prices: [EnergyPricePoint]? = nil,
        displayInterval: PriceGraphDisplayInterval,
        allowsHourlyExpansion: Bool,
        enlargesHourlyPricesOnInteraction: Bool,
        showsForecast: Bool = false
    ) {
        self.prices = prices
        self.displayInterval = displayInterval
        self.allowsHourlyExpansion = allowsHourlyExpansion
        self.enlargesHourlyPricesOnInteraction = enlargesHourlyPricesOnInteraction
        self.showsForecast = showsForecast
    }

    @State private var selectedGroupIndex: Int?
    @State private var expandedIntervalSwitchDirection: Int?
    @State private var feedbackGenerator = UISelectionFeedbackGenerator()
    @State private var lastHapticTime: TimeInterval?
    @State private var timeline = EnergyPriceGraphTimeline()

    private var currentPrices: [EnergyPricePoint] {
        prices ?? energyDataService.energyData?.currentPrices ?? []
    }

    private var dataAnimationKey: String {
        currentPrices.map { pricePoint in
            let start = Int(pricePoint.startTime.timeIntervalSinceReferenceDate)
            let end = Int(pricePoint.endTime.timeIntervalSinceReferenceDate)
            let price = Int((pricePoint.marketprice * 100).rounded())
            return "\(start)-\(end)-\(price)"
        }
        .joined(separator: "|")
    }

    private var hourlyPriceGroups: [EnergyPriceHourGroup] {
        let calendar = Calendar.market
        let groupedPrices = Dictionary(grouping: currentPrices) { pricePoint in
            calendar.startOfHour(for: pricePoint.startTime)
        }

        return groupedPrices.keys.sorted().map { startTime in
            EnergyPriceHourGroup(
                hourStartTime: startTime,
                pricePoints: groupedPrices[startTime] ?? []
            )
        }
    }

    private func startsOnFullHour(_ date: Date) -> Bool {
        Calendar.market.component(.minute, from: date) == 0
    }

    private func showsDayChange(at index: Int, prices: [EnergyPricePoint]) -> Bool {
        guard index > 0 else { return false }
        return Calendar.market.isDate(prices[index - 1].startTime, inSameDayAs: prices[index].startTime) == false
    }

    private func showsDayChange(at index: Int, groups: [EnergyPriceHourGroup]) -> Bool {
        guard index > 0 else { return false }
        return Calendar.market.isDate(groups[index - 1].startTime, inSameDayAs: groups[index].startTime) == false
    }

    private func showsExtremes(minPrice: Double?, maxPrice: Double?) -> Bool {
        guard let minPrice, let maxPrice else { return false }
        return minPrice != maxPrice
    }

    private func isExtremePrice(_ price: Double, matching extremePrice: Double?) -> Bool {
        guard let extremePrice else { return false }
        return price == extremePrice
    }

    /// Rows are identified by their time, so that an hour stays the same row if the time range changes.
    private func rowID(_ kind: String, at time: Date) -> String {
        "\(kind)-\(Int(time.timeIntervalSinceReferenceDate))"
    }

    private func displayRows(for prices: [EnergyPricePoint], groups: [EnergyPriceHourGroup]) -> [EnergyPriceGraphDisplayRow] {
        switch displayInterval {
        case .fifteenMinutes:
            let minPrice = prices.map(\.marketprice).min()
            let maxPrice = prices.map(\.marketprice).max()
            let marksExtremes = showsExtremes(minPrice: minPrice, maxPrice: maxPrice)

            return prices.enumerated().map { index, pricePoint in
                let isSelected = selectedGroupIndex == index
                let isFullHour = startsOnFullHour(pricePoint.startTime)
                let isLowestPrice = isSelected && marksExtremes && isExtremePrice(pricePoint.marketprice, matching: minPrice)
                let isHighestPrice = isSelected && marksExtremes && isExtremePrice(pricePoint.marketprice, matching: maxPrice)

                return EnergyPriceGraphDisplayRow(
                    id: rowID("interval", at: pricePoint.startTime),
                    groupIndex: index,
                    startTime: pricePoint.startTime,
                    endTime: pricePoint.endTime,
                    price: pricePoint.marketprice,
                    showsDayChange: showsDayChange(at: index, prices: prices),
                    showsTimeLabel: isFullHour || isSelected,
                    isExpandedInterval: false,
                    isFocused: isSelected,
                    showsPrice: isFullHour || isSelected,
                    showsExtremePriceText: isSelected,
                    showsSelectedOverlay: isSelected,
                    isLowestPrice: isLowestPrice,
                    isHighestPrice: isHighestPrice
                )
            }

        case .sixtyMinutes:
            return hourlyDisplayRows(for: groups)
        }
    }

    private func hourlyDisplayRows(for groups: [EnergyPriceHourGroup]) -> [EnergyPriceGraphDisplayRow] {
        let minHourlyPrice = groups.map(\.averagePrice).min()
        let maxHourlyPrice = groups.map(\.averagePrice).max()
        let marksHourlyExtremes = showsExtremes(minPrice: minHourlyPrice, maxPrice: maxHourlyPrice)

        return groups.enumerated().flatMap { groupIndex, group in
            let groupShowsDayChange = showsDayChange(at: groupIndex, groups: groups)
            let expandsToIntervals = allowsHourlyExpansion
                && enlargesHourlyPricesOnInteraction == false
                && group.pricePoints.count > 1
            let isSelectedGroup = selectedGroupIndex == groupIndex

            if isSelectedGroup, expandsToIntervals {
                return group.pricePoints.enumerated().map { intervalIndex, pricePoint in
                    EnergyPriceGraphDisplayRow(
                        id: rowID("expanded", at: pricePoint.startTime),
                        groupIndex: groupIndex,
                        startTime: pricePoint.startTime,
                        endTime: pricePoint.endTime,
                        price: pricePoint.marketprice,
                        showsDayChange: groupShowsDayChange && intervalIndex == group.pricePoints.startIndex,
                        showsTimeLabel: true,
                        isExpandedInterval: true,
                        isFocused: false,
                        showsPrice: true,
                        showsExtremePriceText: true,
                        showsSelectedOverlay: true,
                        isLowestPrice: false,
                        isHighestPrice: false
                    )
                }
            }

            return [
                EnergyPriceGraphDisplayRow(
                    id: rowID("hour", at: group.hourStartTime),
                    groupIndex: groupIndex,
                    startTime: group.startTime,
                    endTime: group.endTime,
                    price: group.averagePrice,
                    showsDayChange: groupShowsDayChange,
                    showsTimeLabel: true,
                    isExpandedInterval: false,
                    isFocused: isSelectedGroup && enlargesHourlyPricesOnInteraction,
                    showsPrice: true,
                    showsExtremePriceText: true,
                    showsSelectedOverlay: isSelectedGroup && expandsToIntervals == false,
                    isLowestPrice: marksHourlyExtremes && isExtremePrice(group.averagePrice, matching: minHourlyPrice),
                    isHighestPrice: marksHourlyExtremes && isExtremePrice(group.averagePrice, matching: maxHourlyPrice)
                ),
            ]
        }
    }

    private func updateSelection(to rowIndex: Int?, rows: [EnergyPriceGraphDisplayRow]) {
        let boundedGroupIndex = rowIndex.flatMap { rows.indices.contains($0) ? rows[$0].groupIndex : nil }
        guard selectedGroupIndex != boundedGroupIndex else { return }
        let currentlyShowsExpandedIntervals = selectedGroupIndex.map { selectedGroupIndex in
            rows.contains { $0.groupIndex == selectedGroupIndex && $0.isExpandedInterval }
        } ?? false
        expandedIntervalSwitchDirection = if
            currentlyShowsExpandedIntervals,
            let selectedGroupIndex,
            let boundedGroupIndex
        {
            boundedGroupIndex > selectedGroupIndex ? 1 : -1
        } else {
            nil
        }

        if boundedGroupIndex != nil {
            playSelectionFeedback()
        } else {
            lastHapticTime = nil
        }

        if let rowIndex, rows.indices.contains(rowIndex) {
            timeline.removeOffset(for: rows[rowIndex].id)
        }

        selectedGroupIndex = boundedGroupIndex
    }

    private func playSelectionFeedback() {
        let currentTime = ProcessInfo.processInfo.systemUptime
        if let lastHapticTime,
           currentTime - lastHapticTime < Self.minimumHapticInterval {
            return
        }

        lastHapticTime = currentTime
        feedbackGenerator.selectionChanged()
        feedbackGenerator.prepare()
    }

    private var selectionAnimation: Animation {
        switch displayInterval {
        case .fifteenMinutes:
            return .spring(response: 0.26, dampingFraction: 0.88, blendDuration: 0.06)
        case .sixtyMinutes:
            guard allowsHourlyExpansion else {
                return .easeOut(duration: 0.12)
            }

            return .spring(response: 0.26, dampingFraction: 0.88, blendDuration: 0.06)
        }
    }


    private func rowTransition(
        for row: EnergyPriceGraphDisplayRow,
        collapsedOffsetY: CGFloat
    ) -> AnyTransition {
        guard displayInterval == .sixtyMinutes, row.isExpandedInterval else {
            return .modifier(
                active: TimelineRowTransitionModifier(rowID: row.id, timeline: timeline, isOutside: true),
                identity: TimelineRowTransitionModifier(rowID: row.id, timeline: timeline, isOutside: false)
            )
        }

        if let expandedIntervalSwitchDirection {
            return .push(from: expandedIntervalSwitchDirection > 0 ? .bottom : .top)
        }

        return .asymmetric(
            insertion: .modifier(
                active: ExpandedIntervalTransitionModifier(
                    collapsedOffsetY: collapsedOffsetY,
                    positionProgress: 0,
                    revealProgress: 0.22,
                    opacity: 0.82
                ),
                identity: ExpandedIntervalTransitionModifier(
                    collapsedOffsetY: collapsedOffsetY,
                    positionProgress: 1,
                    revealProgress: 1,
                    opacity: 1
                )
            ),
            removal: .modifier(
                active: ExpandedIntervalTransitionModifier(
                    collapsedOffsetY: collapsedOffsetY,
                    positionProgress: 0,
                    revealProgress: 0.08,
                    opacity: 0
                ),
                identity: ExpandedIntervalTransitionModifier(
                    collapsedOffsetY: collapsedOffsetY,
                    positionProgress: 1,
                    revealProgress: 1,
                    opacity: 1
                )
            )
        )
    }

    private func updateTimeline(
        prices: [EnergyPricePoint],
        rows: [EnergyPriceGraphDisplayRow],
        layout: EnergyPriceGraphLayout
    ) {
        var minY: CGFloat = 0
        let timelineRows = rows.enumerated().map { index, row in
            let maxY = minY + layout.rowHeight(at: index)
            defer { minY = maxY + EnergyPriceGraphLayout.rowSpacing }
            return EnergyPriceGraphTimeline.Row(id: row.id, startTime: row.startTime, minY: minY, maxY: maxY)
        }

        timeline.update(
            to: EnergyPriceGraphTimeline.Content(
                displayInterval: displayInterval,
                startTimes: prices.map(\.startTime),
                rows: timelineRows,
                height: layout.plotHeight
            ),
            movesRows: reduceMotion == false
        )
    }

    private func rowZIndex(for row: EnergyPriceGraphDisplayRow) -> Double {
        if row.showsSelectedOverlay {
            return 3
        }

        if row.showsPrice || row.showsTimeLabel || row.showsDayChange {
            return 2
        }

        if row.isExpandedInterval {
            return 1
        }

        return 0
    }

    private func liftsValueBadge(for row: EnergyPriceGraphDisplayRow) -> Bool {
        (row.isLowestPrice || row.isHighestPrice) && row.isFocused == false && row.showsTimeLabel == false
    }

    private func liftedValueBadgeYOffset(for rowHeight: CGFloat) -> CGFloat {
        -max(rowHeight * 0.28, 8)
    }

    private func rowWeight(for row: EnergyPriceGraphDisplayRow, at index: Int, rows: [EnergyPriceGraphDisplayRow]) -> CGFloat {
        guard selectedGroupIndex != nil else {
            return 1
        }

        switch displayInterval {
        case .fifteenMinutes:
            guard let focusedIndex = rows.firstIndex(where: \.isFocused) else {
                return 1
            }

            if index == focusedIndex {
                return EnergyPriceGraphLayout.focusedRowWeight
            }

            if abs(index - focusedIndex) == 1 {
                return EnergyPriceGraphLayout.adjacentFocusedRowWeight
            }

            return 1

        case .sixtyMinutes:
            guard let selectedGroupIndex else { return 1 }
            let selectedGroupIsExpanded = rows.contains {
                $0.groupIndex == selectedGroupIndex && $0.isExpandedInterval
            }

            if selectedGroupIsExpanded,
               row.groupIndex == selectedGroupIndex,
               row.isExpandedInterval
            {
                return EnergyPriceGraphLayout.expandedHourlyIntervalWeight
            }

            if selectedGroupIsExpanded,
               abs(row.groupIndex - selectedGroupIndex) == 1
            {
                return EnergyPriceGraphLayout.adjacentExpandedHourlyIntervalWeight
            }

            guard enlargesHourlyPricesOnInteraction else { return 1 }

            if row.groupIndex == selectedGroupIndex {
                return EnergyPriceGraphLayout.focusedHourlyRowWeight
            }

            if abs(row.groupIndex - selectedGroupIndex) == 1 {
                return EnergyPriceGraphLayout.adjacentFocusedHourlyRowWeight
            }

            return 1
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let prices = currentPrices
            let groups = hourlyPriceGroups
            let rows = displayRows(for: prices, groups: groups)
            let rowWeights = rows.enumerated().map { index, row in
                rowWeight(for: row, at: index, rows: rows)
            }
            let layout = EnergyPriceGraphLayout(
                rowWeights: rowWeights,
                availableHeight: geometry.size.height
            )
            let collapsedHourlyLayout = EnergyPriceGraphLayout(
                rowWeights: Array(repeating: 1, count: groups.count),
                availableHeight: geometry.size.height
            )
            let metrics = EnergyPriceGraphMetrics(prices: prices)
            let plotWidth = max(geometry.size.width, 0)
            let _ = updateTimeline(prices: prices, rows: rows, layout: layout)

            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    EnergyPriceGraphAxis(metrics: metrics, plotWidth: plotWidth)

                    ZStack(alignment: .top) {
                        ForEach([timeline.pageID], id: \.self) { pageID in
                            VStack(spacing: EnergyPriceGraphLayout.rowSpacing) {
                                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                                    let collapsedOffsetY = collapsedHourlyLayout.rowCenterY(at: row.groupIndex) - layout.rowCenterY(at: index)

                                    EnergyPriceBarRow(
                                        row: row,
                                        metrics: metrics,
                                        rowHeight: layout.rowHeight(at: index),
                                        plotWidth: plotWidth,
                                        showsForecast: showsForecast
                                    )
                                    .modifier(ForecastRevealModifier(isEnabled: showsForecast && reduceMotion == false, index: index))
                                    // Keeps a changing label on its row while the row moves.
                                    .geometryGroup()
                                    .transition(rowTransition(
                                        for: row,
                                        collapsedOffsetY: collapsedOffsetY
                                    ))
                                    .zIndex(max(rowZIndex(for: row), row.showsSelectedOverlay ? 5 : 0))
                                }
                            }
                            .offset(y: timeline.pageMinY)
                            .transition(.modifier(
                                active: TimelineEdgeFadeModifier(progress: 1, distance: layout.plotHeight),
                                identity: TimelineEdgeFadeModifier(progress: 0, distance: layout.plotHeight)
                            ))
                        }
                    }
                    .frame(height: layout.plotHeight, alignment: .top)
                    // Moves a new page together with the strip instead of placing it at its destination.
                    .geometryGroup()
                    .offset(y: -timeline.pageMinY)
                    .padding(.top, EnergyPriceGraphLayout.plotTopPadding)
                    .clipped()
                }
                .frame(width: plotWidth, height: geometry.size.height, alignment: .topLeading)

                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if liftsValueBadge(for: row) {
                        HStack {
                            Spacer(minLength: 0)

                            EnergyPriceValueBadge(row: row, showsForecast: showsForecast)
                        }
                        .padding(.leading, EnergyPriceGraphLayout.overlayLeadingPadding)
                        .padding(.trailing, EnergyPriceGraphLayout.overlayTrailingPadding)
                        .frame(width: plotWidth, height: layout.rowHeight(at: index), alignment: .trailing)
                        .position(
                            x: plotWidth / 2,
                            y: EnergyPriceGraphLayout.axisHeight
                                + EnergyPriceGraphLayout.plotTopPadding
                                + layout.rowCenterY(at: index)
                                + liftedValueBadgeYOffset(for: layout.rowHeight(at: index))
                        )
                        .zIndex(4)
                        .allowsHitTesting(false)
                    }
                }
            }
            .animation(selectionAnimation, value: selectedGroupIndex)
            .animation(EnergyPriceGraphTimeline.animation, value: dataAnimationKey)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        // Dragging from the header changes the day.
                        guard value.startLocation.y >= Self.headerHeight else { return }
                        updateSelection(to: layout.index(at: value.location.y), rows: rows)
                    }
                    .onEnded { _ in
                        updateSelection(to: nil, rows: rows)
                    }
            )
        }
        .onAppear {
            feedbackGenerator.prepare()
        }
        .onChange(of: displayInterval) { _, _ in
            expandedIntervalSwitchDirection = nil
            selectedGroupIndex = nil
        }
        .onChange(of: dataAnimationKey) { _, _ in
            expandedIntervalSwitchDirection = nil
            selectedGroupIndex = nil
        }
        .dynamicTypeSize(.medium)
    }
}
