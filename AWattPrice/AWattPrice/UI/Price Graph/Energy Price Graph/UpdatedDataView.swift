//
//  UpdatedDataView.swift
//  AWattPrice
//
//  Created by Léon Becker on 14.11.20.
//

import SwiftUI

/// Shows whether the prices are up to date, or that they couldn't be refreshed.
///
/// It is the label of the menu with the other price data.
struct UpdatedDataView: View {
    @EnvironmentObject var energyDataService: EnergyDataService

    @State private var displayedDownloadState = EnergyDataService.DownloadState.idle
    /// Whether the shown download follows one that failed.
    @State private var isRetrying = false
    @State private var startedShowingDownloadAt: Date?
    @State private var finishDisplayTask: Task<Void, Never>?

    private let minimumDownloadingDisplayDuration: TimeInterval = 0.8

    private var actualDownloadStateKey: Int {
        downloadStateKey(for: energyDataService.downloadState)
    }

    private var displayedDownloadStateKey: Int {
        downloadStateKey(for: displayedDownloadState)
    }

    private func downloadStateKey(for downloadState: EnergyDataService.DownloadState) -> Int {
        switch downloadState {
        case .idle:
            return 0
        case .downloading:
            return 1
        case .finished:
            return 2
        case .failed:
            return 3
        }
    }

    private var statusText: String {
        switch displayedDownloadState {
        case .failed:
            return "Update failed".localized()
        case .downloading where isRetrying:
            return "Refreshing".localized()
        case .downloading, .idle, .finished:
            // The app refreshes the prices regularly, so the ones from before are still up to date during a download.
            return "Prices up to date".localized()
        }
    }

    private var statusColor: Color {
        switch displayedDownloadState {
        case .downloading:
            return .secondary
        case .failed:
            return AppTheme.error
        case .idle, .finished:
            return .secondary
        }
    }

    var body: some View {
        HStack(spacing: 7) {
            StatusIndicator(downloadState: displayedDownloadState)

            HStack(spacing: 6) {
                Text(statusText)
                    .lineLimit(1)
                    .transition(.opacity)

                // Shows that a tap opens a menu.
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .offset(y: 0.5)
                    .frame(width: 20, height: 20)
                    .background(Color.secondary.opacity(0.16), in: Circle())
            }
            .foregroundStyle(statusColor)
        }
        .font(.fCaption)
        .contentShape(Rectangle())
        .animation(.easeInOut, value: displayedDownloadStateKey)
        .accessibilityLabel(statusText)
        .onAppear {
            applyDownloadState(energyDataService.downloadState)
        }
        .onChange(of: actualDownloadStateKey) { _, _ in
            applyDownloadState(energyDataService.downloadState)
        }
    }

    private func applyDownloadState(_ downloadState: EnergyDataService.DownloadState) {
        if case .downloading = downloadState {
            if case .failed = displayedDownloadState {
                isRetrying = true
            }
            finishDisplayTask?.cancel()
            startedShowingDownloadAt = Date()
            displayedDownloadState = .downloading
            return
        }

        guard case .downloading = displayedDownloadState else {
            displayedDownloadState = downloadState
            return
        }

        let elapsedDisplayTime = Date().timeIntervalSince(startedShowingDownloadAt ?? Date())
        let remainingDisplayTime = max(minimumDownloadingDisplayDuration - elapsedDisplayTime, 0)

        finishDisplayTask?.cancel()
        finishDisplayTask = Task { @MainActor in
            if remainingDisplayTime > 0 {
                try? await Task.sleep(nanoseconds: UInt64(remainingDisplayTime * 1_000_000_000))
            }

            guard !Task.isCancelled else { return }
            displayedDownloadState = downloadState
            isRetrying = false
            startedShowingDownloadAt = nil
        }
    }
}

private struct StatusIndicator: View {
    let downloadState: EnergyDataService.DownloadState

    var body: some View {
        Group {
            switch downloadState {
            case .downloading:
                ProgressView()
                    .frame(width: 13, height: 13)
                    .scaleEffect(0.7, anchor: .center)
                    .progressViewStyle(CircularProgressViewStyle(tint: .secondary))
            case .failed:
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(AppTheme.error)
            case .idle, .finished:
                PulsingStatusDot()
            }
        }
        .frame(width: PricesLayout.statusIndicatorWidth, height: PricesLayout.statusIndicatorWidth)
        .accessibilityHidden(true)
    }
}

private struct PulsingStatusDot: View {
    private let pulseDuration: TimeInterval = 2.1

    var body: some View {
        TimelineView(.animation) { context in
            let progress = context.date.timeIntervalSinceReferenceDate
                .truncatingRemainder(dividingBy: pulseDuration) / pulseDuration

            ZStack {
                Circle()
                    .fill(AppTheme.success.opacity(0.65 * (1 - progress)))
                    .frame(width: 8 + (12 * progress), height: 8 + (12 * progress))

                Circle()
                    .fill(AppTheme.success)
                    .frame(width: 8, height: 8)
            }
        }
    }
}

struct UpdatedDataView_Previews: PreviewProvider {
    static var previews: some View {
        UpdatedDataView()
            .environmentObject(EnergyDataService())
    }
}
