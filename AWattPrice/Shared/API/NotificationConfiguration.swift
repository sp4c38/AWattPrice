//
//  NotificationConfiguration.swift
//  AWattPrice
//
//  Created by Léon Becker on 15.08.21.
//

import Foundation

struct GeneralNotificationConfiguration: Encodable {
    var marketArea: MarketArea
    var tax: Bool
    var baseFee: Double
    var percentageAddOn: Double
    var fixedAddOn: Double
    var monthlyFixedCostAddOn: Double
    var addOnOrder: [PriceAddOnKind]
    
    enum CodingKeys: String, CodingKey {
        case area, tax
        case baseFee = "base_fee"
        case percentageAddOn = "percentage_add_on"
        case fixedAddOn = "fixed_add_on"
        case monthlyFixedCostAddOn = "monthly_fixed_cost_add_on"
        case addOnOrder = "add_on_order"
    }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(marketArea.key, forKey: .area)
        try container.encode(tax, forKey: .tax)
        try container.encode(baseFee, forKey: .baseFee)
        try container.encode(percentageAddOn, forKey: .percentageAddOn)
        try container.encode(fixedAddOn, forKey: .fixedAddOn)
        try container.encode(monthlyFixedCostAddOn, forKey: .monthlyFixedCostAddOn)
        try container.encode(addOnOrder.map(\.rawValue), forKey: .addOnOrder)
    }
}

extension GeneralNotificationConfiguration {
    /// Sends add-ons that need Pro as 0 if Pro isn't active, see `Setting.pricingConfiguration(hasPro:)`.
    init(setting: Setting, hasPro: Bool = ProSupporterEntitlementStore.hasPro) {
        self.init(
            marketArea: setting.marketArea,
            tax: setting.taxEnabled,
            baseFee: hasPro ? setting.totalPriceAddOn : 0,
            percentageAddOn: hasPro ? setting.percentagePriceAddOn : 0,
            fixedAddOn: hasPro ? setting.baseFeePrice : 0,
            monthlyFixedCostAddOn: hasPro ? setting.monthlyFixedCostPrice : 0,
            addOnOrder: setting.orderedPriceAddOnKinds
        )
    }
}

struct PriceBelowNotificationNotificationConfiguration: Encodable {
    var active: Bool
    var threshold: Double?
    
    enum CodingKeys: String, CodingKey {
        case active
        case threshold
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(active, forKey: .active)
        if let threshold {
            try container.encode(threshold, forKey: .threshold)
        } else {
            try container.encodeNil(forKey: .threshold)
        }
    }
}

struct PriceAboveNotificationConfiguration: Encodable {
    var active: Bool
    var threshold: Double?

    enum CodingKeys: String, CodingKey {
        case active
        case threshold
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(active, forKey: .active)
        if let threshold {
            try container.encode(threshold, forKey: .threshold)
        } else {
            try container.encodeNil(forKey: .threshold)
        }
    }
}

struct DailySummaryNotificationConfiguration: Encodable {
    var active: Bool
}

struct NotificationRulesConfiguration: Encodable {
    var priceBelow: PriceBelowNotificationNotificationConfiguration
    var priceAbove: PriceAboveNotificationConfiguration
    var dailySummary: DailySummaryNotificationConfiguration

    enum CodingKeys: String, CodingKey {
        case priceBelow = "price_below"
        case priceAbove = "price_above"
        case dailySummary = "daily_summary"
    }
}

struct NotificationConfiguration: Encodable {
    var token: String?
    var general: GeneralNotificationConfiguration
    var rules: NotificationRulesConfiguration
    
    /// Without Pro all notifications are sent as disabled, while the user's choices stay stored in `Setting`.
    static func create(
        _ token: String?,
        _ setting: Setting,
        hasPro: Bool = ProSupporterEntitlementStore.hasPro
    ) -> NotificationConfiguration {
        let general = GeneralNotificationConfiguration(setting: setting, hasPro: hasPro)
        let priceBelowNotification = PriceBelowNotificationNotificationConfiguration(
            active: hasPro && setting.priceDropsBelowEnabled,
            threshold: hasPro && setting.priceDropsBelowEnabled ? setting.priceDropsBelowThreshold : nil
        )
        let priceAboveNotification = PriceAboveNotificationConfiguration(
            active: hasPro && setting.priceRisesAboveEnabled,
            threshold: hasPro && setting.priceRisesAboveEnabled ? setting.priceRisesAboveThreshold : nil
        )
        let dailySummaryNotification = DailySummaryNotificationConfiguration(active: hasPro && setting.dailySummaryEnabled)
        let rules = NotificationRulesConfiguration(
            priceBelow: priceBelowNotification,
            priceAbove: priceAboveNotification,
            dailySummary: dailySummaryNotification
        )
        
        return NotificationConfiguration(token: token, general: general, rules: rules)
    }
}

struct NotificationExampleRequest: Encodable {
    var force: Bool
    var token: String?
    var general: GeneralNotificationConfiguration
    var rules: NotificationRulesConfiguration

    init(force: Bool, configuration: NotificationConfiguration) {
        self.force = force
        self.token = configuration.token
        self.general = configuration.general
        self.rules = configuration.rules
    }
}

enum NotificationRuleType: String {
    case priceBelow = "price_below"
    case priceAbove = "price_above"
    case dailySummary = "daily_summary"
}

struct NotificationExampleResponse: Decodable {
    let wouldSend: Bool
    let titleLocKey: String?
    let bodyLocKey: String?
    let locArgs: [String]

    init(wouldSend: Bool, titleLocKey: String?, bodyLocKey: String?, locArgs: [String]) {
        self.wouldSend = wouldSend
        self.titleLocKey = titleLocKey
        self.bodyLocKey = bodyLocKey
        self.locArgs = locArgs
    }

    enum CodingKeys: String, CodingKey {
        case wouldSend = "would_send"
        case titleLocKey = "title_loc_key"
        case bodyLocKey = "body_loc_key"
        case locArgs = "loc_args"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        wouldSend = try values.decode(Bool.self, forKey: .wouldSend)
        titleLocKey = try values.decodeIfPresent(String.self, forKey: .titleLocKey)
        bodyLocKey = try values.decodeIfPresent(String.self, forKey: .bodyLocKey)
        locArgs = try values.decodeIfPresent([String].self, forKey: .locArgs) ?? []
    }
}
