//
//  ContentView.swift
//  AwattarApp
//
//  Created by Léon Becker on 06.09.20.
//

import SwiftUI

enum PricesLayout {
    static let graphTrailingPadding: CGFloat = 12
    static let graphTopPadding: CGFloat = 4
    static let graphBottomPadding: CGFloat = 6
    static let graphLeadingPadding: CGFloat = 7
    static let axisLabelSideInset: CGFloat = 8
    static let statusIndicatorWidth: CGFloat = 14
    static let statusTopPadding: CGFloat = 0
    static let statusBottomPadding: CGFloat = 4

    static var statusLeadingPadding: CGFloat {
        graphLeadingPadding + axisLabelSideInset - (statusIndicatorWidth / 2)
    }
}

private enum PricesDataMode: String, CaseIterable, Identifiable {
    case current
    case history
    case forecast

    var id: String { rawValue }

    var title: String {
        switch self {
        case .current:
            return "Current".localized()
        case .history:
            return "History".localized()
        case .forecast:
            return "Forecast".localized()
        }
    }
}

private struct PriceHistoryRequestKey: Hashable {
    let mode: PricesDataMode
    let areaKey: String
    let selectedDate: Date
    let taxEnabled: Bool
    let fixedPriceAddOn: Double
    let percentagePriceAddOn: Double
    let orderedAddOns: [PriceAddOnConfiguration]
}

private struct PriceIntervalKey: Hashable {
    let startTime: Date
    let endTime: Date
}

/// Dragging down shows the previous day and dragging up the next one.
private struct DayDragGesture: UIGestureRecognizerRepresentable {
    private static let requiredDistance: CGFloat = 36

    /// Drags that start further down are left to the view.
    var maximumStartY: CGFloat?
    let onDrag: (_ dayOffset: Int) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let converter: CoordinateSpaceConverter
        var maximumStartY: CGFloat?
        var hasChangedDay = false

        init(converter: CoordinateSpaceConverter) {
            self.converter = converter
        }

        func gestureRecognizer(_: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let maximumStartY else { return true }
            return converter.convert(globalPoint: touch.location(in: nil)).y <= maximumStartY
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let recognizer = gestureRecognizer as? UIPanGestureRecognizer else { return false }

            let velocity = recognizer.velocity(in: recognizer.view)
            return abs(velocity.y) > abs(velocity.x)
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // The graph follows touches from the start, but buttons must not be triggered as well.
            maximumStartY != nil
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(converter: converter)
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.maximumNumberOfTouches = 1
        recognizer.delegate = context.coordinator
        context.coordinator.maximumStartY = maximumStartY
        return recognizer
    }

    func updateUIGestureRecognizer(_: UIPanGestureRecognizer, context: Context) {
        context.coordinator.maximumStartY = maximumStartY
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began:
            context.coordinator.hasChangedDay = false
        case .changed:
            let distance = recognizer.translation(in: recognizer.view).y
            guard context.coordinator.hasChangedDay == false, abs(distance) >= Self.requiredDistance else { return }
            context.coordinator.hasChangedDay = true
            onDrag(distance > 0 ? -1 : 1)
        default:
            break
        }
    }
}

struct PricesView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var energyDataService: EnergyDataService
    @EnvironmentObject private var settingsManager: SettingsManager
    @EnvironmentObject private var proSupporterStore: ProSupporterStore

    let onPresentProPaywall: () -> Void

    @AppStorage("priceGraphDisplayInterval") private var storedDisplayInterval = PriceGraphDisplayInterval.defaultInterval.rawValue
    @AppStorage("enlargeHourlyPricesOnInteraction") private var enlargeHourlyPricesOnInteraction = false
    @State private var dataMode = PricesDataMode.current
    @State private var selectedHistoryDate = PriceHistoryDateOptions.defaultDate
    @State private var historyData: EnergyData?
    @State private var historyDownloadFailed = false
    @State private var isDownloadingHistory = false
    @State private var showsHistoryDatePicker = false
    @State private var datePickerHistoryDate = PriceHistoryDateOptions.defaultDate
    @State private var showsDisplayIntervalInfo = false
    @State private var temporarilyShowsPricesWithoutFees = false
    /// When the lightning of the forecast button started, as long as it is visible.
    @State private var lightningDate: Date?

    private var pricingConfiguration: PricingConfiguration {
        settingsManager.setting.pricingConfiguration
    }

    private var hasConfiguredFees: Bool {
        proSupporterStore.hasPro && settingsManager.setting.hasStoredProAddOns
    }

    private var pricingConfigurationWithoutFees: PricingConfiguration {
        PricingConfiguration(
            fixedPriceAddOn: 0,
            percentagePriceAddOn: 0,
            taxEnabled: pricingConfiguration.taxEnabled,
            orderedAddOns: pricingConfiguration.orderedAddOns.filter { $0.kind == .tax },
            marketArea: pricingConfiguration.marketArea
        )
    }

    private var visiblePrices: [EnergyPricePoint] {
        let energyData: EnergyData?

        switch dataMode {
        case .current:
            energyData = energyDataService.energyData
        case .history:
            if historyData == nil, isDownloadingHistory {
                energyData = energyDataService.energyData
            } else {
                energyData = historyData
            }
        case .forecast:
            return forecastPrices
        }

        guard let energyData else { return [] }
        guard temporarilyShowsPricesWithoutFees else {
            return energyData.currentPrices
        }

        return pricesWithoutFees(from: energyData)
    }

    private func pricesWithoutFees(from energyData: EnergyData) -> [EnergyPricePoint] {
        var rawPricesByInterval: [PriceIntervalKey: EnergyPricePoint] = [:]

        for pricePoint in energyData.prices {
            rawPricesByInterval[
                PriceIntervalKey(startTime: pricePoint.startTime, endTime: pricePoint.endTime)
            ] = pricePoint
        }

        let rawVisiblePrices = energyData.currentPrices.compactMap { pricePoint in
            rawPricesByInterval[
                PriceIntervalKey(startTime: pricePoint.startTime, endTime: pricePoint.endTime)
            ]
        }

        return EnergyData.adjustedPrices(
            rawVisiblePrices,
            with: pricingConfigurationWithoutFees
        )
    }

    /// The predicted prices following the last published price.
    private var forecastPrices: [EnergyPricePoint] {
        guard
            let forecastData = energyDataService.forecastData,
            let lastPublishedTime = energyDataService.energyData?.prices.map(\.endTime).max()
        else { return [] }

        return EnergyData.adjustedPrices(
            forecastData.prices
                .filter { $0.startTime >= lastPublishedTime }
                .sorted { $0.startTime < $1.startTime },
            with: temporarilyShowsPricesWithoutFees ? pricingConfigurationWithoutFees : pricingConfiguration
        )
    }

    private var hasForecast: Bool {
        forecastPrices.isEmpty == false
    }

    private var todayEnergyData: EnergyData? {
        guard var energyData = energyDataService.energyData else { return nil }

        let calendar = PriceHistoryDateOptions.calendar(for: pricingConfiguration.marketArea)
        let today = PriceHistoryDateOptions.today(for: pricingConfiguration.marketArea)
        energyData.currentPrices = EnergyData.adjustedPrices(
            energyData.prices.filter { pricePoint in
                calendar.isDate(pricePoint.startTime, inSameDayAs: today)
            }
            .sorted { $0.startTime < $1.startTime },
            with: pricingConfiguration
        )
        return energyData
    }

    private var hasVisiblePriceData: Bool {
        visiblePrices.isEmpty == false
    }

    private var hasFifteenMinutePriceIntervals: Bool {
        visiblePrices.contains { pricePoint in
            abs(pricePoint.endTime.timeIntervalSince(pricePoint.startTime) - TimeInterval(15 * 60)) < 1
        }
    }

    private var effectiveDisplayInterval: PriceGraphDisplayInterval {
        hasFifteenMinutePriceIntervals ? displayInterval : .sixtyMinutes
    }

    private var displayInterval: PriceGraphDisplayInterval {
        PriceGraphDisplayInterval(rawValue: storedDisplayInterval) ?? .defaultInterval
    }

    private var displayIntervalBinding: Binding<PriceGraphDisplayInterval> {
        Binding {
            displayInterval
        } set: { newValue in
            storedDisplayInterval = newValue.rawValue
        }
    }

    private var historyRequestKey: PriceHistoryRequestKey {
        PriceHistoryRequestKey(
            mode: dataMode,
            areaKey: pricingConfiguration.marketArea.key,
            selectedDate: selectedHistoryDate,
            taxEnabled: pricingConfiguration.taxEnabled,
            fixedPriceAddOn: pricingConfiguration.fixedPriceAddOn,
            percentagePriceAddOn: pricingConfiguration.percentagePriceAddOn,
            orderedAddOns: pricingConfiguration.orderedAddOns
        )
    }

    init(onPresentProPaywall: @escaping () -> Void = {}) {
        self.onPresentProPaywall = onPresentProPaywall
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if dataMode == .history || hasVisiblePriceData {
                    statusRow

                    if hasVisiblePriceData {
                        graph

                        if hasForecast, dataMode != .history {
                            forecastButton
                        }
                    } else if dataMode == .history {
                        historyUnavailableView
                    } else {
                        DataDownloadAndError()
                    }
                } else {
                    DataDownloadAndError()
                }
            }
            .animation(.easeInOut, value: hasVisiblePriceData)
            .animation(.easeInOut, value: hasForecast)
            .appScreenBackground()
            .overlayPreferenceValue(ForecastButtonCenterKey.self) { buttonCenter in
                GeometryReader { geometry in
                    if let buttonCenter, let lightningDate {
                        ForecastLightning(origin: geometry[buttonCenter], startDate: lightningDate)
                    }
                }
                .ignoresSafeArea()
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
        }
        .task(id: lightningDate) {
            guard lightningDate != nil else { return }
            try? await Task.sleep(for: .seconds(ForecastLightning.duration))
            guard Task.isCancelled == false else { return }
            lightningDate = nil
        }
        .onChange(of: dataMode) { _, newMode in
            guard newMode != .forecast else { return }
            lightningDate = nil
        }
        .task(id: historyRequestKey) {
            await loadHistoryIfNeeded()
        }
        .onChange(of: proSupporterStore.hasPro) { _, hasPro in
            guard hasPro == false, dataMode == .history else { return }
            resetToCurrentPrices()
        }
        .onChange(of: hasForecast) { _, hasForecast in
            guard hasForecast == false, dataMode == .forecast else { return }
            resetToCurrentPrices()
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase != .active else { return }
            temporarilyShowsPricesWithoutFees = false
        }
        .onChange(of: hasConfiguredFees) { _, hasFees in
            guard hasFees == false else { return }
            temporarilyShowsPricesWithoutFees = false
        }
        .onDisappear {
            temporarilyShowsPricesWithoutFees = false
        }
    }

    private var graph: some View {
        EnergyPriceGraph(
            prices: visiblePrices,
            displayInterval: effectiveDisplayInterval,
            allowsHourlyExpansion: hasFifteenMinutePriceIntervals,
            enlargesHourlyPricesOnInteraction: enlargeHourlyPricesOnInteraction,
            showsForecast: dataMode == .forecast
        )
            .modifier(LightningShakeModifier(trigger: lightningDate))
            .padding(.leading, PricesLayout.graphLeadingPadding)
            .padding(.trailing, PricesLayout.graphTrailingPadding)
            .padding(.bottom, PricesLayout.graphBottomPadding)
            .padding(.top, PricesLayout.graphTopPadding)
            .gesture(DayDragGesture(
                maximumStartY: PricesLayout.graphTopPadding + EnergyPriceGraph.headerHeight,
                onDrag: changeDay
            ))
    }

    private var statusRow: some View {
        HStack {
            switch dataMode {
            case .current:
                currentControls
                    .padding(.leading, 2)
            case .history:
                historyControls
            case .forecast:
                forecastControls
            }
            
            Spacer(minLength: 8)

            if hasFifteenMinutePriceIntervals {
                intervalPicker

                Button {
                    showsDisplayIntervalInfo = true
                } label: {
                    Image(systemName: "info.circle")
                        .imageScale(.medium)
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Price graph interval info")
            }
        }
        .padding(.leading, PricesLayout.statusLeadingPadding)
        .padding(.trailing, PricesLayout.graphTrailingPadding)
        .padding(.top, PricesLayout.statusTopPadding)
        .padding(.bottom, PricesLayout.statusBottomPadding)
        .contentShape(Rectangle())
        .gesture(DayDragGesture(onDrag: changeDay))
        .alert("", isPresented: $showsDisplayIntervalInfo) {
            Button("OK", role: .cancel) {}
        } message: {
            // With enlarged hourly prices, tapping an hour doesn't show the 15-minute prices.
            Text(
                enlargeHourlyPricesOnInteraction
                    ? "60m (recommended): Better readability showing the hourly averages.\n\n15m: See all price points directly."
                    : "60m (recommended): Better readability showing the hourly averages. Tap an hour for 15-min prices.\n\n15m: See all price points directly."
            )
        }
    }

    private var currentControls: some View {
        dataSelectionMenu
    }

    private var historyControls: some View {
        HStack(spacing: 0) {
            historyDayButton(dayOffset: -1, systemImage: "chevron.left", accessibilityLabel: "Previous day")

            historySelectionMenu {
                historyDateLabel
                    .padding(.vertical, 8)
                    .padding(.horizontal, 4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Select history date")
            .popover(isPresented: $showsHistoryDatePicker, arrowEdge: .top) {
                historyDatePickerPopover
            }

            historyDayButton(dayOffset: 1, systemImage: "chevron.right", accessibilityLabel: "Next day")
        }
        .foregroundStyle(historyDownloadFailed ? AppTheme.error : .blue)
        .font(.fCaption)
        .fixedSize(horizontal: true, vertical: false)
        .animation(.snappy(duration: 0.25), value: selectedHistoryDateTitle)
    }

    private var forecastControls: some View {
        Button(action: resetToCurrentPrices) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left")
                    .fontWeight(.semibold)
                    .frame(width: 28, height: 34)
                    .padding(.vertical, -2)

                Text(forecastDateTitle)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.blue)
        .font(.fCaption)
    }

    private var forecastDateTitle: String {
        guard let firstPrice = forecastPrices.first else { return "Forecast".localized() }
        let date = PriceHistoryDateOptions.title(for: firstPrice.startTime, marketArea: pricingConfiguration.marketArea)
        return "\("Forecast".localized()) · \(date)"
    }

    private var forecastButton: some View {
        HStack {
            Spacer()

            ForecastButton(isOn: dataMode == .forecast) {
                if dataMode == .forecast {
                    resetToCurrentPrices()
                } else {
                    showForecast()
                }
            }
            .anchorPreference(key: ForecastButtonCenterKey.self, value: .center) { $0 }
        }
        .padding(.trailing, PricesLayout.graphTrailingPadding)
        .padding(.bottom, PricesLayout.graphBottomPadding)
        .transition(.opacity)
    }

    private func historyDayButton(
        dayOffset: Int,
        systemImage: String,
        accessibilityLabel: LocalizedStringKey
    ) -> some View {
        let date = PriceHistoryDateOptions.date(
            byAddingDays: dayOffset,
            to: selectedHistoryDate,
            marketArea: pricingConfiguration.marketArea
        )

        return Button {
            showHistoryDay(date)
        } label: {
            Image(systemName: systemImage)
                .fontWeight(.semibold)
                .frame(width: 28, height: 34)
                .contentShape(Rectangle())
                // Keeps the row as high as without the buttons, so that the graph stays in place.
                .padding(.vertical, -2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(date == nil ? "Upcoming (default)" : accessibilityLabel)
    }

    private var historyDateLabel: some View {
        HStack(spacing: 4) {
            historyModeIcon

            Text(selectedHistoryDateTitle)
                .font(.fCaption)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    @ViewBuilder
    private var historyModeIcon: some View {
        if isDownloadingHistory {
            ProgressView()
                .frame(width: PricesLayout.statusIndicatorWidth, height: PricesLayout.statusIndicatorWidth)
                .scaleEffect(0.7, anchor: .center)
                .progressViewStyle(CircularProgressViewStyle(tint: .secondary))
        } else if historyDownloadFailed {
            Image(systemName: "exclamationmark.circle.fill")
                .imageScale(.medium)
                .frame(width: PricesLayout.statusIndicatorWidth, height: PricesLayout.statusIndicatorWidth)
        } else {
            Image(systemName: "clock.arrow.circlepath")
                .imageScale(.medium)
                .frame(width: PricesLayout.statusIndicatorWidth, height: PricesLayout.statusIndicatorWidth)
        }
    }

    private var dataSelectionMenu: some View {
        Menu {
            Button {
                energyDataService.download(setting: settingsManager.setting)
            } label: {
                Label("Refresh".localized(), systemImage: "arrow.triangle.2.circlepath")
            }

            Divider()

            todayHistoryDateButton

            recentHistoryDateButtons

            Button {
                presentHistoryDatePicker()
            } label: {
                Label("Custom date".localized(), systemImage: proSupporterStore.hasPro ? "calendar.badge.clock" : "lock")
            }

            if hasConfiguredFees {
                Divider()

                Toggle(isOn: $temporarilyShowsPricesWithoutFees) {
                    Label("Temporarily show without fees".localized(), systemImage: "tag.slash")
                }
            }
        } label: {
            dataSelectionLabel
                .padding(.vertical, 8)
                .padding(.trailing, 10)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .accessibilityLabel("Price data selection")
        .popover(isPresented: $showsHistoryDatePicker, arrowEdge: .top) {
            historyDatePickerPopover
        }
    }

    private func historySelectionMenu<LabelContent: View>(
        @ViewBuilder label: () -> LabelContent
    ) -> some View {
        Menu {
            Button {
                resetToCurrentPrices()
            } label: {
                Label("Upcoming (default)".localized(), systemImage: "bolt")
            }

            Divider()

            todayHistoryDateButton

            recentHistoryDateButtons

            Button {
                presentHistoryDatePicker()
            } label: {
                Label("Custom date".localized(), systemImage: proSupporterStore.hasPro ? "calendar.badge.clock" : "lock")
            }
        } label: {
            label()
        }
    }

    private var todayHistoryDateButton: some View {
        Button {
            selectToday()
        } label: {
            Label("Today".localized(), systemImage: proSupporterStore.hasPro ? "calendar" : "lock")
        }
    }

    private var recentHistoryDateButtons: some View {
        ForEach(PriceHistoryDateOptions.recentDates(for: pricingConfiguration.marketArea), id: \.self) { date in
            Button {
                selectHistoryDate(date)
            } label: {
                Label(
                    PriceHistoryDateOptions.title(for: date, marketArea: pricingConfiguration.marketArea),
                    systemImage: proSupporterStore.hasPro ? "calendar" : "lock"
                )
            }
        }
    }

    private var selectedHistoryDateTitle: String {
        PriceHistoryDateOptions.title(for: selectedHistoryDate, marketArea: pricingConfiguration.marketArea)
    }

    @ViewBuilder
    private var dataSelectionLabel: some View {
        switch dataMode {
        case .current:
            UpdatedDataView(
                fillsAvailableWidth: false,
                refreshEnabled: false,
                statusOverride: "Prices up to date · Tap for more".localized()
            )
            .layoutPriority(-1)
        case .history, .forecast:
            EmptyView()
        }
    }

    private var historyUnavailableView: some View {
        VStack(spacing: 18) {
            Spacer()

            if isDownloadingHistory {
                ProgressView("Loading history".localized())
            } else {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 42, weight: .semibold))
                    .foregroundStyle(historyDownloadFailed ? AppTheme.error : AppTheme.accent)

                Text(historyDownloadFailed ? "Couldn't get history".localized() : "No history data available".localized())
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)

                Button {
                    Task { await loadHistory(force: true) }
                } label: {
                    Label("Retry".localized(), systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.accent)
            }

            Spacer()
        }
        .padding()
    }

    private var intervalPicker: some View {
        Picker("Price graph interval", selection: displayIntervalBinding) {
            ForEach(PriceGraphDisplayInterval.allCases) { interval in
                Text(interval.title)
                    .tag(interval)
            }
        }
        .pickerStyle(.segmented)
        .frame(width: 104)
    }

    private var historyDatePickerPopover: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "calendar")
                    .foregroundStyle(AppTheme.accent)
                    .frame(width: 20)

                Text("Historical prices".localized())
                    .font(.headline)

                Spacer()
            }
            .padding(.top, 18)
            .padding(.horizontal, 20)

            DatePicker(
                "Date".localized(),
                selection: $datePickerHistoryDate,
                in: PriceHistoryDateOptions.selectableRange(for: pricingConfiguration.marketArea),
                displayedComponents: .date
            )
            .datePickerStyle(.graphical)
            .environment(\.calendar, .market)
            .environment(\.timeZone, MarketTimeZone.current)
            .labelsHidden()
            .tint(AppTheme.accent)
            .frame(height: 330)
            .clipped()
        }
        .padding(.vertical)
        .padding(.horizontal, 8)
        .frame(width: 340, height: 400)
        .transaction { transaction in
            transaction.animation = nil
        }
        .presentationCompactAdaptation(.popover)
        .onChange(of: datePickerHistoryDate) { _, newDate in
            showsHistoryDatePicker = false
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 180_000_000)
                selectHistoryDate(newDate)
            }
        }
    }

    @MainActor
    private func loadHistoryIfNeeded() async {
        guard dataMode == .history, proSupporterStore.hasPro else { return }

        if PriceHistoryDateOptions.isSameDay(
            selectedHistoryDate,
            PriceHistoryDateOptions.today(for: pricingConfiguration.marketArea),
            marketArea: pricingConfiguration.marketArea
        ) {
            let todayData = todayEnergyData
            historyData = todayData
            historyDownloadFailed = todayData == nil
            isDownloadingHistory = false
            return
        }

        await loadHistory(force: false)
    }

    @MainActor
    private func loadHistory(force: Bool) async {
        guard dataMode == .history, proSupporterStore.hasPro else { return }

        if
            !force,
            var existingHistoryData = historyData,
            existingHistoryData.area == pricingConfiguration.marketArea.key
        {
            let containsSelectedDate = existingHistoryData.currentPrices.contains { pricePoint in
                PriceHistoryDateOptions.isSameDay(
                    pricePoint.startTime,
                    selectedHistoryDate,
                    marketArea: pricingConfiguration.marketArea
                )
            }
            if containsSelectedDate {
                existingHistoryData.computeValues(
                    with: pricingConfiguration,
                    includesPastPrices: true
                )
                historyData = existingHistoryData
                isDownloadingHistory = false
                return
            }
        }

        // If another day was selected meanwhile, this download must not change anything anymore.
        let requestKey = historyRequestKey
        var isOutdated: Bool { Task.isCancelled || requestKey != historyRequestKey }

        isDownloadingHistory = true
        historyDownloadFailed = false
        defer {
            if isOutdated == false {
                isDownloadingHistory = false
            }
        }

        do {
            var downloadedHistoryData = try await EnergyData.downloadHistory(
                marketArea: pricingConfiguration.marketArea,
                date: selectedHistoryDate
            )
            guard isOutdated == false else { return }
            downloadedHistoryData.computeValues(
                with: pricingConfiguration,
                includesPastPrices: true
            )
            historyData = downloadedHistoryData
        } catch {
            guard !Self.isCancellation(error), isOutdated == false else { return }
            historyData = nil
            historyDownloadFailed = true
        }
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError {
            return true
        }

        if let urlError = error as? URLError, urlError.code == .cancelled {
            return true
        }

        return (error as NSError).code == NSURLErrorCancelled
    }

    private func selectHistoryDate(_ date: Date) {
        guard proSupporterStore.hasPro else {
            onPresentProPaywall()
            return
        }

        temporarilyShowsPricesWithoutFees = false

        if dataMode == .current {
            historyData = nil
        }

        selectedHistoryDate = date
        isDownloadingHistory = true
        historyDownloadFailed = false
        dataMode = .history
    }

    private func selectToday() {
        guard proSupporterStore.hasPro else {
            onPresentProPaywall()
            return
        }

        temporarilyShowsPricesWithoutFees = false
        selectedHistoryDate = PriceHistoryDateOptions.today(for: pricingConfiguration.marketArea)
        let todayData = todayEnergyData
        historyData = todayData
        isDownloadingHistory = false
        historyDownloadFailed = todayData == nil
        dataMode = .history
    }

    /// Shows the given day, or the upcoming prices, which follow after today, if there is none.
    private func showHistoryDay(_ date: Date?) {
        guard let date else {
            resetToCurrentPrices()
            return
        }
        if date == PriceHistoryDateOptions.today(for: pricingConfiguration.marketArea) {
            selectToday()
        } else {
            selectHistoryDate(date)
        }
    }

    private func showForecast() {
        temporarilyShowsPricesWithoutFees = false
        dataMode = .forecast
        lightningDate = reduceMotion ? nil : Date()
    }

    private func changeDay(by dayOffset: Int) {
        // The forecast is the day after the upcoming prices.
        if dataMode == .current, dayOffset > 0, hasForecast {
            showForecast()
            UISelectionFeedbackGenerator().selectionChanged()
            return
        }
        if dataMode == .forecast {
            guard dayOffset < 0 else { return }
            resetToCurrentPrices()
            UISelectionFeedbackGenerator().selectionChanged()
            return
        }

        // Pulling down is a common gesture to refresh, so that it must not open the paywall.
        guard proSupporterStore.hasPro else { return }

        switch dataMode {
        case .current:
            guard dayOffset < 0 else { return }
            selectToday()
        case .history:
            showHistoryDay(PriceHistoryDateOptions.date(
                byAddingDays: dayOffset,
                to: selectedHistoryDate,
                marketArea: pricingConfiguration.marketArea
            ))
        case .forecast:
            return
        }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func presentHistoryDatePicker() {
        guard proSupporterStore.hasPro else {
            onPresentProPaywall()
            return
        }

        datePickerHistoryDate = selectedHistoryDate
        showsHistoryDatePicker = true
    }

    private func resetToCurrentPrices() {
        temporarilyShowsPricesWithoutFees = false
        isDownloadingHistory = false
        historyDownloadFailed = false
        historyData = nil
        dataMode = .current
    }
}

private struct ForecastButton: View {
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "sparkles")
                    .symbolEffect(.bounce, options: .speed(0.8), value: isOn)

                Text("Forecast".localized())
            }
            .font(.fCaption.weight(.semibold))
            .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(EnergyPriceGraphPalette.forecastGradient))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(isOn ? .regular.tint(EnergyPriceGraphPalette.forecastAccent).interactive() : .regular.interactive(), in: .capsule)
        .animation(.smooth(duration: 0.35), value: isOn)
        .sensoryFeedback(trigger: isOn) { _, isOn in
            isOn ? .impact(weight: .heavy, intensity: 1) : .impact(weight: .light)
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private enum PriceHistoryDateOptions {
    static var defaultDate: Date {
        Calendar.market.startOfDay(for: Date()).addingTimeInterval(-24 * 60 * 60)
    }

    static func calendar(for marketArea: MarketArea) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: marketArea.timezone) ?? .current
        return calendar
    }

    static func selectableRange(for marketArea: MarketArea) -> ClosedRange<Date> {
        Date.distantPast...latestSelectableDate(for: marketArea)
    }

    static func recentDates(for marketArea: MarketArea) -> [Date] {
        let calendar = calendar(for: marketArea)
        let today = today(for: marketArea)

        return (1...4).compactMap { dayOffset in
            calendar.date(byAdding: .day, value: -dayOffset, to: today)
        }
    }

    static func today(for marketArea: MarketArea) -> Date {
        calendar(for: marketArea).startOfDay(for: Date())
    }

    static func latestSelectableDate(for marketArea: MarketArea) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: marketArea.timezone) ?? .current
        let today = calendar.startOfDay(for: Date())

        return calendar.date(byAdding: .day, value: -1, to: today) ?? defaultDate
    }

    /// The start of the day the given number of days away, or nil if that day is after today.
    static func date(byAddingDays dayOffset: Int, to date: Date, marketArea: MarketArea) -> Date? {
        let calendar = calendar(for: marketArea)
        let newDate = calendar.date(byAdding: .day, value: dayOffset, to: calendar.startOfDay(for: date))
        return newDate.flatMap { $0 <= today(for: marketArea) ? $0 : nil }
    }

    static func isSameDay(_ lhs: Date, _ rhs: Date, marketArea: MarketArea) -> Bool {
        let calendar = calendar(for: marketArea)
        return calendar.isDate(lhs, inSameDayAs: rhs)
    }

    static func title(for date: Date, marketArea: MarketArea) -> String {
        let calendar = calendar(for: marketArea)

        if calendar.isDateInToday(date) {
            return "Today".localized()
        }

        if
            let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: Date())),
            calendar.isDate(date, inSameDayAs: yesterday)
        {
            return "Yesterday".localized()
        }

        if
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date())),
            calendar.isDate(date, inSameDayAs: tomorrow)
        {
            return "Tomorrow".localized()
        }

        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }
}

struct HomeView_Previews: PreviewProvider {
    static var previews: some View {
        PricesView()
            .environmentObject(EnergyDataService())
            .environmentObject(SettingsManager.shared)
            .environmentObject(ProSupporterStore.preview(hasPro: false))
    }
}
