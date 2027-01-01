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
    static let notificationsIconTint = Color.red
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

            Text("·")
                .foregroundStyle(.tertiary)

            NavigationLink("Sources".localized()) {
                DataSourcesView()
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

struct SettingsPageView: View {
    @EnvironmentObject private var proSupporterStore: ProSupporterStore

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

                            SettingsDestinationRow(
                                title: "Price Add-ons".localized(),
                                subtitle: nil,
                                systemImage: "sum",
                                tint: SettingsPageStyle.priceIconTint
                            ) {
                                PriceAddOnsView(onPresentProPaywall: onPresentProPaywall)
                            }

                            Divider()

                            SettingsDestinationRow(
                                title: "Notifications".localized(),
                                subtitle: nil,
                                systemImage: "bell.badge.fill",
                                tint: SettingsPageStyle.notificationsIconTint
                            ) {
                                notifications
                            }

                            Divider()

                            SettingsActionRow(
                                title: "Widgets".localized(),
                                subtitle: "Quick price updates on your Home Screen".localized(),
                                systemImage: "square.grid.2x2.fill",
                                tint: SettingsPageStyle.widgetsIconTint,
                                action: proSupporterStore.hasPro ? nil : onPresentProPaywall
                            )
                        }
                    }

                    Text("Extras & Help".localized())
                        .font(.system(.title3, design: .rounded).weight(.bold))

                    SettingsCard {
                        VStack(spacing: 16) {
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

    @ViewBuilder
    private var notifications: some View {
        if proSupporterStore.hasPro {
            NotificationSettingView()
        } else {
            ProLockedFeatureView(
                title: "Notifications",
                subtitle: "Set price alerts for tomorrow’s cheap and expensive hours, plus a daily summary when new prices arrive.",
                systemImage: "bell.badge",
                tint: .teal,
                actionTitle: "Unlock Pro".localized(),
                action: onPresentProPaywall
            )
        }
    }
}

/// Names where the data comes from. For the data of the forecast, the CC BY 4.0 licence requires this,
/// a link to the licence and a note that the data was changed.
private struct DataSourcesView: View {
    private struct Source: Identifiable {
        let name: String
        let content: String
        let url: String

        var id: String { name }
    }

    private let sources = [
        Source(
            name: "ENTSO-E Transparency Platform",
            content: "Electricity prices and electricity mix".localized(),
            url: "https://transparency.entsoe.eu"
        ),
        Source(
            name: "Bundesnetzagentur | SMARD.de",
            content: "Past generation and demand to train the AI forecast (CC BY 4.0)".localized(),
            url: "https://www.smard.de"
        ),
        Source(
            name: "Weather data by Open-Meteo.com",
            content: "Weather forecasts of the European weather centre ECMWF for the AI forecast (CC BY 4.0)".localized(),
            url: "https://open-meteo.com"
        ),
        Source(
            name: "Creative Commons BY 4.0",
            content: "Licence of the generation, demand and weather data. We have changed the data for the AI forecast.".localized(),
            url: "https://creativecommons.org/licenses/by/4.0/"
        ),
    ]

    var body: some View {
        ScrollView {
            SettingsCard {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(sources) { source in
                        if source.id != sources.first?.id {
                            Divider()
                        }
                        row(for: source)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
        }
        .appScreenBackground()
        .navigationTitle("Sources".localized())
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func row(for source: Source) -> some View {
        if let url = URL(string: source.url) {
            Link(destination: url) {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(source.name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)

                        Text(source.content)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }

                    Spacer()

                    Image(systemName: "arrow.up.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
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
