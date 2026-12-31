//
//  Setting.swift
//  AWattPrice
//
//  Created by Léon Becker on 19.03.25.
//
//

import Foundation
import SwiftData

struct PricingConfiguration: Sendable {
    let fixedPriceAddOn: Double
    let percentagePriceAddOn: Double
    let taxEnabled: Bool
    let orderedAddOns: [PriceAddOnConfiguration]
    let marketArea: MarketArea
}

enum PriceAddOnKind: String, CaseIterable, Codable, Hashable, Sendable {
    case tax
    case fixed
    case percentage
    case monthly
}

struct PriceAddOnConfiguration: Hashable, Sendable {
    let kind: PriceAddOnKind
    let value: Double
}

@Model
public class Setting {
    // General attributes
    var baseFeePrice: Double = 0.0
    var taxEnabled: Bool = true
    var marketAreaKey: String = MarketArea.defaultAreaKey
    var regulatedPriceAddOn: Double = 0.0
    var percentagePriceAddOn: Double = 0.0
    var monthlyFixedCost: Double = 0.0
    var annualConsumptionKWh: Double = 3500.0
    var priceAddOnOrder: String = "tax,fixed,percentage,monthly"
    var onboarded: Bool = false // Splash screens finished
    
    // Notification attributes
    var pushToken: String?
    var priceDropsBelowThreshold: Double = 0
    var priceDropsBelowEnabled: Bool = false
    var priceRisesAboveThreshold: Double = 0
    var priceRisesAboveEnabled: Bool = false
    var dailySummaryEnabled: Bool = false
    
    
    public init() {
        // Empty initializer - property defaults are set above
    }

    var marketArea: MarketArea {
        get { MarketArea.area(for: marketAreaKey) }
        set {
            marketAreaKey = newValue.key
            MarketTimeZone.update(for: marketArea)
        }
    }

    var monthlyFixedCostPrice: Double {
        guard annualConsumptionKWh > 0 else { return 0 }
        return monthlyFixedCost * 12 * 100 / annualConsumptionKWh
    }

    var totalPriceAddOn: Double {
        baseFeePrice + monthlyFixedCostPrice
    }

    /// Whether any add-on that needs Pro is stored, no matter if Pro is active.
    var hasStoredProAddOns: Bool {
        baseFeePrice != 0 || percentagePriceAddOn != 0 || monthlyFixedCost != 0
    }

    var pricingConfiguration: PricingConfiguration {
        pricingConfiguration(hasPro: ProSupporterEntitlementStore.hasPro)
    }

    /// All add-ons except VAT need Pro. Without Pro the stored values are ignored, but never deleted:
    /// if Pro is wrongly reported as inactive, paying users get their add-ons back once it is recognized again.
    func pricingConfiguration(hasPro: Bool) -> PricingConfiguration {
        PricingConfiguration(
            fixedPriceAddOn: hasPro ? totalPriceAddOn : 0,
            percentagePriceAddOn: hasPro ? percentagePriceAddOn : 0,
            taxEnabled: taxEnabled,
            orderedAddOns: hasPro ? orderedPriceAddOns : orderedPriceAddOns.filter { $0.kind == .tax },
            marketArea: marketArea
        )
    }

    var orderedPriceAddOnKinds: [PriceAddOnKind] {
        get {
            let savedOrder = priceAddOnOrder
                .split(separator: ",")
                .compactMap { PriceAddOnKind(rawValue: String($0)) }
            return Self.normalizedPriceAddOnOrder(savedOrder)
        }
        set {
            priceAddOnOrder = Self.normalizedPriceAddOnOrder(newValue)
                .map(\.rawValue)
                .joined(separator: ",")
        }
    }

    var orderedPriceAddOns: [PriceAddOnConfiguration] {
        orderedPriceAddOnKinds.compactMap { kind in
            switch kind {
            case .tax:
                guard taxEnabled else { return nil }
                return PriceAddOnConfiguration(kind: kind, value: 0)
            case .fixed:
                guard baseFeePrice != 0 else { return nil }
                return PriceAddOnConfiguration(kind: kind, value: baseFeePrice)
            case .percentage:
                guard percentagePriceAddOn != 0 else { return nil }
                return PriceAddOnConfiguration(kind: kind, value: percentagePriceAddOn)
            case .monthly:
                guard monthlyFixedCostPrice != 0 else { return nil }
                return PriceAddOnConfiguration(kind: kind, value: monthlyFixedCostPrice)
            }
        }
    }

    static func normalizedPriceAddOnOrder(_ order: [PriceAddOnKind]) -> [PriceAddOnKind] {
        var result: [PriceAddOnKind] = []
        if order.contains(.tax) == false {
            result.append(.tax)
        }
        for kind in order where result.contains(kind) == false {
            result.append(kind)
        }
        for kind in PriceAddOnKind.allCases where result.contains(kind) == false {
            result.append(kind)
        }
        return result
    }
}

extension Setting {
    var activeNotificationRuleCount: Int {
        var count = 0
        if priceDropsBelowEnabled { count += 1 }
        if priceRisesAboveEnabled { count += 1 }
        if dailySummaryEnabled { count += 1 }
        return count
    }
}
