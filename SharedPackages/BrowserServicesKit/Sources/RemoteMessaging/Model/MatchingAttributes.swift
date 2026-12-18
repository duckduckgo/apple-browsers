//
//  MatchingAttributes.swift
//
//  Copyright © 2022 DuckDuckGo. All rights reserved.
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  http://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import Foundation
import Common
import FoundationExtensions

struct LocaleMatchingAttribute: SingleValueMatching {
    var value: [String]? = []
    var fallback: Bool?

    static func localeIdentifierAsJsonFormat(_ localeIdentifier: String) -> String {
        let baseIdentifier = localeIdentifier.components(separatedBy: "@").first ?? localeIdentifier
        return baseIdentifier.replacingOccurrences(of: "_", with: "-")
    }
}

struct OSMatchingAttribute: StringRangeMatching {
    static let defaultMaxValue: String = AppVersion.shared.osVersionMajorMinorPatch

    var min: String = MatchingAttributeDefaults.stringDefaultValue
    var max: String = AppVersion.shared.osVersionMajorMinorPatch
    var value: String = MatchingAttributeDefaults.stringDefaultValue
    var fallback: Bool?
}

struct FormFactorMatchingAttribute: SingleValueMatching {
    var value: [String]? = []
    var fallback: Bool?
}

struct IsInternalUserMatchingAttribute: SingleValueMatching {
    var value: Bool?
    var fallback: Bool?
}

struct AppIdMatchingAttribute: SingleValueMatching {
    var value: String?
    var fallback: Bool?
}

struct AppVersionMatchingAttribute: StringRangeMatching {

    static let defaultMaxValue: String = AppVersion.shared.versionNumber

    var min: String
    var max: String
    var value: String
    var fallback: Bool?

    // Legacy versions of the app require a build number in the version string in order to match correctly.
    // To allow message authors to include a build number for backwards compatibility, while also allowing new clients to use the simpler version
    // string, this initializer trims the build number before storing it.
    init(min: String = MatchingAttributeDefaults.stringDefaultValue,
         max: String  = AppVersion.shared.versionNumber,
         value: String = MatchingAttributeDefaults.stringDefaultValue,
         fallback: Bool?) {
        self.min = min.trimmingBuildNumber
        self.max = max.trimmingBuildNumber
        self.value = value.trimmingBuildNumber
        self.fallback = fallback
    }

}

struct AtbMatchingAttribute: SingleValueMatching {
    var value: String?
    var fallback: Bool?
}

struct AppAtbMatchingAttribute: SingleValueMatching {
    var value: String?
    var fallback: Bool?
}

struct SearchAtbMatchingAttribute: SingleValueMatching {
    var value: String?
    var fallback: Bool?
}

struct ExpVariantMatchingAttribute: SingleValueMatching {
    var value: String?
    var fallback: Bool?
}

struct EmailEnabledMatchingAttribute: SingleValueMatching {
    var value: Bool?
    var fallback: Bool?
}

struct WidgetAddedMatchingAttribute: SingleValueMatching {
    var value: Bool?
    var fallback: Bool?
}

struct BookmarksMatchingAttribute: NumericRangeMatching {
    var min: Int = MatchingAttributeDefaults.intDefaultValue
    var max: Int = MatchingAttributeDefaults.intDefaultMaxValue
    var value: Int = MatchingAttributeDefaults.intDefaultValue
    var fallback: Bool?
}

struct FavoritesMatchingAttribute: NumericRangeMatching {
    var min: Int = MatchingAttributeDefaults.intDefaultValue
    var max: Int = MatchingAttributeDefaults.intDefaultMaxValue
    var value: Int = MatchingAttributeDefaults.intDefaultValue
    var fallback: Bool?
}

struct AppThemeMatchingAttribute: SingleValueMatching {
    var value: String?
    var fallback: Bool?
}

struct DaysSinceInstalledMatchingAttribute: NumericRangeMatching {
    var min: Int = MatchingAttributeDefaults.intDefaultValue
    var max: Int = MatchingAttributeDefaults.intDefaultMaxValue
    var value: Int = MatchingAttributeDefaults.intDefaultValue
    var fallback: Bool?
}

struct DaysSinceNetPEnabledMatchingAttribute: NumericRangeMatching {
    var min: Int = MatchingAttributeDefaults.intDefaultValue
    var max: Int = MatchingAttributeDefaults.intDefaultMaxValue
    var value: Int = MatchingAttributeDefaults.intDefaultValue
    var fallback: Bool?
}

struct IsSubscriptionEligibleUserMatchingAttribute: SingleValueMatching {
    var value: Bool?
    var fallback: Bool?
}

struct IsDuckDuckGoSubscriberUserMatchingAttribute: SingleValueMatching {
    var value: Bool?
    var fallback: Bool?
}

struct SubscriptionDaysSinceSubscribedMatchingAttribute: NumericRangeMatching {
    var min: Int = MatchingAttributeDefaults.intDefaultValue
    var max: Int = MatchingAttributeDefaults.intDefaultMaxValue
    var value: Int = MatchingAttributeDefaults.intDefaultValue
    var fallback: Bool?
}

struct SubscriptionDaysUntilExpiryMatchingAttribute: NumericRangeMatching {
    var min: Int = MatchingAttributeDefaults.intDefaultValue
    var max: Int = MatchingAttributeDefaults.intDefaultMaxValue
    var value: Int = MatchingAttributeDefaults.intDefaultValue
    var fallback: Bool?
}

struct SubscriptionPurchasePlatformMatchingAttribute: SingleValueMatching {
    var value: [String]? = []
    var fallback: Bool?
}

struct SubscriptionStatusMatchingAttribute: SingleValueMatching {
    var value: [String]? = []
    var fallback: Bool?
}

struct SubscriptionTierMatchingAttribute: SingleValueMatching {
    var value: [String]? = []
    var fallback: Bool?
}

struct SubscriptionFreeTrialActiveMatchingAttribute: SingleValueMatching {
    var value: Bool?
    var fallback: Bool?
}

struct InteractedWithMessageMatchingAttribute: SingleValueMatching {
    var value: [String]? = []
    var fallback: Bool?
}

struct InteractedWithDeprecatedMacRemoteMessageMatchingAttribute: SingleValueMatching {
    var value: [String]? = []
    var fallback: Bool?
}

struct IsInstalledMacAppStoreMatchingAttribute: SingleValueMatching {
    var value: Bool?
    var fallback: Bool?
}

struct OSUpgradeCapabilityMatchingAttribute: SingleValueMatching {
    var value: Bool?
    var fallback: Bool?
}

struct PinnedTabsMatchingAttribute: NumericRangeMatching {
    var min: Int = MatchingAttributeDefaults.intDefaultValue
    var max: Int = MatchingAttributeDefaults.intDefaultMaxValue
    var value: Int = MatchingAttributeDefaults.intDefaultValue
    var fallback: Bool?
}

struct CustomHomePageMatchingAttribute: SingleValueMatching {
    var value: Bool?
    var fallback: Bool?
}

struct DuckPlayerOnboardedMatchingAttribute: SingleValueMatching {
    var value: Bool?
    var fallback: Bool?
}

struct DuckPlayerEnabledMatchingAttribute: SingleValueMatching {
    var value: Bool?
    var fallback: Bool?
}

struct FreemiumPIRCurrentUserMatchingAttribute: SingleValueMatching {
    var value: Bool?
    var fallback: Bool?
}

struct FreemiumPIREligibleMatchingAttribute: SingleValueMatching {
    var value: Bool?
    var fallback: Bool?
}

struct FreemiumPIRDidActivateMatchingAttribute: SingleValueMatching {
    var value: Bool?
    var fallback: Bool?
}

struct FreemiumPIRFirstScanResultMatchingAttribute: SingleValueMatching {
    var value: String?
    var fallback: Bool?
}

struct PIRCurrentUserMatchingAttribute: SingleValueMatching {
    var value: Bool?
    var fallback: Bool?
}

struct MessageShownMatchingAttribute: SingleValueMatching {
    var value: [String]? = []
    var fallback: Bool?
}

struct AllFeatureFlagsEnabledMatchingAttribute: ArrayContainsAllMatching {
    var value: [String]? = []
    var fallback: Bool?
}

struct SyncEnabledMatchingAttribute: SingleValueMatching {
    var value: Bool?
    var fallback: Bool?
}

struct NTPAfterIdleStateMatchingAttribute: SingleValueMatching {
    var value: [String]? = []
    var fallback: Bool?
}

struct WinBackOfferUrgencyMatchingAttribute: SingleValueMatching {
    var value: Bool?
    var fallback: Bool?
}

/// Matches the `isReturningUser` RMF attribute: the app was installed on this device before.
struct IsReturningUserMatchingAttribute: SingleValueMatching {
    var value: Bool?
    var fallback: Bool?
}

/// Matches the `isDuckAiEnabled` RMF attribute: the user has Duck.ai turned on.
struct IsDuckAIEnabledMatchingAttribute: SingleValueMatching {
    var value: Bool?
    var fallback: Bool?
}

/// Matches the `triedDuckAiDuringOnboarding` RMF attribute: the user tried a Duck.ai chat during onboarding.
struct TriedDuckAIDuringOnboardingMatchingAttribute: SingleValueMatching {
    var value: Bool?
    var fallback: Bool?
}

/// Matches the `isDuckAiBoostActive` RMF attribute: the device has a Duck.ai boost that hasn't expired.
struct IsDuckAIBoostActiveMatchingAttribute: SingleValueMatching {
    var value: Bool?
    var fallback: Bool?
}

/// Matches the `isWebExtensionsInstalled` RMF attribute: the user installed at least one web extension.
/// Extensions bundled with the app don't count.
struct IsWebExtensionsInstalledMatchingAttribute: SingleValueMatching {
    var value: Bool?
    var fallback: Bool?
}

extension IsWebExtensionsInstalledMatchingAttribute {
    /// An absent, null or non-Boolean `value` is treated as `false`.
    init(jsonMatchingAttribute: AnyDecodable) {
        let json = jsonMatchingAttribute.value as? [String: Any]
        let value = json?[RuleAttributes.value] as? Bool
        let fallback = json?[RuleAttributes.fallback] as? Bool
        self.init(value: value ?? false, fallback: fallback)
    }
}

struct DaysSinceDuckAIUsedMatchingAttribute: NumericRangeMatching {
    var min: Int = MatchingAttributeDefaults.intDefaultValue
    var max: Int = MatchingAttributeDefaults.intDefaultMaxValue
    var value: Int = MatchingAttributeDefaults.intDefaultValue
    var fallback: Bool?
}

struct UnknownMatchingAttribute: MatchingAttribute, Equatable {
    var fallback: Bool?

    init(jsonMatchingAttribute: AnyDecodable) {
        guard let jsonMatchingAttribute = jsonMatchingAttribute.value as? [String: Any] else { return }

        if let fallback = jsonMatchingAttribute[RuleAttributes.fallback] as? Bool {
            self.fallback = fallback
        }
    }

    init(fallback: Bool?) {
        self.fallback = fallback
    }
}

// MARK: -

struct BooleanMatchingAttribute: Equatable {
    var value: Bool

    init(_ value: Bool) {
        self.value = value
    }

    func matches(value: Bool) -> EvaluationResult {
        return EvaluationResultModel.result(value: self.value == value)
    }
}

struct IntMatchingAttribute: Equatable {
    var value: Int

    init(_ value: Int) {
        self.value = value
    }

    func matches(value: Int) -> EvaluationResult {
        return EvaluationResultModel.result(value: self.value == value)
    }
}

struct RangeIntMatchingAttribute: Equatable {
    var min: Int
    var max: Int

    func matches(value: Int) -> EvaluationResult {
        return EvaluationResultModel.result(value: (value >= self.min) && (value <= self.max))
    }
}

struct StringMatchingAttribute: Equatable {
    var value: String

    init(_ value: String) {
        self.value = value.lowercased()
    }

    func matches(value: String) -> EvaluationResult {
        return EvaluationResultModel.result(value: self.value == value.lowercased())
    }
}

struct StringArrayMatchingAttribute: Equatable {
    var values: [String]

    init(_ values: [String]?) {
        self.values = (values ?? []).map { $0.lowercased() }
    }

    func matches(value: String) -> EvaluationResult {
        return EvaluationResultModel.result(value: values.contains(value.lowercased()))
    }
}

struct StringArrayContainsAllMatchingAttribute: Equatable {
    var requiredValues: [String]

    init(_ requiredValues: [String]?) {
        self.requiredValues = (requiredValues ?? []).map { $0.lowercased() }
    }

    func matches(value: [String]) -> EvaluationResult {
        let providedValues = value.map { $0.lowercased() }

        let containsAllRequired = requiredValues.allSatisfy { requiredValue in
            providedValues.contains(requiredValue)
        }

        return EvaluationResultModel.result(value: containsAllRequired)
    }
}

struct RangeStringNumericMatchingAttribute: Equatable {
    var min: String
    var max: String

    func matches(value: String) -> EvaluationResult {
        if !value.matches(pattern: "[0-9]+(\\.[0-9]+)*") {
            return .fail
        }

        let paddedMin = padWithZeros(version: min, toMatch: value)
        let paddedMax = padWithZeros(version: max, toMatch: value)
        let paddedValue = padWithZeros(version: value, toMatch: max)

        if paddedMin.compare(paddedValue, options: .numeric) == .orderedDescending { return .fail }
        if paddedMax.compare(paddedValue, options: .numeric) == .orderedAscending { return .fail }

        return .match
    }

    private func padWithZeros(version: String, toMatch: String) -> String {
        let versionComponents = version.split(separator: ".").map(String.init)
        let matchComponents = toMatch.split(separator: ".").map(String.init)

        if versionComponents.count >= matchComponents.count {
            return version
        }

        return version + String(repeating: ".0", count: matchComponents.count - versionComponents.count)
    }
}

private extension String {

    var trimmingBuildNumber: String {
        let components = self.split(separator: ".")

        if components.count == 4 {
            return components.dropLast().joined(separator: ".")
        } else {
            return self
        }
    }

}
