//
//  SettingsPageView.swift
//  AwattarApp
//
//  Created by Léon Becker on 11.09.20.
//

import SwiftUI

private extension Double {
    var settingsCentText: String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return (formatter.string(from: NSNumber(value: self)) ?? "0.00") + " ct/kWh"
    }
}

private enum SettingsPageStyle {
    static let priceIconTint = Color.blue
    static let widgetsIconTint = Color.indigo
    static let proIconTint = Color.green
    static let helpIconTint = Color.teal
    static let otherIconTint = Color.secondary
}

private struct SettingsCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        AppCard(cornerRadius: 20, padding: 18, spacing: 16) {
            content
        }
    }
}

private struct SettingsDestinationRow<Destination: View>: View {
    let title: String
    let subtitle: String?
    let systemImage: String
    let tint: Color
    @ViewBuilder let destination: Destination

    var body: some View {
        NavigationLink(destination: destination) {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 40, height: 40)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.primary)

                    if let subtitle {
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct SettingsActionRow: View {
    let title: String
    let subtitle: String?
    let systemImage: String
    let tint: Color
    let action: (() -> Void)?

    var body: some View {
        if let action {
            Button(action: action) {
                rowContent(showsChevron: true)
            }
            .buttonStyle(.plain)
        } else {
            rowContent(showsChevron: false)
        }
    }

    @ViewBuilder
    private func rowContent(showsChevron: Bool) -> some View {
        HStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 40, height: 40)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)

                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
            }

            Spacer()

            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .contentShape(Rectangle())
    }
}

private struct SettingsAppVersionView: View {
    var body: some View {
        HStack(spacing: 14) {
            AppIconImage()
                .frame(width: 54, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text("AWattPrice")
                    .font(.headline)

                if let currentBuild = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                    Text("\("Version".localized()) \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as! String) (\(currentBuild))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()
        }
    }
}

private struct SettingsLegalLinksView: View {
    var body: some View {
        HStack(spacing: 12) {
            Button("Terms of Use".localized()) {
                openAgreementLink((
                    "https://www.awattprice.com/terms_of_use/?lang=de",
                    "https://www.awattprice.com/terms_of_use/?lang=en"
                ))
            }

            Text("·")
                .foregroundStyle(.tertiary)

            Button("Privacy Policy".localized()) {
                openAgreementLink((
                    "https://www.awattprice.com/privacy_policy/?lang=de",
                    "https://www.awattprice.com/privacy_policy/?lang=en"
                ))
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SettingsMadeWithLoveView: View {
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: "heart")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            
            Text("Made with love in Dresden for a sustainable future.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct VATSettingRow: View {
    @EnvironmentObject private var settingsManager: SettingsManager
    @EnvironmentObject private var notificationService: NotificationService
    @EnvironmentObject private var energyDataService: EnergyDataService

    @State private var isSaving = false
    @State private var uploadFailed = false

    static func isAvailable(for setting: Setting) -> Bool {
        setting.marketArea.vatPercentText != nil
    }

    private var taxEnabledBinding: Binding<Bool> {
        Binding(
            get: { settingsManager.setting.taxEnabled },
            set: { isEnabled in
                Task { await setTaxEnabled(isEnabled) }
            }
        )
    }

    private var subtitle: String {
        let setting = settingsManager.setting
        guard setting.taxEnabled, let vatPercentText = setting.marketArea.vatPercentText else {
            return "Prices are shown without VAT.".localized()
        }
        return String(format: "Prices include %@ VAT.".localized(), vatPercentText)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                Image(systemName: "percent")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.orange)
                    .frame(width: 40, height: 40)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    Text("VAT".localized())
                        .font(.headline)
                        .foregroundStyle(.primary)

                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }

                Spacer()

                if isSaving {
                    ProgressView()
                        .scaleEffect(0.85)
                } else {
                    Toggle("VAT".localized(), isOn: taxEnabledBinding)
                        .labelsHidden()
                        .tint(.orange)
                }
            }

            if uploadFailed {
                Text("VAT setting could not be saved to the server. Your previous setting was restored.".localized())
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(AppTheme.error)
            }
        }
    }

    @MainActor
    private func setTaxEnabled(_ isEnabled: Bool) async {
        let setting = settingsManager.setting
        guard isSaving == false, setting.taxEnabled != isEnabled else { return }

        uploadFailed = false
        let previousValue = setting.taxEnabled
        setting.taxEnabled = isEnabled

        // Notifications are computed on the server, so it needs the new setting too.
        if notificationService.wantToReceiveAnyNotification(setting: setting) {
            isSaving = true
            defer { isSaving = false }

            do {
                _ = try await notificationService.changeNotificationConfiguration(
                    NotificationConfiguration.create(nil, setting),
                    setting
                )
            } catch {
                print("Failed to update notification configuration: \(error)")
                setting.taxEnabled = previousValue
                uploadFailed = true
                return
            }
        }

        settingsManager.saveChanges()
        energyDataService.energyData?.computeValues(with: setting.pricingConfiguration)
    }
}

struct SettingsPageView: View {
    @EnvironmentObject private var proSupporterStore: ProSupporterStore
    @EnvironmentObject private var settingsManager: SettingsManager

    let onPresentProPaywall: () -> Void

    init(onPresentProPaywall: @escaping () -> Void = {}) {
        self.onPresentProPaywall = onPresentProPaywall
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Electricity Price".localized())
                        .font(.system(.title3, design: .rounded).weight(.bold))

                    SettingsCard {
                        VStack(alignment: .leading, spacing: 14) {
                            RegionView()

                            Divider()

                            if proSupporterStore.hasPro == false, VATSettingRow.isAvailable(for: settingsManager.setting) {
                                // Pro users toggle VAT in Price Add-ons, where it can be reordered.
                                VATSettingRow()

                                Divider()
                            }

                            if proSupporterStore.hasPro {
                                SettingsDestinationRow(
                                    title: "Price Add-ons".localized(),
                                    subtitle: nil,
                                    systemImage: "sum",
                                    tint: SettingsPageStyle.priceIconTint
                                ) {
                                    PriceAddOnsView()
                                }
                            } else {
                                SettingsActionRow(
                                    title: "Price Add-ons".localized(),
                                    subtitle: "Pro lets you include provider fees in displayed prices.".localized(),
                                    systemImage: "sum",
                                    tint: SettingsPageStyle.priceIconTint,
                                    action: onPresentProPaywall
                                )
                            }
                        }
                    }

                    Text("Extras & Help".localized())
                        .font(.system(.title3, design: .rounded).weight(.bold))

                    SettingsCard {
                        VStack(spacing: 16) {
                            SettingsActionRow(
                                title: "Widgets".localized(),
                                subtitle: "Add our widgets to your Home Screen for quick price updates.".localized(),
                                systemImage: "square.grid.2x2.fill",
                                tint: SettingsPageStyle.widgetsIconTint,
                                action: proSupporterStore.hasPro ? nil : onPresentProPaywall
                            )

                            Divider()

                            SettingsActionRow(
                                title: "AWattPrice Pro Supporter".localized(),
                                subtitle: proSupporterStore.hasPro
                                    ? "Unlocked".localized()
                                    : "Unlock pro features and support the app.".localized(),
                                systemImage: "heart.fill",
                                tint: SettingsPageStyle.proIconTint,
                                action: onPresentProPaywall
                            )

                            Divider()

                            SettingsDestinationRow(
                                title: "Help & Suggestions".localized(),
                                subtitle: nil,
                                systemImage: "questionmark.bubble.fill",
                                tint: SettingsPageStyle.helpIconTint
                            ) {
                                HelpAndSuggestionView()
                            }

                            Divider()

                            SettingsDestinationRow(
                                title: "Other settings".localized(),
                                subtitle: nil,
                                systemImage: "slider.horizontal.3",
                                tint: SettingsPageStyle.otherIconTint
                            ) {
                                OtherSettingsView()
                            }
                        }
                    }

                    SettingsCard {
                        VStack(alignment: .leading, spacing: 14) {
                            SettingsAppVersionView()

                            Text("splashScreen.start.notAffiliatedNote")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            
                            Divider()
                            
                            SettingsLegalLinksView()
                            
                            SettingsMadeWithLoveView()
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 28)
            }
            .appScreenBackground()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.large)
        }
    }
}

private struct OtherSettingsView: View {
    @AppStorage("enlargeHourlyPricesOnInteraction") private var enlargeHourlyPricesOnInteraction = false

    var body: some View {
        ScrollView {
            SettingsCard {
                VStack(alignment: .leading, spacing: 5) {
                    Toggle("Enlarge hourly prices".localized(), isOn: $enlargeHourlyPricesOnInteraction)
                        .tint(AppTheme.accent)
                        .font(.subheadline.weight(.medium))

                    Text("In the 60-minute view, pressing an hourly price enlarges it instead of showing the four 15-minute prices.".localized())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
        }
        .appScreenBackground()
        .navigationTitle("Other settings".localized())
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    SettingsPageView()
        .environmentObject(SettingsManager.shared)
        .environmentObject(NotificationService())
        .environmentObject(EnergyDataService())
        .environmentObject(ProSupporterStore())
}
