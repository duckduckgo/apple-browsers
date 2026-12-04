//
//  YouTubeAdBlockingPreferencesTests.swift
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

import BrowserServicesKit
import Combine
import FeatureFlags_macOS
import Persistence
@_spi(Testing) import PixelKit
import PrivacyConfig
@_spi(Testing) import SharedTestUtilities
import WebExtensions
import XCTest

@testable import DuckDuckGo_Privacy_Browser

final class YouTubeAdBlockingPreferencesTests: XCTestCase {

    private var defaults: UserDefaults!
    private var sut: YouTubeAdBlockingPreferences!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: "\(type(of: self))")!
        defaults.removePersistentDomain(forName: "\(type(of: self))")
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: "\(type(of: self))")
        defaults = nil
        sut = nil
        super.tearDown()
    }

    private func makeSUT(pixelFiring: PixelFiring? = nil) -> YouTubeAdBlockingPreferences {
        YouTubeAdBlockingPreferences(
            settings: defaults.keyedStoring(),
            pixelFiring: pixelFiring
        )
    }

    private func makeSUT(
        adBlockingAvailability: AdBlockingAvailabilityProviding,
        featureFlagger: FeatureFlagger
    ) -> YouTubeAdBlockingPreferences {
        YouTubeAdBlockingPreferences(
            settings: defaults.keyedStoring(),
            adBlockingAvailability: adBlockingAvailability,
            featureFlagger: featureFlagger
        )
    }

    private func storage() -> any KeyedStoring<YouTubeAdBlockingSettings> {
        defaults.keyedStoring()
    }

    private func drainMainQueue() {
        let exp = expectation(description: "main queue drained")
        DispatchQueue.main.async { exp.fulfill() }
        wait(for: [exp], timeout: 1.0)
    }

    // MARK: - Pixel Firing

    func testWhenEnablingAdBlockingThenEnabledPixelIsFired() {
        let pixelMock = PixelKitMock(expecting: [
            ExpectedFireCall(pixel: WebExtensionPixel.adBlockingExtensionEnabled, frequency: .dailyAndCount)
        ])
        sut = makeSUT(pixelFiring: pixelMock)

        sut.youTubeAdBlockingEnabled = true

        pixelMock.verifyExpectations(file: #file, line: #line)
    }

    func testWhenDisablingAdBlockingThenDisabledPixelIsFired() {
        let pixelMock = PixelKitMock(expecting: [
            ExpectedFireCall(pixel: WebExtensionPixel.adBlockingExtensionEnabled, frequency: .dailyAndCount),
            ExpectedFireCall(pixel: WebExtensionPixel.adBlockingExtensionDisabled, frequency: .dailyAndCount)
        ])
        sut = makeSUT(pixelFiring: pixelMock)

        sut.youTubeAdBlockingEnabled = true
        sut.youTubeAdBlockingEnabled = false

        pixelMock.verifyExpectations(file: #file, line: #line)
    }

    func testWhenSettingSameValueThenNoPixelIsFired() {
        let pixelMock = PixelKitMock(expecting: [
            ExpectedFireCall(pixel: WebExtensionPixel.adBlockingExtensionEnabled, frequency: .dailyAndCount)
        ])
        sut = makeSUT(pixelFiring: pixelMock)

        sut.youTubeAdBlockingEnabled = true
        sut.youTubeAdBlockingEnabled = true

        pixelMock.verifyExpectations(file: #file, line: #line)
    }

    func testWhenNoPixelFiringInjectedThenNoPixelIsFired() {
        sut = makeSUT(pixelFiring: nil)

        sut.youTubeAdBlockingEnabled = true
        sut.youTubeAdBlockingEnabled = false
    }

    // MARK: - Rollout-aware default

    func testWhenStorageIsNilAndRolloutOffThenCachedEnabledIsFalse() {
        let availability = TestAdBlockingAvailability()
        sut = makeSUT(adBlockingAvailability: availability, featureFlagger: MockFeatureFlagger())

        XCTAssertFalse(sut.youTubeAdBlockingEnabled)
    }

    func testWhenStorageIsNilAndRolloutOnThenCachedEnabledIsTrue() {
        let availability = TestAdBlockingAvailability()
        availability.areAdBlockingDefaultsActive = true
        sut = makeSUT(adBlockingAvailability: availability, featureFlagger: MockFeatureFlagger())

        XCTAssertTrue(sut.youTubeAdBlockingEnabled)
    }

    func testWhenStorageIsExplicitTrueThenRolloutDefaultIsIgnored() {
        var settings = storage()
        settings.youTubeAdBlockingEnabled = true
        let availability = TestAdBlockingAvailability()  // rollout off
        sut = makeSUT(adBlockingAvailability: availability, featureFlagger: MockFeatureFlagger())

        XCTAssertTrue(sut.youTubeAdBlockingEnabled)
    }

    func testWhenStorageIsExplicitFalseThenRolloutDefaultIsIgnored() {
        var settings = storage()
        settings.youTubeAdBlockingEnabled = false
        let availability = TestAdBlockingAvailability()
        availability.areAdBlockingDefaultsActive = true  // rollout on
        sut = makeSUT(adBlockingAvailability: availability, featureFlagger: MockFeatureFlagger())

        XCTAssertFalse(sut.youTubeAdBlockingEnabled)
    }

    // MARK: - markDisclosureHiddenIfExistingUser

    func testMarkDisclosureWithNilStorageAndRolloutOffPinsToFalse() {
        let availability = TestAdBlockingAvailability()
        sut = makeSUT(adBlockingAvailability: availability, featureFlagger: MockFeatureFlagger())

        sut.markDisclosureHiddenIfExistingUser()

        XCTAssertEqual(storage().shouldHideYouTubeAdBlockingDisclosure, false)
        XCTAssertFalse(sut.isDisclosureHidden)
    }

    func testMarkDisclosureWithNilStorageAndRolloutOnPinsToTrue() {
        let availability = TestAdBlockingAvailability()
        availability.areAdBlockingDefaultsActive = true
        sut = makeSUT(adBlockingAvailability: availability, featureFlagger: MockFeatureFlagger())

        sut.markDisclosureHiddenIfExistingUser()

        XCTAssertEqual(storage().shouldHideYouTubeAdBlockingDisclosure, true)
        XCTAssertTrue(sut.isDisclosureHidden)
    }

    func testMarkDisclosureWithExplicitTrueStorageFirstTimePinsToTrue() {
        var settings = storage()
        settings.youTubeAdBlockingEnabled = true
        sut = makeSUT(adBlockingAvailability: TestAdBlockingAvailability(), featureFlagger: MockFeatureFlagger())

        sut.markDisclosureHiddenIfExistingUser()

        XCTAssertEqual(storage().shouldHideYouTubeAdBlockingDisclosure, true)
        XCTAssertTrue(sut.isDisclosureHidden)
    }

    func testMarkDisclosureWithExplicitFalseStorageFirstTimePinsToFalse() {
        var settings = storage()
        settings.youTubeAdBlockingEnabled = false
        sut = makeSUT(adBlockingAvailability: TestAdBlockingAvailability(), featureFlagger: MockFeatureFlagger())

        sut.markDisclosureHiddenIfExistingUser()

        XCTAssertEqual(storage().shouldHideYouTubeAdBlockingDisclosure, false)
        XCTAssertFalse(sut.isDisclosureHidden)
    }

    func testMarkDisclosureWithExplicitStoragePreservesExistingPin() {
        var settings = storage()
        settings.youTubeAdBlockingEnabled = true
        settings.shouldHideYouTubeAdBlockingDisclosure = false  // pre-existing pin
        sut = makeSUT(adBlockingAvailability: TestAdBlockingAvailability(), featureFlagger: MockFeatureFlagger())

        sut.markDisclosureHiddenIfExistingUser()

        XCTAssertEqual(storage().shouldHideYouTubeAdBlockingDisclosure, false)
        XCTAssertFalse(sut.isDisclosureHidden)
    }

    func testMarkDisclosureWithNilStorageReEvaluatesAcrossRolloutFlip() {
        let availability = TestAdBlockingAvailability()
        sut = makeSUT(adBlockingAvailability: availability, featureFlagger: MockFeatureFlagger())

        // Rollout off → SHOWN
        sut.markDisclosureHiddenIfExistingUser()
        XCTAssertEqual(storage().shouldHideYouTubeAdBlockingDisclosure, false)

        // Rollout on → re-pin to HIDDEN
        availability.areAdBlockingDefaultsActive = true
        sut.markDisclosureHiddenIfExistingUser()
        XCTAssertEqual(storage().shouldHideYouTubeAdBlockingDisclosure, true)
    }

    // MARK: - Publisher-triggered re-evaluation

    func testPublisherTriggerSyncsDisclosureForNilStorage() {
        let availability = TestAdBlockingAvailability()
        let featureFlagger = MockFeatureFlagger()
        sut = makeSUT(adBlockingAvailability: availability, featureFlagger: featureFlagger)
        sut.markDisclosureHiddenIfExistingUser()
        XCTAssertEqual(storage().shouldHideYouTubeAdBlockingDisclosure, false)

        availability.areAdBlockingDefaultsActive = true
        featureFlagger.triggerUpdate()
        drainMainQueue()

        XCTAssertEqual(storage().shouldHideYouTubeAdBlockingDisclosure, true)
        XCTAssertTrue(sut.isDisclosureHidden)
        XCTAssertTrue(sut.youTubeAdBlockingEnabled)
    }

    func testPublisherTriggerDoesNotTouchExplicitStorageDisclosure() {
        var settings = storage()
        settings.youTubeAdBlockingEnabled = true
        settings.shouldHideYouTubeAdBlockingDisclosure = false  // pre-existing pin
        let availability = TestAdBlockingAvailability()
        let featureFlagger = MockFeatureFlagger()
        sut = makeSUT(adBlockingAvailability: availability, featureFlagger: featureFlagger)

        availability.areAdBlockingDefaultsActive = true
        featureFlagger.triggerUpdate()
        drainMainQueue()

        XCTAssertEqual(storage().shouldHideYouTubeAdBlockingDisclosure, false)
        XCTAssertFalse(sut.isDisclosureHidden)
    }

    // MARK: - Sponsor Skipping

    private func makeSegmentSkipSUT(flagOn: Bool, pixelFiring: PixelFiring? = nil) -> YouTubeAdBlockingPreferences {
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.featuresStub[FeatureFlag.segmentSkip.rawValue] = flagOn
        return YouTubeAdBlockingPreferences(settings: defaults.keyedStoring(),
                                            pixelFiring: pixelFiring,
                                            featureFlagger: featureFlagger,
                                            segmentSkipPreferences: SegmentSkipPreferences(store: defaults))
    }

    func testSegmentSkipAvailabilityFollowsTheFeatureFlag() {
        XCTAssertTrue(makeSegmentSkipSUT(flagOn: true).isSegmentSkipAvailable)
        XCTAssertFalse(makeSegmentSkipSUT(flagOn: false).isSegmentSkipAvailable)
    }

    func testSegmentSkipCheckboxMapsToOffAndAskToSkip() {
        sut = makeSegmentSkipSUT(flagOn: true)
        XCTAssertFalse(sut.segmentSkipEnabled)
        XCTAssertEqual(sut.segmentSkipSetting, .off)

        sut.segmentSkipEnabled = true
        XCTAssertEqual(SegmentSkipPreferences(store: defaults).setting, .askToSkip)

        sut.segmentSkipSetting = .always
        sut.segmentSkipEnabled = false
        XCTAssertEqual(SegmentSkipPreferences(store: defaults).setting, .off)

        sut.segmentSkipEnabled = true
        XCTAssertEqual(SegmentSkipPreferences(store: defaults).setting, .askToSkip, "The last mode is not remembered")
    }

    func testCheckingTheBoxWhileTheDisclaimerIsShownGrantsConsentAndUncheckingWithdrawsIt() {
        sut = makeSegmentSkipSUT(flagOn: true)
        sut.pinSegmentSkipDisclosure()
        XCTAssertTrue(sut.isSegmentSkipDisclaimerVisible)

        sut.segmentSkipEnabled = true
        XCTAssertTrue(SegmentSkipPreferences(store: defaults).isAnalyticsGranted)

        sut.segmentSkipEnabled = false
        XCTAssertEqual(SegmentSkipPreferences(store: defaults).analyticsEnabled, false)
    }

    func testUsersWhoTurnedSegmentSkipOnBeforeTheDisclaimerSeeNoDisclaimer() {
        SegmentSkipPreferences(store: defaults).setting = .always
        sut = makeSegmentSkipSUT(flagOn: true)

        sut.pinSegmentSkipDisclosure()

        XCTAssertFalse(sut.isSegmentSkipDisclaimerVisible)
        XCTAssertFalse(SegmentSkipPreferences(store: defaults).isAnalyticsGranted)
    }

    func testTheDisclaimerIsNotPinnedWhileTheFeatureIsOff() {
        sut = makeSegmentSkipSUT(flagOn: false)

        sut.pinSegmentSkipDisclosure()

        XCTAssertNil(SegmentSkipPreferences(store: defaults).shouldHideDisclosure)
    }

    func testPopoverChangesRefreshTheSettingsModel() {
        sut = makeSegmentSkipSUT(flagOn: true)
        let popoverModel = makeSegmentSkipSUT(flagOn: true)
        var changes = 0
        let cancellable = sut.objectWillChange.sink { changes += 1 }

        popoverModel.segmentSkipSetting = .always
        XCTAssertGreaterThan(changes, 0)
        XCTAssertEqual(sut.segmentSkipSetting, .always)

        popoverModel.segmentSkipSetting = .off
        XCTAssertFalse(sut.segmentSkipEnabled)
        cancellable.cancel()
    }

    func testSegmentSkipSettingsPixelFiresOnlyWhenTheModeChanges() {
        let pixelMock = PixelKitMock()
        sut = makeSegmentSkipSUT(flagOn: true, pixelFiring: pixelMock)

        sut.segmentSkipEnabled = true
        sut.segmentSkipSetting = .askToSkip
        sut.segmentSkipSetting = .always
        sut.segmentSkipEnabled = false

        XCTAssertEqual(pixelMock.actualFireCalls, [
            ExpectedFireCall(pixel: SegmentSkipPixel.settingsUpdated(.askToSkip), frequency: .dailyAndCount),
            ExpectedFireCall(pixel: SegmentSkipPixel.settingsUpdated(.always), frequency: .dailyAndCount),
            ExpectedFireCall(pixel: SegmentSkipPixel.settingsUpdated(.off), frequency: .dailyAndCount)
        ])
    }

    /// The popover's preferences have no pixel firing, so it passes its own.
    func testSegmentSkipSettingsPixelFiresThroughTheGivenPixelFiring() {
        let pixelMock = PixelKitMock()
        sut = makeSegmentSkipSUT(flagOn: true)

        sut.setSegmentSkipSetting(.always, pixelFiring: pixelMock)

        XCTAssertEqual(pixelMock.actualFireCalls, [ExpectedFireCall(pixel: SegmentSkipPixel.settingsUpdated(.always), frequency: .dailyAndCount)])
        XCTAssertEqual(SegmentSkipPreferences(store: defaults).setting, .always)
    }

    func testSegmentSkipSettingsPixelNameAndParameters() {
        let pixel = SegmentSkipPixel.settingsUpdated(.always)

        XCTAssertEqual(pixel.name, "adBlocking_segmentSkip_settings_updated_macos")
        XCTAssertEqual(pixel.namePrefix, .none)
        XCTAssertEqual(pixel.parameters, ["segment_skip_status": "skip"])
    }
}

private final class TestAdBlockingAvailability: AdBlockingAvailabilityProviding {
    var isFeatureSupported: Bool = false
    var isEnabledByUser: Bool = false
    var areAdBlockingDefaultsActive: Bool = false
    func shouldShowAnimation(for url: URL) -> Bool { false }
}
