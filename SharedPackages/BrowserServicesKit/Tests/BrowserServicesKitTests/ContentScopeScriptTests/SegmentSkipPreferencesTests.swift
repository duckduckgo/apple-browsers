//
//  SegmentSkipPreferencesTests.swift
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
@_spi(Testing) import Persistence
import XCTest
@testable import BrowserServicesKit

final class SegmentSkipPreferencesTests: XCTestCase {

    private var store: InMemoryKeyValueStore!
    private var notificationCenter: NotificationCenter!
    private var preferences: SegmentSkipPreferences!
    private var cancellables = Set<AnyCancellable>()

    override func setUp() {
        super.setUp()
        store = InMemoryKeyValueStore()
        notificationCenter = NotificationCenter()
        preferences = SegmentSkipPreferences(store: store, notificationCenter: notificationCenter)
    }

    func testDefaultIsOff() {
        XCTAssertEqual(preferences.setting, .off)
    }

    func testValuePersistsAcrossInstancesSharingTheStore() {
        preferences.setting = .always

        let other = SegmentSkipPreferences(store: store, notificationCenter: notificationCenter)
        XCTAssertEqual(other.setting, .always)
    }

    func testEveryWriteEmitsOneUpdate() {
        var updates = 0
        preferences.updates.sink { updates += 1 }.store(in: &cancellables)

        preferences.setting = .off
        preferences.setting = .always

        XCTAssertEqual(updates, 2)
    }

    func testSelectStoresTheModeAndReportsWhetherItChanged() {
        XCTAssertTrue(preferences.select(.always))
        XCTAssertEqual(preferences.setting, .always)
        XCTAssertFalse(preferences.select(.always))
        XCTAssertTrue(preferences.select(.off))
        XCTAssertEqual(preferences.setting, .off)
    }

    func testSelectingTheDefaultModeWhileUnsetIsNoChange() {
        XCTAssertFalse(preferences.select(.off))
    }

    func testPixelValuesMatchThePixelDefinitions() {
        XCTAssertEqual(SegmentSkipSetting.always.pixelValue, "skip")
        XCTAssertEqual(SegmentSkipSetting.askToSkip.pixelValue, "ask")
        XCTAssertEqual(SegmentSkipSetting.off.pixelValue, "off")
    }

    func testPixelStatusIsTheModeWhileTheFeatureIsOnAndOffOtherwise() {
        preferences.setting = .always

        XCTAssertEqual(preferences.pixelStatus(isFeatureOn: true), "skip")
        XCTAssertEqual(preferences.pixelStatus(isFeatureOn: false), "off")
    }

    // MARK: - Analytics consent

    func testPinShowsTheDisclaimerWhileNoModeIsStored() {
        preferences.pinDisclosure()

        XCTAssertEqual(preferences.shouldHideDisclosure, false)
        XCTAssertTrue(preferences.isDisclaimerVisible)
    }

    func testPinHidesTheDisclaimerForUsersWhoTurnedTheFeatureOnBeforeIt() {
        preferences.setting = .always

        preferences.pinDisclosure()

        XCTAssertFalse(preferences.isDisclaimerVisible)
        XCTAssertNil(preferences.analyticsEnabled)
    }

    func testPinShowsTheDisclaimerForUsersWhoStoredOff() {
        preferences.setting = .off

        preferences.pinDisclosure()

        XCTAssertTrue(preferences.isDisclaimerVisible)
    }

    func testPinIsKeptOnceAModeIsStored() {
        preferences.setting = .always
        preferences.pinDisclosure()
        preferences.setting = .off

        preferences.pinDisclosure()

        XCTAssertFalse(preferences.isDisclaimerVisible)
    }

    func testTurningOnWhileTheDisclaimerIsShownGrantsConsent() {
        preferences.pinDisclosure()

        preferences.select(.askToSkip)

        XCTAssertEqual(preferences.analyticsEnabled, true)
        XCTAssertTrue(preferences.isAnalyticsGranted)
    }

    func testTurningOnWhileTheDisclaimerIsHiddenGivesNoConsent() {
        preferences.shouldHideDisclosure = true

        preferences.select(.always)

        XCTAssertNil(preferences.analyticsEnabled)
        XCTAssertFalse(preferences.isAnalyticsGranted)
    }

    func testTurningOffWithdrawsConsent() {
        preferences.select(.always)

        preferences.select(.off)

        XCTAssertEqual(preferences.analyticsEnabled, false)
        XCTAssertFalse(preferences.isAnalyticsGranted)
    }

    func testSwitchingBetweenOnModesKeepsConsent() {
        preferences.shouldHideDisclosure = true
        preferences.select(.always)
        preferences.analyticsEnabled = true
        preferences.shouldHideDisclosure = false

        preferences.select(.askToSkip)

        XCTAssertEqual(preferences.analyticsEnabled, true)
    }

    func testSwitchingBetweenOnModesGivesNoConsentWithoutAnOffToOnChange() {
        preferences.shouldHideDisclosure = true
        preferences.select(.always)
        preferences.shouldHideDisclosure = false

        preferences.select(.askToSkip)

        XCTAssertNil(preferences.analyticsEnabled)
    }

    func testConsentIsWithheldWhileTheModeIsOffEvenIfStored() {
        preferences.analyticsEnabled = true

        XCTAssertFalse(preferences.isAnalyticsGranted)
    }

    func testClearingAStoredValueMakesItUnset() {
        preferences.analyticsEnabled = true
        preferences.shouldHideDisclosure = true

        preferences.analyticsEnabled = nil
        preferences.shouldHideDisclosure = nil

        XCTAssertNil(preferences.analyticsEnabled)
        XCTAssertNil(preferences.shouldHideDisclosure)
    }

    func testPixelAnalyticsEnabledIsTheConsentWhileTheFeatureIsOnAndFalseOtherwise() {
        preferences.select(.always)

        XCTAssertTrue(preferences.pixelAnalyticsEnabled(isFeatureOn: true))
        XCTAssertFalse(preferences.pixelAnalyticsEnabled(isFeatureOn: false))
    }

    func testGrantedPublisherWithholdsConsentWhileNothingIsStored() {
        XCTAssertEqual(receivedGrants(), [false])
    }

    func testGrantedPublisherFollowsTheUsersChoices() {
        preferences.pinDisclosure()
        var received: [Bool] = []
        preferences.isAnalyticsGrantedPublisher
            .sink { received.append($0) }
            .store(in: &cancellables)

        preferences.select(.askToSkip)
        preferences.select(.always)
        preferences.select(.off)

        XCTAssertEqual(received, [false, true, false])
    }

    func testGrantedPublisherGivesEachSubscriberTheValueCurrentWhenItSubscribes() {
        preferences.pinDisclosure()
        preferences.select(.always)

        XCTAssertEqual(receivedGrants(), [true])
    }

    private func receivedGrants() -> [Bool] {
        var received: [Bool] = []
        preferences.isAnalyticsGrantedPublisher
            .sink { received.append($0) }
            .store(in: &cancellables)
        return received
    }
}
