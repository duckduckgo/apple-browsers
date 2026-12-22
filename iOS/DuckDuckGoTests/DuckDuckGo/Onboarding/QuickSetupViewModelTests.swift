//
//  QuickSetupViewModelTests.swift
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
import Foundation
import Onboarding
@_spi(Testing) import Persistence
import SetDefaultBrowserCore
import SetDefaultBrowserTestSupport
@_spi(Testing) import Subscription
import Testing
import UIKit
@testable import DuckDuckGo

@MainActor
@Suite("Onboarding Quick Setup rows")
struct QuickSetupViewModelTests {

    @available(iOS 16, macOS 13, *)
    @Test("iPhone shows all four rows", .timeLimit(.minutes(1)))
    func iPhoneShowsFourRows() {
        let sut = makeSUT(context: .init(isIPhone: true, selectsSearchAndAI: false, isDuckAIAvailable: true))

        #expect(sut.rows.map(\.item) == [.defaultBrowser, .addToDock, .addressBarPosition, .addressBarMode])
    }

    @available(iOS 16, macOS 13, *)
    @Test("iPad has no address bar position row", .timeLimit(.minutes(1)))
    func iPadHidesAddressBarPosition() {
        let sut = makeSUT(context: .init(isIPhone: false, selectsSearchAndAI: false, isDuckAIAvailable: true))

        #expect(sut.rows.map(\.item) == [.defaultBrowser, .addToDock, .addressBarMode])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Duck.ai flows that select Search & AI have no Address bar row", .timeLimit(.minutes(1)))
    func duckAIFlowsHideAddressBarMode() {
        let sut = makeSUT(context: .init(isIPhone: true, selectsSearchAndAI: true, isDuckAIAvailable: true))

        #expect(sut.rows.map(\.item) == [.defaultBrowser, .addToDock, .addressBarPosition])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Duck.ai turned off has no Address bar row", .timeLimit(.minutes(1)))
    func duckAIUnavailableHidesAddressBarMode() {
        let sut = makeSUT(context: .init(isIPhone: true, selectsSearchAndAI: false, isDuckAIAvailable: false))

        #expect(sut.rows.map(\.item) == [.defaultBrowser, .addToDock, .addressBarPosition])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Default browser starts Off; the other values come from the address bar and search experience stores", .timeLimit(.minutes(1)), arguments: [
        (AddressBarPosition.top, true, "Top", QuickSetupRowIcon.addressBarTop, "Search & AI"),
        (AddressBarPosition.bottom, false, "Bottom", QuickSetupRowIcon.addressBarBottom, "Search")
    ])
    func rowValuesComeFromStores(
        position: AddressBarPosition,
        aiEnabled: Bool,
        expectedPosition: String,
        expectedIcon: QuickSetupRowIcon,
        expectedMode: String
    ) {
        let searchExperience = MockOnboardingSearchExperienceProvider()
        searchExperience.didEnableAIChatSearchInputDuringOnboarding = aiEnabled

        let sut = makeSUT(
            context: .init(isIPhone: true, selectsSearchAndAI: false, isDuckAIAvailable: true),
            position: position,
            searchExperience: searchExperience
        )

        #expect(sut.rows == [
            QuickSetupRow(item: .defaultBrowser, icon: .defaultBrowser, value: "Off", status: .off, isTappable: true),
            QuickSetupRow(item: .addToDock, icon: .addToDock, value: nil, isTappable: true),
            QuickSetupRow(item: .addressBarPosition, icon: expectedIcon, value: expectedPosition, isTappable: true),
            QuickSetupRow(item: .addressBarMode, icon: .addressBarMode, value: expectedMode, isTappable: true)
        ])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Picking Bottom in the sheet shows Bottom and its icon on the row once the sheet closes", .timeLimit(.minutes(1)))
    func addressBarPositionFollowsSheetPick() {
        let positionStore = AddressBarPositionStore(.top)
        let sut = makeSUT(context: .iPhone, positionStore: positionStore)

        sut.rowTapped(.addressBarPosition)
        #expect(sut.presentedSheet == .addressBarPosition)

        sut.addressBarPositionPickerViewModel.setAddressBar(position: .bottom)
        sut.presentedSheet = nil

        #expect(positionStore.currentAddressBarPosition == .bottom)
        #expect(sut.shownAddressBarPositionRow == QuickSetupRow(item: .addressBarPosition, icon: .addressBarBottom, value: "Bottom", isTappable: true))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Picking Search only in the sheet shows Search on the row once the sheet closes", .timeLimit(.minutes(1)))
    func addressBarModeFollowsSheetPick() {
        let searchExperience = OnboardingSearchExperience(keyValueStore: MockKeyValueStore())
        let sut = makeSUT(context: .iPhone, searchExperience: searchExperience)
        #expect(sut.addressBarModeRow?.value == "Search & AI")

        sut.rowTapped(.addressBarMode)
        #expect(sut.presentedSheet == .addressBarMode)

        sut.searchExperiencePickerViewModel.isSearchAndAIChatEnabled.wrappedValue = false
        sut.presentedSheet = nil

        #expect(sut.addressBarModeRow == QuickSetupRow(item: .addressBarMode, icon: .addressBarMode, value: "Search", isTappable: true))
        #expect(!searchExperience.didEnableAIChatSearchInputDuringOnboarding)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Add to Dock opens the dock sheet, and closing it returns to the same rows", .timeLimit(.minutes(1)))
    func addToDockOpensDockSheet() {
        let sut = makeSUT(context: .iPhone)
        let rowsBefore = sut.rows

        sut.rowTapped(.addToDock)
        #expect(sut.presentedSheet == .addToDock)

        sut.presentedSheet = nil

        #expect(sut.rows == rowsBefore)
        #expect(sut.rows.first { $0.item == .addToDock } == QuickSetupRow(item: .addToDock, icon: .addToDock, value: nil, isTappable: true))
    }

    private func makeSUT(
        context: QuickSetupContext,
        position: AddressBarPosition = .top,
        positionStore: AddressBarPositionManaging? = nil,
        searchExperience: OnboardingSearchExperienceProvider = MockOnboardingSearchExperienceProvider()
    ) -> QuickSetupViewModel {
        QuickSetupViewModel(
            context: context,
            addressBarPositionStore: positionStore ?? AddressBarPositionStore(position),
            searchExperienceProvider: searchExperience,
            defaultBrowserManager: MockDefaultBrowserManager(),
            store: MockKeyValueStore().keyedStoring(),
            nextStepsItems: NextStepsItemsVisibility(keyValueStore: MockThrowingKeyValueStore()),
            tutorialSettings: MockTutorialSettings(hasSeenOnboarding: false),
            openDefaultBrowserSettings: {},
            isDefaultBrowserCheckSupported: true,
            notificationCenter: NotificationCenter()
        )
    }
}

@MainActor
@Suite("Onboarding Quick Setup default browser row")
struct QuickSetupDefaultBrowserRowTests {

    private let checker = CountingDefaultBrowserManager()
    private let store = MockKeyValueStore()
    private let nextStepsStore = MockThrowingKeyValueStore()
    private let notificationCenter = NotificationCenter()

    @available(iOS 16, macOS 13, *)
    @Test("Appearing shows Off and spends no check", .timeLimit(.minutes(1)))
    func appearShowsOffWithoutChecking() {
        let sut = makeSUT()

        #expect(sut.defaultBrowserRow == QuickSetupRow(item: .defaultBrowser, icon: .defaultBrowser, value: "Off", status: .off, isTappable: true))
        #expect(checker.calls == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Below iOS 18.3 the row shows no value, spends no check and stays tappable", .timeLimit(.minutes(1)))
    func unsupportedOSShowsNoValue() {
        let sut = makeSUT(isCheckSupported: false)

        #expect(sut.defaultBrowserRow == QuickSetupRow(item: .defaultBrowser, icon: .defaultBrowser, value: nil, isTappable: true))
        #expect(checker.calls == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Returning to the app without a tap spends no check", .timeLimit(.minutes(1)))
    func foregroundWithoutTapDoesNotCheck() {
        let sut = makeSUT()

        returnToApp()

        #expect(checker.calls == 0)
        #expect(sut.defaultBrowserRow.value == "Off")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A tap opens Settings and the next return checks once", .timeLimit(.minutes(1)))
    func tapThenReturnChecksOnce() {
        var openings = 0
        let sut = makeSUT(openSettings: { openings += 1 })

        sut.rowTapped(.defaultBrowser)
        #expect(openings == 1)
        #expect(checker.calls == 0)

        returnToApp()
        #expect(checker.calls == 1)

        returnToApp()
        #expect(checker.calls == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Coming back from Control Center or a system alert spends no check; only a return to the app does", .timeLimit(.minutes(1)))
    func onlyReturningToTheAppChecks() {
        let sut = makeSUT()
        sut.rowTapped(.defaultBrowser)

        notificationCenter.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        #expect(checker.calls == 0)

        returnToApp()
        #expect(checker.calls == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The tap is saved before Settings opens", .timeLimit(.minutes(1)))
    func tapIsSavedBeforeSettingsOpens() {
        var savedAtOpening: DefaultBrowserStatus?
        let keyedStore: any KeyedStoring<OnboardingStoringKeys> = store.keyedStoring()
        let sut = makeSUT(openSettings: { savedAtOpening = keyedStore.quickSetupDefaultBrowserStatus })

        sut.rowTapped(.defaultBrowser)

        #expect(savedAtOpening == .checkPending)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Off after a check stays tappable, and another tap and return checks again", .timeLimit(.minutes(1)))
    func offThenTapAgainChecksAgain() {
        checker.result = .successful(isDefaultBrowser: false)
        let sut = makeSUT()

        sut.rowTapped(.defaultBrowser)
        returnToApp()
        #expect(sut.defaultBrowserRow == QuickSetupRow(item: .defaultBrowser, icon: .defaultBrowser, value: "Off", status: .off, isTappable: true))

        sut.rowTapped(.defaultBrowser)
        returnToApp()
        #expect(checker.calls == 2)
    }

    @available(iOS 16, macOS 13, *)
    @Test("On is final: untappable, and no later return or relaunch checks", .timeLimit(.minutes(1)))
    func onIsFinal() {
        checker.result = .successful(isDefaultBrowser: true)
        let sut = makeSUT()

        sut.rowTapped(.defaultBrowser)
        returnToApp()
        #expect(sut.defaultBrowserRow == QuickSetupRow(item: .defaultBrowser, icon: .defaultBrowser, value: "On", status: .on, isTappable: false))

        returnToApp()
        let relaunched = makeSUT()
        returnToApp()

        #expect(relaunched.defaultBrowserRow == QuickSetupRow(item: .defaultBrowser, icon: .defaultBrowser, value: "On", status: .on, isTappable: false))
        #expect(checker.calls == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A tap on On opens nothing and spends no check", .timeLimit(.minutes(1)))
    func tapOnOnDoesNothing() {
        checker.result = .successful(isDefaultBrowser: true)
        var openings = 0
        let sut = makeSUT(openSettings: { openings += 1 })
        sut.rowTapped(.defaultBrowser)
        returnToApp()

        sut.rowTapped(.defaultBrowser)
        returnToApp()

        #expect(openings == 1)
        #expect(checker.calls == 1)
        #expect(sut.defaultBrowserRow.value == "On")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Each failure shows no value and stays tappable", .timeLimit(.minutes(1)), arguments: [
        DefaultBrowserInfoResult.failed(reason: .notSupportedOnCurrentOSVersion),
        .failed(reason: .unknownError(NSError(domain: "test", code: 1))),
        .failed(reason: .rateLimitReached(updatedStoredInfo: nil)),
        .failed(reason: .rateLimitReached(updatedStoredInfo: DefaultBrowserContext(
            isDefaultBrowser: true, lastSuccessfulCheckDate: 0, lastAttemptedCheckDate: 0, numberOfTimesChecked: 1, nextRetryAvailableDate: nil
        )))
    ])
    func failureShowsNoValue(result: DefaultBrowserInfoResult) {
        checker.result = result
        let sut = makeSUT()

        sut.rowTapped(.defaultBrowser)
        returnToApp()

        #expect(sut.defaultBrowserRow == QuickSetupRow(item: .defaultBrowser, icon: .defaultBrowser, value: nil, isTappable: true))
    }

    @available(iOS 16, macOS 13, *)
    @Test("On return the shown value goes from Off straight to the answer", .timeLimit(.minutes(1)))
    func shownValueChangesOnce() {
        checker.result = .successful(isDefaultBrowser: true)
        let sut = makeSUT()
        var shownValues: [String?] = []
        let cancellable = sut.$rows.sink { rows in
            shownValues.append(rows.first { $0.item == .defaultBrowser }?.value)
        }

        sut.rowTapped(.defaultBrowser)
        returnToApp()

        #expect(shownValues == ["Off", "On"])
        cancellable.cancel()
    }

    @available(iOS 16, macOS 13, *)
    @Test("Relaunching after a kill in Settings checks once", .timeLimit(.minutes(1)))
    func relaunchWithPendingCheckChecksOnce() {
        checker.result = .successful(isDefaultBrowser: true)
        makeSUT().rowTapped(.defaultBrowser)

        let relaunched = makeSUT()

        #expect(checker.calls == 1)
        #expect(relaunched.defaultBrowserRow.value == "On")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A kill while iOS answers spends no second check on relaunch and shows no value", .timeLimit(.minutes(1)))
    func killDuringCheckDoesNotCheckAgain() {
        let storeAtKill = MockKeyValueStore()
        let keyedStoreAtKill: any KeyedStoring<OnboardingStoringKeys> = storeAtKill.keyedStoring()
        let keyedStore: any KeyedStoring<OnboardingStoringKeys> = store.keyedStoring()
        checker.onCall = {
            keyedStoreAtKill.quickSetupDefaultBrowserStatus = keyedStore.quickSetupDefaultBrowserStatus
        }
        let sut = makeSUT()
        sut.rowTapped(.defaultBrowser)
        returnToApp()
        #expect(checker.calls == 1)

        let relaunched = makeSUT(store: storeAtKill)

        #expect(checker.calls == 1)
        #expect(relaunched.defaultBrowserRow == QuickSetupRow(item: .defaultBrowser, icon: .defaultBrowser, value: nil, isTappable: true))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Relaunching with an answer saved shows it and spends no check", .timeLimit(.minutes(1)), arguments: [
        (DefaultBrowserStatus.on, String?("On")),
        (.off, "Off"),
        (.unknown, nil)
    ])
    func relaunchWithAnswerSavedDoesNotCheck(saved: DefaultBrowserStatus, expectedValue: String?) {
        let keyedStore: any KeyedStoring<OnboardingStoringKeys> = store.keyedStoring()
        keyedStore.quickSetupDefaultBrowserStatus = saved

        let sut = makeSUT()
        returnToApp()

        #expect(sut.defaultBrowserRow.value == expectedValue)
        #expect(checker.calls == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Ending onboarding clears the row state", .timeLimit(.minutes(1)))
    func clearAllRemovesDefaultBrowserStatus() {
        let keyedStore: any KeyedStoring<OnboardingStoringKeys> = store.keyedStoring()
        let sut = makeSUT()
        sut.rowTapped(.defaultBrowser)

        OnboardingResumeCheckpointStore.clearAll(in: keyedStore)
        returnToApp()

        #expect(keyedStore.quickSetupDefaultBrowserStatus == nil)
        #expect(sut.defaultBrowserRow.value == "Off")
        #expect(checker.calls == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Settings marks Set as Default done only when the answer is On", .timeLimit(.minutes(1)), arguments: [
        (DefaultBrowserInfoResult.successful(isDefaultBrowser: true), false),
        (.successful(isDefaultBrowser: false), true),
        (.failed(reason: .unknownError(NSError(domain: "test", code: 1))), true)
    ])
    func nextStepsDoneOnlyWhenOn(result: DefaultBrowserInfoResult, expectedVisible: Bool) {
        checker.result = result
        let sut = makeSUT()

        sut.rowTapped(.defaultBrowser)
        returnToApp()

        #expect(NextStepsItemsVisibility(keyValueStore: nextStepsStore).isSetAsDefaultVisible == expectedVisible)
    }

    private func returnToApp() {
        notificationCenter.post(name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    private func makeSUT(
        isCheckSupported: Bool = true,
        store: MockKeyValueStore? = nil,
        openSettings: @escaping () -> Void = {}
    ) -> QuickSetupViewModel {
        QuickSetupViewModel(
            context: .init(isIPhone: true, selectsSearchAndAI: false, isDuckAIAvailable: true),
            addressBarPositionStore: AddressBarPositionStore(.top),
            searchExperienceProvider: MockOnboardingSearchExperienceProvider(),
            defaultBrowserManager: checker,
            store: (store ?? self.store).keyedStoring(),
            nextStepsItems: NextStepsItemsVisibility(keyValueStore: nextStepsStore),
            tutorialSettings: MockTutorialSettings(hasSeenOnboarding: false),
            openDefaultBrowserSettings: openSettings,
            isDefaultBrowserCheckSupported: isCheckSupported,
            notificationCenter: notificationCenter
        )
    }
}

final class AddressBarPositionStore: AddressBarPositionManaging {
    var currentAddressBarPosition: AddressBarPosition

    init(_ position: AddressBarPosition) {
        currentAddressBarPosition = position
    }
}

private extension QuickSetupContext {
    static let iPhone = QuickSetupContext(isIPhone: true, selectsSearchAndAI: false, isDuckAIAvailable: true)
}

private extension QuickSetupViewModel {
    var shownAddressBarPositionRow: QuickSetupRow? {
        rows.first { $0.item == .addressBarPosition }
    }

    var addressBarModeRow: QuickSetupRow? {
        rows.first { $0.item == .addressBarMode }
    }
}

private final class CountingDefaultBrowserManager: DefaultBrowserManaging {
    var result: DefaultBrowserInfoResult = .successful(isDefaultBrowser: true)
    var onCall: () -> Void = {}
    private(set) var calls = 0

    func defaultBrowserInfo() -> DefaultBrowserInfoResult {
        calls += 1
        onCall()
        return result
    }
}

private extension QuickSetupViewModel {
    var defaultBrowserRow: QuickSetupRow {
        rows.first { $0.item == .defaultBrowser }!
    }
}

@MainActor
@Suite("Onboarding Quick Setup Add to Dock sheet")
struct QuickSetupAddToDockSheetTests {

    private let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
    private let nextStepsStore = MockThrowingKeyValueStore()
    private let tapTime = Date().timeIntervalSinceReferenceDate

    @available(iOS 16, macOS 13, *)
    @Test("Opening the dock sheet on iPad stops the home row reminder", .timeLimit(.minutes(1)))
    func iPadDockSheetCountsAsSeen() {
        let manager = makeManager(isIphone: false)
        let sut = makeSUT(isIPhone: false)
        #expect(!manager.userHasSeenAddToDockPromoDuringOnboarding)

        sut.rowTapped(.addToDock)

        #expect(manager.userHasSeenAddToDockPromoDuringOnboarding)
    }

    @available(iOS 16, macOS 13, *)
    @Test("iPhone users count as having seen Add to Dock before the dock sheet opens", .timeLimit(.minutes(1)))
    func iPhoneCountsAsSeenWithoutSheet() {
        let manager = makeManager(isIphone: true)

        #expect(manager.userHasSeenAddToDockPromoDuringOnboarding)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Opening the dock sheet keeps Add to Dock in Settings' Next Steps", .timeLimit(.minutes(1)), arguments: [true, false])
    func dockSheetKeepsNextStepsItem(isIPhone: Bool) {
        let sut = makeSUT(isIPhone: isIPhone)

        sut.rowTapped(.addToDock)

        // A Next Steps tap hides the item a day later.
        let twoDaysLater = NextStepsItemsVisibility(keyValueStore: nextStepsStore, now: { [tapTime] in tapTime + 2 * 24 * 60 * 60 })
        #expect(twoDaysLater.isAddToDockVisible)

        NextStepsItemsVisibility(keyValueStore: nextStepsStore, now: { [tapTime] in tapTime }).recordAddToDockTapped()
        #expect(!twoDaysLater.isAddToDockVisible)
    }

    private func makeSUT(isIPhone: Bool) -> QuickSetupViewModel {
        QuickSetupViewModel(
            context: .init(isIPhone: isIPhone, selectsSearchAndAI: false, isDuckAIAvailable: true),
            addressBarPositionStore: AddressBarPositionStore(.top),
            searchExperienceProvider: MockOnboardingSearchExperienceProvider(),
            defaultBrowserManager: MockDefaultBrowserManager(),
            store: MockKeyValueStore().keyedStoring(),
            nextStepsItems: NextStepsItemsVisibility(keyValueStore: nextStepsStore, now: { [tapTime] in tapTime }),
            tutorialSettings: tutorialSettings,
            openDefaultBrowserSettings: {},
            isDefaultBrowserCheckSupported: true,
            notificationCenter: NotificationCenter()
        )
    }

    private func makeManager(isIphone: Bool) -> OnboardingManager {
        OnboardingManager(
            appDefaults: AppSettingsMock(),
            featureFlagger: MockFeatureFlagger(),
            variantManager: MockVariantManager(),
            isIphone: isIphone,
            tutorialSettings: tutorialSettings,
            subscriptionManager: SubscriptionManagerMock(),
            sharedPixelsStorage: MockKeyValueStore().keyedStoring(),
            onboardingResumeStepStore: MockKeyValueStore().keyedStoring()
        )
    }
}

@MainActor
@Suite("Onboarding Quick Setup Start Browsing pixel value")
struct QuickSetupStartBrowsingValueTests {

    private let checker = CountingDefaultBrowserManager()
    private let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
    private let notificationCenter = NotificationCenter()

    enum DefaultBrowserJourney: String, CaseIterable {
        case neverTapped, checkUnsupported, tappedNotReturned, answeredOn, answeredOff, checkFailed
    }

    @available(iOS 16, macOS 13, *)
    @Test("set_as_default is on or off only when a check after a tap answered", .timeLimit(.minutes(1)), arguments: [
        (DefaultBrowserJourney.neverTapped, "unknown"),
        (.checkUnsupported, "unknown"),
        (.tappedNotReturned, "unknown"),
        (.answeredOn, "on"),
        (.answeredOff, "off"),
        (.checkFailed, "unknown")
    ])
    func setAsDefault(journey: DefaultBrowserJourney, expected: String) {
        let sut: QuickSetupViewModel
        switch journey {
        case .neverTapped:
            sut = makeSUT()
        case .checkUnsupported:
            checker.result = .failed(reason: .notSupportedOnCurrentOSVersion)
            sut = makeSUT(isCheckSupported: false)
            sut.rowTapped(.defaultBrowser)
            returnToApp()
        case .tappedNotReturned:
            sut = makeSUT()
            sut.rowTapped(.defaultBrowser)
        case .answeredOn, .answeredOff, .checkFailed:
            checker.result = switch journey {
            case .answeredOn: .successful(isDefaultBrowser: true)
            case .answeredOff: .successful(isDefaultBrowser: false)
            default: .failed(reason: .rateLimitReached(updatedStoredInfo: nil))
            }
            sut = makeSUT()
            sut.rowTapped(.defaultBrowser)
            returnToApp()
        }

        #expect(startBrowsingValue(sut) == "set_as_default:\(expected),add_to_dock:not_tapped,address_bar:top,input_type:search")
    }

    @available(iOS 16, macOS 13, *)
    @Test("add_to_dock is tapped once the dock sheet opened", .timeLimit(.minutes(1)), arguments: [true, false])
    func addToDock(isIPhone: Bool) {
        let sut = makeSUT(context: .init(isIPhone: isIPhone, selectsSearchAndAI: false, isDuckAIAvailable: true))
        #expect(startBrowsingValue(sut).contains(",add_to_dock:not_tapped,"))

        sut.rowTapped(.addToDock)
        sut.presentedSheet = nil

        #expect(startBrowsingValue(sut).contains(",add_to_dock:tapped,"))
    }

    @available(iOS 16, macOS 13, *)
    @Test("address_bar is the position at Start Browsing, including a pick in the sheet", .timeLimit(.minutes(1)))
    func addressBar() {
        let positionStore = AddressBarPositionStore(.bottom)
        let sut = makeSUT(positionStore: positionStore)
        #expect(startBrowsingValue(sut).contains(",address_bar:bottom,"))

        sut.rowTapped(.addressBarPosition)
        sut.addressBarPositionPickerViewModel.setAddressBar(position: .top)
        sut.presentedSheet = nil

        #expect(startBrowsingValue(sut).contains(",address_bar:top,"))
    }

    @available(iOS 16, macOS 13, *)
    @Test("input_type is the Address bar sheet's choice", .timeLimit(.minutes(1)))
    func inputTypeFollowsSheet() {
        let searchExperience = OnboardingSearchExperience(keyValueStore: MockKeyValueStore())
        let sut = makeSUT(searchExperience: searchExperience)
        #expect(startBrowsingValue(sut).hasSuffix(",input_type:search_and_duckai"))

        sut.rowTapped(.addressBarMode)
        sut.searchExperiencePickerViewModel.isSearchAndAIChatEnabled.wrappedValue = false
        sut.presentedSheet = nil

        #expect(startBrowsingValue(sut).hasSuffix(",input_type:search"))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Duck.ai flows report search_and_duckai, which Start Browsing sets, whatever was stored", .timeLimit(.minutes(1)))
    func duckAIFlowsSelectSearchAndDuckAI() {
        let searchExperience = MockOnboardingSearchExperienceProvider()
        searchExperience.didEnableAIChatSearchInputDuringOnboarding = false
        let sut = makeSUT(context: .init(isIPhone: true, selectsSearchAndAI: true, isDuckAIAvailable: true), searchExperience: searchExperience)

        #expect(startBrowsingValue(sut).hasSuffix(",input_type:search_and_duckai"))
    }

    private func startBrowsingValue(_ sut: QuickSetupViewModel) -> String {
        OnboardingSharedPixelEvent.quickSetup(.clicked(sut.startBrowsingSelection)).parameters?["value"] ?? ""
    }

    private func returnToApp() {
        notificationCenter.post(name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    private func makeSUT(
        context: QuickSetupContext = .iPhone,
        positionStore: AddressBarPositionManaging = AddressBarPositionStore(.top),
        searchExperience: OnboardingSearchExperienceProvider? = nil,
        isCheckSupported: Bool = true
    ) -> QuickSetupViewModel {
        QuickSetupViewModel(
            context: context,
            addressBarPositionStore: positionStore,
            searchExperienceProvider: searchExperience ?? {
                let provider = MockOnboardingSearchExperienceProvider()
                provider.didEnableAIChatSearchInputDuringOnboarding = false
                return provider
            }(),
            defaultBrowserManager: checker,
            store: MockKeyValueStore().keyedStoring(),
            nextStepsItems: NextStepsItemsVisibility(keyValueStore: MockThrowingKeyValueStore()),
            tutorialSettings: tutorialSettings,
            openDefaultBrowserSettings: {},
            isDefaultBrowserCheckSupported: isCheckSupported,
            notificationCenter: notificationCenter
        )
    }
}

@Suite("Onboarding Manager - Duck.ai flows that select Search & AI")
struct OnboardingManagerSelectsSearchAndAITests {

    @available(iOS 16, macOS 13, *)
    @Test("Only the Duck.ai flow and Duck.ai CPP installs select Search & AI, on iPhone and iPad", .timeLimit(.minutes(1)), arguments: [
        (OnboardingFlowType.duckAI, OnboardingSource.duckAICPP, true, true),
        (OnboardingFlowType.default, OnboardingSource.duckAICPP, true, true),
        (OnboardingFlowType.default, OnboardingSource.duckAICPP, false, true),
        (OnboardingFlowType.default, OnboardingSource.default, true, false)
    ])
    func selectsSearchAndAI(flow: OnboardingFlowType, source: OnboardingSource, isIphone: Bool, expected: Bool) {
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        tutorialSettings.onboardingFlowType = flow
        tutorialSettings.onboardingSource = source
        let sut = OnboardingManager(
            appDefaults: AppSettingsMock(),
            featureFlagger: MockFeatureFlagger(),
            variantManager: MockVariantManager(),
            isIphone: isIphone,
            tutorialSettings: tutorialSettings,
            subscriptionManager: SubscriptionManagerMock(),
            sharedPixelsStorage: MockKeyValueStore().keyedStoring(),
            onboardingResumeStepStore: MockKeyValueStore().keyedStoring()
        )

        #expect(sut.selectsSearchAndAI == expected)
    }
}
