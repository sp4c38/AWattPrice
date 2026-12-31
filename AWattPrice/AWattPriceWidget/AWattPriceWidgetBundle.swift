//
//  AWattPriceWidgetBundle.swift
//  AWattPriceWidget
//
//  Created by Léon Becker on 25.06.23.
//

import WidgetKit
import SwiftUI

@main
struct AWattPriceWidgetBundle: WidgetBundle {
    init() {
        // Loads the settings, so that also cached prices are shown in the market area's time zone.
        _ = WidgetSettingsProvider.shared
    }

    var body: some Widget {
        CurrentPriceWidget()
        PricesWidget()
        PriceBarChartWidget()
        RenewableMixWidget()
        CheapestTimesWidget()
    }
}
