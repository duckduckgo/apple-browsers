//
//  TabTerminationErrorPage.swift
//  DuckDuckGo
//
//  Copyright © 2026 DuckDuckGo. All rights reserved.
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
import PixelKit
import PrivacyConfig
import UIKit
import WebKit
import FeatureFlags_iOS

protocol TabTerminationErrorPageInstrumenting {
    func errorPageShown(reducedReload: Bool,
                        blankFrameOptimizations: BlankFrameOptimizationsCohort,
                        lastReload: TerminationReloadMonitor.LastReload)
    func reloadSelected(reducedReload: Bool)
    func reloadWithoutProtectionsSelected()
    func sendFeedbackSelected()
}

final class DefaultTabTerminationErrorPageInstrumentation: TabTerminationErrorPageInstrumenting {

    private let pixelFiring: (any PixelFiring)?

    init(pixelFiring: (any PixelFiring)? = PixelKit.shared) {
        self.pixelFiring = pixelFiring
    }

    func errorPageShown(reducedReload: Bool,
                        blankFrameOptimizations: BlankFrameOptimizationsCohort,
                        lastReload: TerminationReloadMonitor.LastReload) {
        let pixel = TabTerminationErrorPagePixel.shown(reducedReload: reducedReload,
                                                       blankFrameOptimizations: blankFrameOptimizations,
                                                       lastReload: lastReload)
        pixelFiring?.fire(pixel, frequency: .dailyAndCount)
    }

    func reloadSelected(reducedReload: Bool) {
        pixelFiring?.fire(TabTerminationErrorPagePixel.reload(reducedReload: reducedReload), frequency: .dailyAndCount)
    }

    func reloadWithoutProtectionsSelected() {
        pixelFiring?.fire(TabTerminationErrorPagePixel.reloadWithoutProtections, frequency: .dailyAndCount)
    }

    func sendFeedbackSelected() {
        pixelFiring?.fire(TabTerminationErrorPagePixel.sendFeedback, frequency: .dailyAndCount)
    }
}

enum TabTerminationErrorPagePixel: PixelKit.Event {
    /// This pixel signature is non-standard and not aligned to the current PixelKit defaults. This policy freezes the signature to a legacy, and incorrect, suffix ordering.
    var platformSuffixPolicy: PixelKitPlatformSuffixPolicy { .legacyBeforeFrequencySuffix }

    case shown(reducedReload: Bool, blankFrameOptimizations: BlankFrameOptimizationsCohort, lastReload: TerminationReloadMonitor.LastReload)
    case reload(reducedReload: Bool)
    case reloadWithoutProtections
    case sendFeedback

    var name: String {
        switch self {
        case .shown:
            return "tab-termination_error-page_shown"
        case .reload:
            return "tab-termination_error-page_reload"
        case .reloadWithoutProtections:
            return "tab-termination_error-page_reload-without-protections"
        case .sendFeedback:
            return "tab-termination_error-page_send-feedback"
        }
    }

    var parameters: [String: String]? {
        switch self {
        case .shown(let reducedReload, let blankFrameOptimizations, let lastReload):
            return ["reduced_reload": String(reducedReload),
                    "blank_frame_optimizations": blankFrameOptimizations.rawValue,
                    "mode": lastReload.rawValue]
        case .reload(let reducedReload):
            return ["reduced_reload": String(reducedReload)]
        case .reloadWithoutProtections, .sendFeedback:
            return nil
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { nil }

    var namePrefix: PixelKitNamePrefix { .none }
}

/// The device's cohort in the `blankFrameOptimizations` experiment, sent with the tab termination pixels so their data
/// can be split by it. Includes a local override and the internal users' default cohort; reading it never enrolls.
enum BlankFrameOptimizationsCohort: String {
    case control
    case treatment
    case notEnrolled = "none"

    init(featureFlagger: FeatureFlagger) {
        let cohort = featureFlagger.assignedCohort(for: FeatureFlag.blankFrameOptimizations, allowOverride: true)
        let rawValue = (cohort as? FeatureFlag.BlankFrameOptimizationsCohort)?.rawValue
        self = rawValue.flatMap(Self.init(rawValue:)) ?? .notEnrolled
    }
}

protocol TabTerminationErrorPageSettingsProviding {
    var terminationCount: Int { get }
    var timeWindow: TimeInterval { get }
    var supportedFormFactors: Set<TabTerminationErrorPageSettings.FormFactor> { get }
}

struct TabTerminationErrorPageSettings: TabTerminationErrorPageSettingsProviding {

    enum FormFactor: String, CaseIterable {
        case phone
        case tablet
    }

    private enum Constants {
        static let defaultTerminationCount = 3
        static let defaultTimeWindow: TimeInterval = 60
        static let terminationCountKey = "terminationCount"
        static let supportedFormFactorsKey = "supportedFormFactors"
        static let timeWindowSecondsKey = "timeWindowSeconds"
    }

    private let privacyConfigurationManager: PrivacyConfigurationManaging

    init(privacyConfigurationManager: PrivacyConfigurationManaging) {
        self.privacyConfigurationManager = privacyConfigurationManager
    }

    var terminationCount: Int {
        guard let number = number(forKey: Constants.terminationCountKey),
              number.doubleValue.rounded() == number.doubleValue,
              number.intValue > 0 else {
            return Constants.defaultTerminationCount
        }
        return number.intValue
    }

    var timeWindow: TimeInterval {
        guard let number = number(forKey: Constants.timeWindowSecondsKey),
              number.doubleValue > 0 else {
            return Constants.defaultTimeWindow
        }
        return number.doubleValue
    }

    var supportedFormFactors: Set<FormFactor> {
        guard let values = value(forKey: Constants.supportedFormFactorsKey) as? [String] else {
            return Set(FormFactor.allCases)
        }
        return Set(values.compactMap(FormFactor.init(rawValue:)))
    }

    private func number(forKey key: String) -> NSNumber? {
        guard let value = value(forKey: key),
              !(value is Bool) else {
            return nil
        }
        return value as? NSNumber
    }

    private func value(forKey key: String) -> Any? {
        guard let json = privacyConfigurationManager.privacyConfig.settings(for: iOSBrowserConfigSubfeature.tabTerminationErrorPage),
              let data = json.data(using: .utf8),
              let dictionary = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let value = dictionary[key] else {
            return nil
        }
        return value
    }
}

/// What to do with the current tab after its web content process terminated, and the tab's terminations in the
/// time window, including this one.
struct TabTerminationRecovery: Equatable {
    let action: TabTerminationRecoveryAction
    let terminationCount: Int
}

/// What to do with the current tab after its web content process terminated.
enum TabTerminationRecoveryAction: Equatable {
    /// Reload as usual.
    case reload
    /// Reload with only essential user scripts in subframes.
    case reducedReload
    /// Show the tab termination error page instead of reloading.
    case errorPage
}

@MainActor
protocol TabTerminationErrorPageDetecting {
    /// Records a termination of the tab and decides how to recover from it.
    func recordTermination(forTabID tabID: String) -> TabTerminationRecovery
    func removeHistory(forTabID tabID: String)
}

/// Counts web content terminations per tab within the time window. The error page shows at `terminationCount`.
/// When `isReducedReloadEnabled` returns true, the termination that reaches `terminationCount` first gets one reduced
/// reload, and the next one shows the error page. Once the window empties, the tab can get a reduced reload again.
@MainActor
final class TabTerminationErrorPageDetector: TabTerminationErrorPageDetecting {

    private let settings: any TabTerminationErrorPageSettingsProviding
    private let formFactor: TabTerminationErrorPageSettings.FormFactor
    private let date: () -> Date
    private let isReducedReloadEnabled: () -> Bool
    private var terminationDatesByTabID: [String: [Date]] = [:]
    private var reducedReloadTabIDs: Set<String> = []

    convenience init(privacyConfigurationManager: PrivacyConfigurationManaging,
                     isReducedReloadEnabled: @escaping () -> Bool,
                     date: @escaping () -> Date = Date.init) {
        let formFactor: TabTerminationErrorPageSettings.FormFactor = UIDevice.current.userInterfaceIdiom == .pad ? .tablet : .phone
        self.init(
            settings: TabTerminationErrorPageSettings(privacyConfigurationManager: privacyConfigurationManager),
            formFactor: formFactor,
            isReducedReloadEnabled: isReducedReloadEnabled,
            date: date)
    }

    init(settings: any TabTerminationErrorPageSettingsProviding,
         formFactor: TabTerminationErrorPageSettings.FormFactor,
         isReducedReloadEnabled: @escaping () -> Bool,
         date: @escaping () -> Date = Date.init) {
        self.settings = settings
        self.formFactor = formFactor
        self.isReducedReloadEnabled = isReducedReloadEnabled
        self.date = date
    }

    func recordTermination(forTabID tabID: String) -> TabTerminationRecovery {
        let count = countTermination(forTabID: tabID)
        return TabTerminationRecovery(action: recoveryAction(forTabID: tabID, terminationCount: count), terminationCount: count)
    }

    private func recoveryAction(forTabID tabID: String, terminationCount count: Int) -> TabTerminationRecoveryAction {
        if count == 1 {
            reducedReloadTabIDs.remove(tabID)
        }
        guard settings.supportedFormFactors.contains(formFactor) else { return .reload }
        guard count >= settings.terminationCount else { return .reload }
        guard !reducedReloadTabIDs.contains(tabID), isReducedReloadEnabled() else { return .errorPage }
        reducedReloadTabIDs.insert(tabID)
        return .reducedReload
    }

    /// Counts terminations on every form factor, so the reload pixel reports which one it follows.
    private func countTermination(forTabID tabID: String) -> Int {
        let terminationDate = date()
        let timeWindow = settings.timeWindow
        var terminationDates = terminationDatesByTabID[tabID, default: []]
        terminationDates.removeAll { terminationDate.timeIntervalSince($0) > timeWindow }
        terminationDates.append(terminationDate)
        terminationDatesByTabID[tabID] = terminationDates
        return terminationDates.count
    }

    func removeHistory(forTabID tabID: String) {
        terminationDatesByTabID[tabID] = nil
        reducedReloadTabIDs.remove(tabID)
    }
}

/// The site a reduced termination reload applies to, and which main-frame navigations end it.
struct ReducedTerminationReloadScope {

    /// Registrable domain of the page that was reloaded.
    let site: String?
    /// URL of the page that was reloaded.
    let url: URL?

    /// Same-document navigations and reloads keep the page. WebKit reloads a page whose web content process
    /// terminated as a back/forward navigation to the current item, so back/forward to the same page keeps it too.
    /// Redirects and script navigations arrive as `.other` and keep it while they stay on the same site.
    /// Other navigations (links, forms, back/forward to another page) leave it.
    func endsOnNavigation(type: WKNavigationType, isSameDocument: Bool, targetURL: URL?, targetSite: String?) -> Bool {
        guard !isSameDocument else { return false }
        switch type {
        case .reload:
            return false
        case .backForward:
            guard let url, let targetURL else { return url != targetURL }
            return !TabViewController.isSamePage(targetURL, as: url)
        case .other:
            return targetSite != site
        default:
            return true
        }
    }

}
