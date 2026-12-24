//
//  QuickSetupViewModel.swift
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

import Combine
import FeatureFlags_iOS
import Foundation
import Onboarding
import Persistence
import PrivacyConfig
import SetDefaultBrowserCore
import class UIKit.UIApplication

/// Where the intro's returning-user buttons ("I've been here before", "Skip", "Restore My Stuff") lead, read at the tap.
enum ReturningUserIntroRouting: Equatable {
    /// "I've been here before" and "Skip" open the skip screen; "Restore My Stuff" starts the restore, then the tutorial.
    case legacy
    /// All three open Quick Setup; "Restore My Stuff" starts the restore first.
    case quickSetup

    /// Only the experiment's treatment cohort gets Quick Setup; control and unenrolled devices keep the legacy screens.
    init(cohort: (any FeatureFlagCohortDescribing)?) {
        self = (cohort as? FeatureFlag.OnboardingReinstallerQuickSetupCohort) == .treatment ? .quickSetup : .legacy
    }
}

enum QuickSetupItem: CaseIterable {
    case defaultBrowser
    case addToDock
    case addressBarPosition
    case addressBarMode
}

struct QuickSetupContext: Equatable {
    let isIPhone: Bool
    /// The Duck.ai tailored flow and Duck.ai CPP installs turn Search & AI on, so they don't offer the choice.
    let selectsSearchAndAI: Bool
    let isDuckAIAvailable: Bool

    var visibleItems: [QuickSetupItem] {
        QuickSetupItem.allCases.filter { item in
            switch item {
            case .defaultBrowser, .addToDock:
                return true
            case .addressBarPosition:
                return isIPhone
            case .addressBarMode:
                return !selectsSearchAndAI && isDuckAIAvailable
            }
        }
    }
}

/// Saved in the onboarding resume store, so a check the user asked for survives a relaunch.
enum DefaultBrowserStatus: String {
    case assumedOff
    /// The user tapped the row; check once on the next return to the app.
    case checkPending
    case off
    case on
    /// No answer: below iOS 18.3, rate-limited, or an error.
    case unknown

    init(_ result: DefaultBrowserInfoResult) {
        switch result {
        case let .success(info):
            self = info.isDefaultBrowser ? .on : .off
        case .failure:
            self = .unknown
        }
    }
}

enum QuickSetupRowIcon: Equatable {
    case defaultBrowser
    case addToDock
    case addressBarTop
    case addressBarBottom
    case addressBarMode
}

/// The default browser row opens iOS Settings, not a sheet.
enum QuickSetupSheet: Identifiable {
    case addToDock
    case addressBarPosition
    case addressBarMode

    var id: Self { self }
}

enum QuickSetupRowStatus: Equatable {
    case on
    case off
}

struct QuickSetupRow: Equatable, Identifiable {
    let item: QuickSetupItem
    let icon: QuickSetupRowIcon
    let value: String?
    var status: QuickSetupRowStatus?
    let isTappable: Bool

    var id: QuickSetupItem { item }
}

@MainActor
final class QuickSetupViewModel: ObservableObject {

    @Published private(set) var rows: [QuickSetupRow] = []
    /// Sheets write their setting as the user picks, so closing one any way (Done, close button, swipe) refreshes the rows.
    @Published var presentedSheet: QuickSetupSheet? {
        didSet {
            if presentedSheet == nil { rows = makeRows() }
        }
    }

    private(set) lazy var addressBarPositionPickerViewModel = OnboardingAddressBarPositionPickerViewModel(addressBarPositionManager: addressBarPositionStore)
    private(set) lazy var searchExperiencePickerViewModel = OnboardingSearchExperiencePickerViewModel(searchExperienceProvider: searchExperienceProvider)

    private let visibleItems: [QuickSetupItem]
    private let addressBarPositionStore: AddressBarPositionManaging
    private let searchExperienceProvider: OnboardingSearchExperienceProvider
    private let defaultBrowserManager: DefaultBrowserManaging
    private let store: any KeyedStoring<OnboardingStoringKeys>
    private let nextStepsItems: NextStepsItemsVisibility
    private let tutorialSettings: TutorialSettings
    private let openDefaultBrowserSettings: () -> Void
    private var foregroundCancellable: AnyCancellable?

    /// The status the row shows. While a check is pending, it keeps the previous status.
    private var defaultBrowserStatus: DefaultBrowserStatus {
        didSet { rows = makeRows() }
    }

    init(
        context: QuickSetupContext,
        addressBarPositionStore: AddressBarPositionManaging,
        searchExperienceProvider: OnboardingSearchExperienceProvider,
        defaultBrowserManager: DefaultBrowserManaging,
        store: any KeyedStoring<OnboardingStoringKeys>,
        nextStepsItems: NextStepsItemsVisibility,
        tutorialSettings: TutorialSettings,
        openDefaultBrowserSettings: @escaping () -> Void,
        isDefaultBrowserCheckSupported: Bool = SystemCheckDefaultBrowserService.isSupported,
        notificationCenter: NotificationCenter = .default
    ) {
        self.visibleItems = context.visibleItems
        self.addressBarPositionStore = addressBarPositionStore
        self.searchExperienceProvider = searchExperienceProvider
        self.defaultBrowserManager = defaultBrowserManager
        self.store = store
        self.nextStepsItems = nextStepsItems
        self.tutorialSettings = tutorialSettings
        self.openDefaultBrowserSettings = openDefaultBrowserSettings
        self.defaultBrowserStatus = store.quickSetupDefaultBrowserStatus ?? (isDefaultBrowserCheckSupported ? .assumedOff : .unknown)
        rows = makeRows()

        checkDefaultBrowserIfPending()
        // Not didBecomeActive: that also fires after Control Center or a system alert, when the user never left the app.
        foregroundCancellable = notificationCenter.publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.checkDefaultBrowserIfPending()
                }
            }
    }

    func rowTapped(_ item: QuickSetupItem) {
        switch item {
        case .defaultBrowser:
            guard defaultBrowserStatus != .on else { return }
            store.quickSetupDefaultBrowserStatus = .checkPending
            openDefaultBrowserSettings()
        case .addToDock:
            // Stops the iPad home row reminder. Unlike Settings' Next Steps item, it doesn't hide Add to Dock in Settings or the iPad menu.
            tutorialSettings.hasOpenedAddToDockFromQuickSetup = true
            presentedSheet = .addToDock
        case .addressBarPosition:
            presentedSheet = .addressBarPosition
        case .addressBarMode:
            presentedSheet = .addressBarMode
        }
    }

    /// What "Start Browsing" saves for the Duck.ai toggle: the sheet's choice when the Address bar row shows, else Search & AI.
    var enablesAIChatSearchInput: Bool {
        visibleItems.contains(.addressBarMode) ? searchExperienceProvider.didEnableAIChatSearchInputDuringOnboarding : true
    }

    /// What "Start Browsing" reports. Default browser is `on` or `off` only when a check after a tap answered.
    var startBrowsingSelection: OnboardingSharedPixelEvent.QuickSetupEvent.Selection {
        .init(
            setAsDefault: defaultBrowserStatus.pixelValue,
            addToDock: tutorialSettings.hasOpenedAddToDockFromQuickSetup ? .tapped : .notTapped,
            addressBar: addressBarPositionStore.currentAddressBarPosition.pixelValue,
            inputType: enablesAIChatSearchInput ? .searchAndDuckAI : .search
        )
    }

    /// iOS rate-limits the default browser check, so check once per tap on the row.
    private func checkDefaultBrowserIfPending() {
        guard store.quickSetupDefaultBrowserStatus == .checkPending else { return }
        // Saved before the check, which saves its own answer, so a kill in between can't lead to a second check.
        store.quickSetupDefaultBrowserStatus = .unknown
        let status = DefaultBrowserStatus(defaultBrowserManager.defaultBrowserInfo())
        store.quickSetupDefaultBrowserStatus = status
        if status == .on {
            nextStepsItems.dismissSetAsDefault()
        }
        defaultBrowserStatus = status
    }

    private func makeRows() -> [QuickSetupRow] {
        visibleItems.map { item in
            switch item {
            case .defaultBrowser:
                QuickSetupRow(
                    item: item,
                    icon: .defaultBrowser,
                    value: defaultBrowserStatus.value,
                    status: defaultBrowserStatus.status,
                    isTappable: defaultBrowserStatus != .on
                )
            case .addToDock:
                QuickSetupRow(item: item, icon: .addToDock, value: nil, isTappable: true)
            case .addressBarPosition:
                QuickSetupRow(item: item, icon: addressBarPosition.rowIcon, value: addressBarPosition.rowValue, isTappable: true)
            case .addressBarMode:
                QuickSetupRow(item: item, icon: .addressBarMode, value: addressBarModeValue, isTappable: true)
            }
        }
    }

    private var addressBarPosition: AddressBarPosition {
        addressBarPositionStore.currentAddressBarPosition
    }

    private var addressBarModeValue: String {
        searchExperienceProvider.didEnableAIChatSearchInputDuringOnboarding
            ? UserText.Onboarding.QuickSetup.addressBarModeSearchAndAI
            : UserText.Onboarding.QuickSetup.addressBarModeSearchOnly
    }
}

private extension AddressBarPosition {

    var rowIcon: QuickSetupRowIcon {
        switch self {
        case .top: .addressBarTop
        case .bottom: .addressBarBottom
        }
    }

    var rowValue: String {
        switch self {
        case .top: UserText.Onboarding.AddressBarPosition.topTitle
        case .bottom: UserText.Onboarding.AddressBarPosition.bottomTitle
        }
    }

    var pixelValue: OnboardingSharedPixelEvent.AddressBarPositionEvent.Value {
        switch self {
        case .top: .top
        case .bottom: .bottom
        }
    }

}

private extension DefaultBrowserStatus {

    var value: String? {
        switch self {
        case .assumedOff, .checkPending, .off: UserText.settingsOff
        case .on: UserText.settingsOn
        case .unknown: nil
        }
    }

    var status: QuickSetupRowStatus? {
        switch self {
        case .assumedOff, .checkPending, .off: .off
        case .on: .on
        case .unknown: nil
        }
    }

    var pixelValue: OnboardingSharedPixelEvent.QuickSetupEvent.Selection.SetAsDefault {
        switch self {
        case .on: .on
        case .off: .off
        case .assumedOff, .checkPending, .unknown: .unknown
        }
    }

}
