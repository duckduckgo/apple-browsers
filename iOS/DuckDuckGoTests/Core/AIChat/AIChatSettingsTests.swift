//
//  AIChatSettingsTests.swift
//  DuckDuckGo
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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

import XCTest
@testable import AppTelemetry
@testable import EmbeddedPrivacyConfiguration
@testable import DuckDuckGo
import PrivacyConfig
import Combine
import AIChat
@_spi(Testing) import Persistence
@_spi(Testing) import PixelKit

class AIChatSettingsTests: XCTestCase {

    private var mockPrivacyConfigurationManager: PrivacyConfigurationManagerMock!
    private var mockKeyValueStore: KeyValueStoring!
    private var mockNotificationCenter: NotificationCenter!
    private var mockFeatureFlagger: FeatureFlagger!
    private var mockAIChatDebugSettings: MockAIChatDebugSettings!

    override func setUp() {
        super.setUp()
        mockPrivacyConfigurationManager = PrivacyConfigurationManagerMock()
        mockKeyValueStore = MockKeyValueStore()
        mockNotificationCenter = NotificationCenter()
        mockFeatureFlagger = MockFeatureFlagger()
        mockAIChatDebugSettings = MockAIChatDebugSettings()
    }

    override func tearDown() {
        mockPrivacyConfigurationManager = nil
        mockKeyValueStore = nil
        mockNotificationCenter = nil
        mockFeatureFlagger = nil
        super.tearDown()
    }

    func testKeyboardAnimationDefaultsToEnabledRegardlessOfFeatureFlag() {
        let featureFlagger = MockFeatureFlagger(enabledFeatureFlags: [])
        let settings = makeKeyboardAnimationSettings(featureFlagger: featureFlagger)
        XCTAssertTrue(settings.isKeyboardAnimationEnabled)

        featureFlagger.enabledFeatureFlags = [.unifiedToggleInputKeyboardEdgeSweep]
        XCTAssertTrue(settings.isKeyboardAnimationEnabled)
    }

    func testKeyboardAnimationPersistsBothChoicesAcrossInstancesAndFeatureFlagChanges() {
        let featureFlagger = MockFeatureFlagger(enabledFeatureFlags: [.unifiedToggleInputKeyboardEdgeSweep])
        let settings = makeKeyboardAnimationSettings(featureFlagger: featureFlagger)

        for enabled in [false, true] {
            settings.enableKeyboardAnimation(enable: enabled)
            XCTAssertEqual(makeKeyboardAnimationSettings(featureFlagger: featureFlagger).isKeyboardAnimationEnabled, enabled)

            featureFlagger.enabledFeatureFlags = []
            XCTAssertEqual(settings.isKeyboardAnimationEnabled, enabled)
            XCTAssertEqual(makeKeyboardAnimationSettings(featureFlagger: featureFlagger).isKeyboardAnimationEnabled, enabled)

            featureFlagger.enabledFeatureFlags = [.unifiedToggleInputKeyboardEdgeSweep]
            XCTAssertEqual(settings.isKeyboardAnimationEnabled, enabled)
            XCTAssertEqual(makeKeyboardAnimationSettings(featureFlagger: featureFlagger).isKeyboardAnimationEnabled, enabled)
        }
    }

    func testKeyboardAnimationChangesPostSettingsNotification() {
        let settings = makeKeyboardAnimationSettings(featureFlagger: MockFeatureFlagger(enabledFeatureFlags: []))
        let notification = expectation(description: "Keyboard animation setting changes are published")
        notification.expectedFulfillmentCount = 2
        let observer = mockNotificationCenter.addObserver(forName: .aiChatSettingsChanged, object: nil, queue: nil) { _ in
            notification.fulfill()
        }
        defer { mockNotificationCenter.removeObserver(observer) }

        settings.enableKeyboardAnimation(enable: false)
        settings.enableKeyboardAnimation(enable: true)

        waitForExpectations(timeout: 1)
    }

    func testDisablingKeyboardAnimationFiresDailyAndCountPixel() throws {
        let pixelFiring = PixelKitMock()
        let settings = makeKeyboardAnimationSettings(featureFlagger: mockFeatureFlagger, pixelFiring: pixelFiring)

        settings.enableKeyboardAnimation(enable: false)

        XCTAssertEqual(pixelFiring.actualFireCalls.count, 1)
        let call = try XCTUnwrap(pixelFiring.actualFireCalls.first)
        XCTAssertEqual(call.pixel as? DuckAIKeyboardAnimationPixel, .disabled)
        XCTAssertEqual(call.pixel.name, "aichat_settings_keyboard_animation_disabled")
        XCTAssertNil(call.pixel.parameters)
        XCTAssertEqual(call.frequency, .dailyAndCount)
        XCTAssertNil(call.additionalParameters)
    }

    func testEnablingKeyboardAnimationAndRepeatedDisablingDoNotFirePixels() {
        let pixelFiring = PixelKitMock()
        let settings = makeKeyboardAnimationSettings(featureFlagger: mockFeatureFlagger, pixelFiring: pixelFiring)

        settings.enableKeyboardAnimation(enable: true)
        XCTAssertTrue(pixelFiring.actualFireCalls.isEmpty)

        settings.enableKeyboardAnimation(enable: false)
        settings.enableKeyboardAnimation(enable: false)
        XCTAssertEqual(pixelFiring.actualFireCalls.count, 1)

        settings.enableKeyboardAnimation(enable: true)
        XCTAssertEqual(pixelFiring.actualFireCalls.count, 1)

        settings.enableKeyboardAnimation(enable: false)
        XCTAssertEqual(pixelFiring.actualFireCalls, [
            ExpectedFireCall(pixel: DuckAIKeyboardAnimationPixel.disabled, frequency: .dailyAndCount),
            ExpectedFireCall(pixel: DuckAIKeyboardAnimationPixel.disabled, frequency: .dailyAndCount)
        ])
    }

    private func makeKeyboardAnimationSettings(featureFlagger: FeatureFlagger, pixelFiring: (any PixelKitFiring)? = nil) -> AIChatSettings {
        AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                       debugSettings: mockAIChatDebugSettings,
                       keyValueStore: mockKeyValueStore,
                       notificationCenter: mockNotificationCenter,
                       featureFlagger: featureFlagger,
                       pixelFiring: pixelFiring)
    }

    func testAIChatURLReturnsDefaultWhenRemoteSettingsMissing() {
        let settings = AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                                      debugSettings: mockAIChatDebugSettings,
                                      keyValueStore: mockKeyValueStore,
                                      notificationCenter: mockNotificationCenter)

        (mockPrivacyConfigurationManager.privacyConfig as? PrivacyConfigurationMock)?.settings = [:]

        let expectedURL = URL(string: AIChatSettings.SettingsValue.aiChatURL.defaultValue)!
        XCTAssertEqual(settings.aiChatURL, expectedURL)
    }

    func testAIChatURLReturnsRemoteSettingWhenAvailable() {
        let settings = AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                                      debugSettings: mockAIChatDebugSettings,
                                      keyValueStore: mockKeyValueStore,
                                      notificationCenter: mockNotificationCenter)

        let remoteURL = "https://example.com/ai-chat"
        (mockPrivacyConfigurationManager.privacyConfig as? PrivacyConfigurationMock)?.settings = [
            .aiChat: [AIChatSettings.SettingsValue.aiChatURL.rawValue: remoteURL]
        ]

        XCTAssertEqual(settings.aiChatURL, URL(string: remoteURL))
    }

    func testAIChatURLReturnsOverriddenSettingWhenAvailable() {
        let settings = AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                                      debugSettings: mockAIChatDebugSettings,
                                      keyValueStore: mockKeyValueStore,
                                      notificationCenter: mockNotificationCenter)

        let override = "https://override.com/ai-chat"
        mockAIChatDebugSettings.customURL = override

        XCTAssertEqual(settings.aiChatURL, URL(string: override))
    }

    func testAttachMoreTabsLimitReturnsDefaultWhenRemoteSettingsAreMissing() {
        let settings = AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                                      debugSettings: mockAIChatDebugSettings,
                                      keyValueStore: mockKeyValueStore,
                                      notificationCenter: mockNotificationCenter)

        XCTAssertEqual(settings.aiChatAttachMoreTabsLimit, 3)
    }

    func testAttachMoreTabsLimitReturnsPositiveRemoteValue() {
        (mockPrivacyConfigurationManager.privacyConfig as? PrivacyConfigurationMock)?.subfeatureSettings[
            AIChatSubfeature.contextualAttachMoreTabs.rawValue
        ] = #"{"aiChatAttachMoreTabsLimit":500}"#
        let settings = AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                                      debugSettings: mockAIChatDebugSettings,
                                      keyValueStore: mockKeyValueStore,
                                      notificationCenter: mockNotificationCenter)

        XCTAssertEqual(settings.aiChatAttachMoreTabsLimit, 500)
    }

    func testAttachMoreTabsLimitReturnsDefaultForNonPositiveRemoteValues() {
        let privacyConfiguration = mockPrivacyConfigurationManager.privacyConfig as? PrivacyConfigurationMock
        let settings = AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                                      debugSettings: mockAIChatDebugSettings,
                                      keyValueStore: mockKeyValueStore,
                                      notificationCenter: mockNotificationCenter)

        for limit in [0, -1] {
            privacyConfiguration?.subfeatureSettings[AIChatSubfeature.contextualAttachMoreTabs.rawValue] =
                #"{"aiChatAttachMoreTabsLimit":\#(limit)}"#
            XCTAssertEqual(settings.aiChatAttachMoreTabsLimit, 3)
        }
    }

    func testAttachMoreTabsLimitReturnsDefaultForNullRemoteValue() {
        (mockPrivacyConfigurationManager.privacyConfig as? PrivacyConfigurationMock)?.subfeatureSettings[
            AIChatSubfeature.contextualAttachMoreTabs.rawValue
        ] = #"{"aiChatAttachMoreTabsLimit":null}"#
        let settings = AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                                      debugSettings: mockAIChatDebugSettings,
                                      keyValueStore: mockKeyValueStore,
                                      notificationCenter: mockNotificationCenter)

        XCTAssertEqual(settings.aiChatAttachMoreTabsLimit, 3)
    }

    func testPromotionDateRequiresValidTimestampAndDoesNotAffectTabLimit() throws {
        let settings = AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                                      debugSettings: mockAIChatDebugSettings,
                                      keyValueStore: mockKeyValueStore,
                                      notificationCenter: mockNotificationCenter)
        let config = try XCTUnwrap(mockPrivacyConfigurationManager.privacyConfig as? PrivacyConfigurationMock)
        XCTAssertNil(settings.aiChatAttachMoreTabsPromotionStartDate)
        for value in ["null", "42", "\"invalid\"", "\"2026-09-28\""] {
            config.subfeatureSettings[AIChatSubfeature.contextualAttachMoreTabs.rawValue] =
                "{\"aiChatAttachMoreTabsLimit\":5,\"promotionStartDate\":\(value)}"
            XCTAssertNil(settings.aiChatAttachMoreTabsPromotionStartDate)
            XCTAssertEqual(settings.aiChatAttachMoreTabsLimit, 5)
        }
    }

    func testPromotionDateUpdatesWithoutRecreatingSettingsAndIgnoresInvalidTabLimit() throws {
        let settings = AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                                      debugSettings: mockAIChatDebugSettings,
                                      keyValueStore: mockKeyValueStore,
                                      notificationCenter: mockNotificationCenter)
        let config = try XCTUnwrap(mockPrivacyConfigurationManager.privacyConfig as? PrivacyConfigurationMock)
        config.subfeatureSettings[AIChatSubfeature.contextualAttachMoreTabs.rawValue] =
            #"{"promotionStartDate":"2026-09-28T00:00:00Z","aiChatAttachMoreTabsLimit":"invalid"}"#
        let firstDate = ISO8601DateFormatter().date(from: "2026-09-28T00:00:00Z")
        XCTAssertEqual(settings.aiChatAttachMoreTabsPromotionStartDate, firstDate)
        XCTAssertEqual(settings.aiChatAttachMoreTabsLimit, 3)
        config.subfeatureSettings[AIChatSubfeature.contextualAttachMoreTabs.rawValue] =
            #"{"promotionStartDate":"2026-10-12T00:00:00Z"}"#
        XCTAssertEqual(settings.aiChatAttachMoreTabsPromotionStartDate, firstDate?.addingTimeInterval(14 * 24 * 60 * 60))
        config.subfeatureSettings.removeValue(forKey: AIChatSubfeature.contextualAttachMoreTabs.rawValue)
        XCTAssertNil(settings.aiChatAttachMoreTabsPromotionStartDate)
    }

    func testEnableAIChatBrowsingMenuUserSettings() {
        let settings = AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                                      debugSettings: mockAIChatDebugSettings,
                                      keyValueStore: mockKeyValueStore,
                                      notificationCenter: mockNotificationCenter)

        settings.enableAIChatBrowsingMenuUserSettings(enable: false)
        XCTAssertFalse(settings.isAIChatBrowsingMenuUserSettingsEnabled)

        settings.enableAIChatBrowsingMenuUserSettings(enable: true)
        XCTAssertTrue(settings.isAIChatBrowsingMenuUserSettingsEnabled)
    }

    func testAIChatBrowsingMenuUserSettingsDisabledWhenAIChatIsDisabled() {
        let settings = AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                                      debugSettings: mockAIChatDebugSettings,
                                      keyValueStore: mockKeyValueStore,
                                      notificationCenter: mockNotificationCenter)

        settings.enableAIChatBrowsingMenuUserSettings(enable: true)
        settings.enableAIChat(enable: false)

        XCTAssertFalse(settings.isAIChatBrowsingMenuUserSettingsEnabled)
    }

    func testEnableAIChatAddressBarUserSettings() {
        let settings = AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                                      debugSettings: mockAIChatDebugSettings,
                                      keyValueStore: mockKeyValueStore,
                                      notificationCenter: mockNotificationCenter)

        settings.enableAIChatAddressBarUserSettings(enable: false)
        XCTAssertFalse(settings.isAIChatAddressBarUserSettingsEnabled)

        settings.enableAIChatAddressBarUserSettings(enable: true)
        XCTAssertTrue(settings.isAIChatAddressBarUserSettingsEnabled)
    }

    func testNotificationPostedWhenSettingsChange() {
        let settings = AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                                      debugSettings: mockAIChatDebugSettings,
                                      keyValueStore: mockKeyValueStore,
                                      notificationCenter: mockNotificationCenter)

        let expectation = self.expectation(description: "Notification should be posted")

        let observer = mockNotificationCenter.addObserver(forName: .aiChatSettingsChanged, object: nil, queue: nil) { _ in
            expectation.fulfill()
        }

        settings.enableAIChatBrowsingMenuUserSettings(enable: false)
        waitForExpectations(timeout: 1, handler: nil)
        mockNotificationCenter.removeObserver(observer)
    }

    func testEnableAutomaticContextAttachment_WhenFeatureFlagOn_DefaultsToTrue() {
        // Given
        (mockFeatureFlagger as? MockFeatureFlagger)?.enabledFeatureFlags = [.aiChatAutoAttachContextByDefault]

        let settings = AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                                      debugSettings: mockAIChatDebugSettings,
                                      keyValueStore: mockKeyValueStore,
                                      notificationCenter: mockNotificationCenter,
                                      featureFlagger: mockFeatureFlagger)

        // Then
        XCTAssertTrue(settings.isAutomaticContextAttachmentEnabled)

        // When
        settings.enableAutomaticContextAttachment(enable: false)

        // Then
        XCTAssertFalse(settings.isAutomaticContextAttachmentEnabled)

        // When
        settings.enableAutomaticContextAttachment(enable: true)

        // Then
        XCTAssertTrue(settings.isAutomaticContextAttachmentEnabled)
    }

    func testEnableAutomaticContextAttachment_WhenFeatureFlagOff_DefaultsToFalse() {
        // Given
        (mockFeatureFlagger as? MockFeatureFlagger)?.enabledFeatureFlags = []

        let settings = AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                                      debugSettings: mockAIChatDebugSettings,
                                      keyValueStore: mockKeyValueStore,
                                      notificationCenter: mockNotificationCenter,
                                      featureFlagger: mockFeatureFlagger)

        // Then
        XCTAssertFalse(settings.isAutomaticContextAttachmentEnabled)

        // When
        settings.enableAutomaticContextAttachment(enable: true)

        // Then
        XCTAssertTrue(settings.isAutomaticContextAttachmentEnabled)
    }

    // MARK: - Tab Bar shortcut (iPad Duck.ai chrome)

    func testIsAIChatTabBarUserSettingsEnabled_returnsTrueByDefault_whenAIChatIsEnabled() {
        let settings = AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                                      debugSettings: mockAIChatDebugSettings,
                                      keyValueStore: mockKeyValueStore,
                                      notificationCenter: mockNotificationCenter,
                                      featureFlagger: mockFeatureFlagger)
        // Pin the AI Chat global gate explicitly so the test only depends on
        // showAIChatTabBarDefaultValue, not the isAIChatEnabled default.
        settings.enableAIChat(enable: true)

        XCTAssertTrue(settings.isAIChatTabBarUserSettingsEnabled)
    }

    func testEnableAIChatTabBarUserSettings_persistsValue() {
        let settings = AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                                      debugSettings: mockAIChatDebugSettings,
                                      keyValueStore: mockKeyValueStore,
                                      notificationCenter: mockNotificationCenter,
                                      featureFlagger: mockFeatureFlagger)

        settings.enableAIChatTabBarUserSettings(enable: false)
        XCTAssertFalse(settings.isAIChatTabBarUserSettingsEnabled)

        settings.enableAIChatTabBarUserSettings(enable: true)
        XCTAssertTrue(settings.isAIChatTabBarUserSettingsEnabled)
    }

    func testIsAIChatTabBarUserSettingsEnabled_returnsFalse_whenAIChatGloballyDisabled() {
        let settings = AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                                      debugSettings: mockAIChatDebugSettings,
                                      keyValueStore: mockKeyValueStore,
                                      notificationCenter: mockNotificationCenter,
                                      featureFlagger: mockFeatureFlagger)
        settings.enableAIChatTabBarUserSettings(enable: true)
        settings.enableAIChat(enable: false)

        XCTAssertFalse(settings.isAIChatTabBarUserSettingsEnabled)
    }

    func testEnableAIChatTabBarUserSettings_postsNotification() {
        let settings = AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                                      debugSettings: mockAIChatDebugSettings,
                                      keyValueStore: mockKeyValueStore,
                                      notificationCenter: mockNotificationCenter,
                                      featureFlagger: mockFeatureFlagger)

        let expectation = self.expectation(description: "Notification posted on Tab Bar setting change")
        let observer = mockNotificationCenter.addObserver(forName: .aiChatSettingsChanged, object: nil, queue: nil) { _ in
            expectation.fulfill()
        }

        settings.enableAIChatTabBarUserSettings(enable: false)
        waitForExpectations(timeout: 1, handler: nil)
        mockNotificationCenter.removeObserver(observer)
    }

    func testHidingBothTabBarHalves_turnsTabBarToggleOff() {
        let settings = AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                                      debugSettings: mockAIChatDebugSettings,
                                      keyValueStore: mockKeyValueStore,
                                      notificationCenter: mockNotificationCenter,
                                      featureFlagger: mockFeatureFlagger)
        settings.enableAIChat(enable: true)

        // Hiding one half leaves the master toggle on.
        settings.setAIChatTabBarDuckAIButtonVisible(false)
        XCTAssertTrue(settings.isAIChatTabBarUserSettingsEnabled)

        // Hiding the second half (both now hidden) turns the master toggle off.
        settings.setAIChatTabBarContextualSheetButtonVisible(false)
        XCTAssertFalse(settings.isAIChatTabBarUserSettingsEnabled)
    }

    func testReEnablingTabBarShortcut_restoresBothHalves() {
        let settings = AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                                      debugSettings: mockAIChatDebugSettings,
                                      keyValueStore: mockKeyValueStore,
                                      notificationCenter: mockNotificationCenter,
                                      featureFlagger: mockFeatureFlagger)
        settings.enableAIChat(enable: true)
        settings.setAIChatTabBarDuckAIButtonVisible(false)
        settings.setAIChatTabBarContextualSheetButtonVisible(false)
        XCTAssertFalse(settings.isAIChatTabBarUserSettingsEnabled)

        settings.enableAIChatTabBarUserSettings(enable: true)
        XCTAssertTrue(settings.isAIChatTabBarUserSettingsEnabled)
        XCTAssertTrue(settings.isAIChatTabBarDuckAIButtonVisible)
        XCTAssertTrue(settings.isAIChatTabBarContextualSheetButtonVisible)
    }

    // MARK: - DuckAIChromeShortcutVisibility

    func testDuckAIChromeShortcutVisibility_settingsRowVisible_onIPad_whenFlagOn() {
        let flagger = MockFeatureFlagger(enabledFeatureFlags: [.aiChatChromeShortcutIPad])
        XCTAssertTrue(DuckAIChromeShortcutVisibility.isSettingsRowVisible(isIPad: true, featureFlagger: flagger))
    }

    func testDuckAIChromeShortcutVisibility_settingsRowHidden_onIPhone_evenWhenFlagOn() {
        let flagger = MockFeatureFlagger(enabledFeatureFlags: [.aiChatChromeShortcutIPad])
        XCTAssertFalse(DuckAIChromeShortcutVisibility.isSettingsRowVisible(isIPad: false, featureFlagger: flagger))
    }

    func testDuckAIChromeShortcutVisibility_settingsRowHidden_onIPad_whenFlagOff() {
        let flagger = MockFeatureFlagger(enabledFeatureFlags: [])
        XCTAssertFalse(DuckAIChromeShortcutVisibility.isSettingsRowVisible(isIPad: true, featureFlagger: flagger))
    }

    func testDuckAIChromeShortcutVisibility_settingsRowHidden_onIPhone_whenFlagOff() {
        let flagger = MockFeatureFlagger(enabledFeatureFlags: [])
        XCTAssertFalse(DuckAIChromeShortcutVisibility.isSettingsRowVisible(isIPad: false, featureFlagger: flagger))
    }

    func testDuckAIChromeShortcutVisibility_chromeButtonVisible_whenFlagOn_andSettingOn() {
        let flagger = MockFeatureFlagger(enabledFeatureFlags: [.aiChatChromeShortcutIPad])
        XCTAssertTrue(DuckAIChromeShortcutVisibility.isChromeButtonVisible(
            featureFlagger: flagger,
            isTabBarShortcutEnabled: true,
            isDuckAIButtonVisible: true,
            isContextualSheetButtonVisible: true
        ))
    }

    func testDuckAIChromeShortcutVisibility_chromeButtonHidden_whenFlagOff() {
        let flagger = MockFeatureFlagger(enabledFeatureFlags: [])
        XCTAssertFalse(DuckAIChromeShortcutVisibility.isChromeButtonVisible(
            featureFlagger: flagger,
            isTabBarShortcutEnabled: true,
            isDuckAIButtonVisible: true,
            isContextualSheetButtonVisible: true
        ))
    }

    func testDuckAIChromeShortcutVisibility_chromeButtonHidden_whenSettingOff() {
        let flagger = MockFeatureFlagger(enabledFeatureFlags: [.aiChatChromeShortcutIPad])
        XCTAssertFalse(DuckAIChromeShortcutVisibility.isChromeButtonVisible(
            featureFlagger: flagger,
            isTabBarShortcutEnabled: false,
            isDuckAIButtonVisible: true,
            isContextualSheetButtonVisible: true
        ))
    }

    // MARK: - DuckAIChromeShortcutVisibility — Address Bar row / button

    func testDuckAIChromeShortcutVisibility_addressBarRowHidden_whenTabBarRowIsShown() {
        let flagger = MockFeatureFlagger(enabledFeatureFlags: [.aiChatChromeShortcutIPad])
        XCTAssertFalse(DuckAIChromeShortcutVisibility.isAddressBarRowVisible(isIPad: true, featureFlagger: flagger))
    }

    func testDuckAIChromeShortcutVisibility_addressBarRowVisible_onIPhone_evenWhenFlagOn() {
        let flagger = MockFeatureFlagger(enabledFeatureFlags: [.aiChatChromeShortcutIPad])
        XCTAssertTrue(DuckAIChromeShortcutVisibility.isAddressBarRowVisible(isIPad: false, featureFlagger: flagger))
    }

    func testDuckAIChromeShortcutVisibility_addressBarRowVisible_onIPad_whenFlagOff() {
        let flagger = MockFeatureFlagger(enabledFeatureFlags: [])
        XCTAssertTrue(DuckAIChromeShortcutVisibility.isAddressBarRowVisible(isIPad: true, featureFlagger: flagger))
    }

    func testDuckAIChromeShortcutVisibility_addressBarButtonHidden_onIPad_atLargeWidth() {
        XCTAssertFalse(DuckAIChromeShortcutVisibility.isAddressBarButtonVisibleOnIPad(
            isLargeWidth: true,
            isTabBarShortcutEnabled: true
        ))
    }

    func testDuckAIChromeShortcutVisibility_addressBarButtonVisible_onIPad_atNarrowWidth_whenSettingOn() {
        XCTAssertTrue(DuckAIChromeShortcutVisibility.isAddressBarButtonVisibleOnIPad(
            isLargeWidth: false,
            isTabBarShortcutEnabled: true
        ))
    }

    func testDuckAIChromeShortcutVisibility_addressBarButtonHidden_onIPad_atNarrowWidth_whenSettingOff() {
        XCTAssertFalse(DuckAIChromeShortcutVisibility.isAddressBarButtonVisibleOnIPad(
            isLargeWidth: false,
            isTabBarShortcutEnabled: false
        ))
    }

    // MARK: - Address Bar → Tab Bar migration

    func testMigration_preservesAddressBarOff_asTabBarOff() {
        mockKeyValueStore.set(false, forKey: LegacyAiChatUserDefaultsKeys.showAIChatAddressBarKey)

        let settings = AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                                      debugSettings: mockAIChatDebugSettings,
                                      keyValueStore: mockKeyValueStore,
                                      notificationCenter: mockNotificationCenter,
                                      featureFlagger: mockFeatureFlagger)
        settings.enableAIChat(enable: true)

        XCTAssertFalse(settings.isAIChatTabBarUserSettingsEnabled)
    }

    func testMigration_doesNothing_whenAddressBarWasOn() {
        mockKeyValueStore.set(true, forKey: LegacyAiChatUserDefaultsKeys.showAIChatAddressBarKey)

        let settings = AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                                      debugSettings: mockAIChatDebugSettings,
                                      keyValueStore: mockKeyValueStore,
                                      notificationCenter: mockNotificationCenter,
                                      featureFlagger: mockFeatureFlagger)
        settings.enableAIChat(enable: true)

        // No prior Nav Bar value, no migration override — falls through to default (true).
        XCTAssertTrue(settings.isAIChatTabBarUserSettingsEnabled)
    }

    func testMigration_doesNothing_whenAddressBarValueNeverSet() {
        let settings = AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                                      debugSettings: mockAIChatDebugSettings,
                                      keyValueStore: mockKeyValueStore,
                                      notificationCenter: mockNotificationCenter,
                                      featureFlagger: mockFeatureFlagger)
        settings.enableAIChat(enable: true)

        XCTAssertTrue(settings.isAIChatTabBarUserSettingsEnabled)
    }

    func testMigration_doesNotOverrideExplicitTabBarValue() {
        // User had Address Bar off AND Nav Bar already explicitly set to true — keep Nav Bar.
        mockKeyValueStore.set(false, forKey: LegacyAiChatUserDefaultsKeys.showAIChatAddressBarKey)
        mockKeyValueStore.set(true, forKey: LegacyAiChatUserDefaultsKeys.showAIChatTabBarKey)

        let settings = AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                                      debugSettings: mockAIChatDebugSettings,
                                      keyValueStore: mockKeyValueStore,
                                      notificationCenter: mockNotificationCenter,
                                      featureFlagger: mockFeatureFlagger)
        settings.enableAIChat(enable: true)

        XCTAssertTrue(settings.isAIChatTabBarUserSettingsEnabled)
    }

    func testMigration_isOneShot_subsequentAddressBarToggleDoesNotResetTabBar() {
        mockKeyValueStore.set(false, forKey: LegacyAiChatUserDefaultsKeys.showAIChatAddressBarKey)

        let settings = AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                                      debugSettings: mockAIChatDebugSettings,
                                      keyValueStore: mockKeyValueStore,
                                      notificationCenter: mockNotificationCenter,
                                      featureFlagger: mockFeatureFlagger)
        settings.enableAIChat(enable: true)
        XCTAssertFalse(settings.isAIChatTabBarUserSettingsEnabled)

        // User then turns Nav Bar back on; a new AIChatSettings instance must not re-migrate.
        settings.enableAIChatTabBarUserSettings(enable: true)
        let secondInstance = AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                                            debugSettings: mockAIChatDebugSettings,
                                            keyValueStore: mockKeyValueStore,
                                            notificationCenter: mockNotificationCenter,
                                            featureFlagger: mockFeatureFlagger)
        XCTAssertTrue(secondInstance.isAIChatTabBarUserSettingsEnabled)
    }

    // MARK: - Page summaries model

    private func makePageSummariesSettings() -> AIChatSettings {
        AIChatSettings(privacyConfigurationManager: mockPrivacyConfigurationManager,
                       debugSettings: mockAIChatDebugSettings,
                       keyValueStore: mockKeyValueStore,
                       notificationCenter: mockNotificationCenter,
                       featureFlagger: mockFeatureFlagger)
    }

    func testPageSummariesModelStartsWithDuckAI() {
        XCTAssertEqual(makePageSummariesSettings().pageSummariesModel, .duckAI)
    }

    func testPageSummariesModelIsKeptAcrossInstances() {
        let settings = makePageSummariesSettings()
        settings.pageSummariesModel = .appleIntelligence

        XCTAssertEqual(makePageSummariesSettings().pageSummariesModel, .appleIntelligence)
    }

    func testPageSummariesModelPublisherSendsTheCurrentValueThenChangesFromAnyInstance() {
        let settings = makePageSummariesSettings()
        let other = makePageSummariesSettings()
        var received: [AIChatPageSummariesModel] = []
        let cancellable = settings.pageSummariesModelPublisher.sink { received.append($0) }

        other.pageSummariesModel = .appleIntelligence

        XCTAssertEqual(received, [.duckAI, .appleIntelligence])
        cancellable.cancel()
    }

}

final class MockAIChatDebugSettings: AIChatDebugSettingsHandling {
    var messagePolicyHostname: String?
    var customURL: String?
    var contextualSessionTimerSeconds: Int?
    func reset() {}
    func matchesCustomURL(_ url: URL) -> Bool { false }
}

final class AIChatUserSettingsStoreTests: XCTestCase {

    private let expectedPixelNames: [AIChatUserSettingsStore.Toggle: (on: String, off: String)] = [
        .duckAI: ("m_aichat_settings_enabled", "m_aichat_settings_disabled"),
        .browsingMenu: ("m_aichat_settings_browser_menu_turned_on", "m_aichat_settings_browser_menu_turned_off"),
        .addressBar: ("m_aichat_settings_address_bar_turned_on", "m_aichat_settings_address_bar_turned_off"),
        .searchInput: ("m_aichat_settings_search_input_turned_on", "m_aichat_settings_search_input_turned_off"),
        .voiceSearch: ("m_aichat_settings_voice_turned_on", "m_aichat_settings_voice_turned_off"),
        .tabSwitcher: ("m_aichat_settings_tab_manager_turned_on", "m_aichat_settings_tab_manager_turned_off"),
        .chatSuggestions: ("m_aichat_settings_chat_suggestions_turned_on", "m_aichat_settings_chat_suggestions_turned_off"),
        .automaticContextAttachment: ("m_aichat_settings_auto_context_enabled", "m_aichat_settings_auto_context_disabled"),
    ]

    func testEachToggleFiresItsDailyAndCountPixel() throws {
        for toggle in AIChatUserSettingsStore.Toggle.allCases {
            let expected = try XCTUnwrap(expectedPixelNames[toggle])
            let pixelFiring = PixelKitMock()
            let store = AIChatUserSettingsStore(keyValueStore: MockKeyValueStore(), pixelFiring: { pixelFiring })

            store.set(toggle, isOn: true)
            store.set(toggle, isOn: false)

            XCTAssertEqual(pixelFiring.actualFireCalls.map(\.pixel.name), [expected.on, expected.off], "\(toggle)")
            XCTAssertEqual(pixelFiring.actualFireCalls.map(\.frequency), [.dailyAndCount, .dailyAndCount], "\(toggle)")
        }
    }

    func testEachToggleIsReadBackByAIChatSettingsAndPostsChange() {
        let reads: [AIChatUserSettingsStore.Toggle: (AIChatSettings) -> Bool] = [
            .duckAI: \.isAIChatEnabled,
            .browsingMenu: \.isAIChatBrowsingMenuUserSettingsEnabled,
            .addressBar: \.isAIChatAddressBarUserSettingsEnabled,
            .searchInput: \.isAIChatSearchInputUserSettingsEnabled,
            .voiceSearch: \.isAIChatVoiceSearchUserSettingsEnabled,
            .tabSwitcher: \.isAIChatTabSwitcherUserSettingsEnabled,
            .chatSuggestions: \.isChatSuggestionsEnabled,
            .automaticContextAttachment: \.isAutomaticContextAttachmentEnabled,
        ]
        for toggle in AIChatUserSettingsStore.Toggle.allCases {
            for isOn in [false, true] {
                let keyValueStore = MockKeyValueStore()
                let notificationCenter = NotificationCenter()
                let store = AIChatUserSettingsStore(keyValueStore: keyValueStore, notificationCenter: notificationCenter, pixelFiring: { nil })
                expectation(forNotification: .aiChatSettingsChanged, object: nil, notificationCenter: notificationCenter)

                store.set(toggle, isOn: isOn)

                waitForExpectations(timeout: 1)
                let settings = makeSettings(keyValueStore: keyValueStore)
                XCTAssertEqual(reads[toggle]?(settings), isOn, "\(toggle) \(isOn)")
            }
        }
    }

    func testDefaultOmnibarModeIsReadBackAndFiresPixelWithValue() {
        let keyValueStore = MockKeyValueStore()
        let pixelFiring = PixelKitMock()
        let store = AIChatUserSettingsStore(keyValueStore: keyValueStore, pixelFiring: { pixelFiring })

        store.setDefaultOmnibarMode(.duckAI)

        XCTAssertEqual(makeSettings(keyValueStore: keyValueStore).defaultOmnibarMode, .duckAI)
        XCTAssertEqual(pixelFiring.actualFireCalls, [
            ExpectedFireCall(pixel: Pixel.Event.aiChatSettingsDefaultTogglePositionChanged,
                             frequency: .dailyAndCount,
                             additionalParameters: ["value": "duckAI"])
        ])
    }

    func testAIChatSettingsSettersWriteThroughTheStore() {
        let keyValueStore = MockKeyValueStore()
        let settings = makeSettings(keyValueStore: keyValueStore)

        settings.enableAIChat(enable: true)
        settings.enableAIChatAddressBarUserSettings(enable: false)
        settings.enableAutomaticContextAttachment(enable: true)
        settings.setDefaultOmnibarMode(.duckAI)
        settings.pageSummariesModel = .appleIntelligence

        let reloaded = makeSettings(keyValueStore: keyValueStore)
        XCTAssertTrue(reloaded.isAIChatEnabled)
        XCTAssertFalse(reloaded.isAIChatAddressBarUserSettingsEnabled)
        XCTAssertTrue(reloaded.isAutomaticContextAttachmentEnabled)
        XCTAssertEqual(reloaded.defaultOmnibarMode, .duckAI)
        XCTAssertEqual(reloaded.pageSummariesModel, .appleIntelligence)
    }

    private func makeSettings(keyValueStore: KeyValueStoring) -> AIChatSettings {
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.enabledFeatureFlags = [.aiChatOmnibarDefaultPosition]
        return AIChatSettings(privacyConfigurationManager: PrivacyConfigurationManagerMock(),
                              debugSettings: MockAIChatDebugSettings(),
                              keyValueStore: keyValueStore,
                              notificationCenter: NotificationCenter(),
                              featureFlagger: featureFlagger,
                              pixelFiring: nil)
    }
}
