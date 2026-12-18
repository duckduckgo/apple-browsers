//
//  LargeOmniBarStateTests.swift
//  DuckDuckGo
//
//  Copyright © 2020 DuckDuckGo. All rights reserved.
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

import FeatureFlags_iOS
import Foundation
@_spi(Testing) import Persistence
import UIKit
import XCTest
@testable import Core
@testable import DuckDuckGo

class LargeOmniBarStateTests: XCTestCase {

    let enabledVoiceSearchHelper = MockVoiceSearchHelper(isSpeechRecognizerAvailable: true)
    let disabledVoiceSearchHelper = MockVoiceSearchHelper(isSpeechRecognizerAvailable: false)
    var mockFeatureFlagger: MockFeatureFlagger!
    var mockAIChatSettingsEnabled = MockAIChatSettingsProvider(isAIChatEnabled: true,
                                                               isAIChatAddressBarUserSettingsEnabled: true,
                                                               isAIChatBrowsingMenuUserSettingsEnabled: true,
                                                               isAIChatBrowsingMenubarShortcutFeatureEnabled: true,
                                                               isAIChatAddressBarShortcutFeatureEnabled: true,
                                                               isAIChatVoiceSearchUserSettingsEnabled: true,
                                                               isAIChatTabSwitcherUserSettingsEnabled: true,
                                                               isAIChatSearchInputUserSettingsEnabled: true)

    override func setUp() {
        super.setUp()
        mockFeatureFlagger = MockFeatureFlagger(enabledFeatureFlags: [])
    }

    override func tearDown() {
        mockFeatureFlagger = nil
        super.tearDown()
    }
    
    func testWhenBrowsingStateThenIsBrowsingIsTrue() {
        let dependencies = MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger)

        XCTAssertTrue(LargeOmniBarState.BrowsingNonEditingState(dependencies: dependencies, isLoading: false).isBrowsing)
        XCTAssertTrue(LargeOmniBarState.BrowsingTextEditingState(dependencies: dependencies, isLoading: false).isBrowsing)
        XCTAssertTrue(LargeOmniBarState.BrowsingEmptyEditingState(dependencies: dependencies, isLoading: false).isBrowsing)
        XCTAssertFalse(LargeOmniBarState.HomeNonEditingState(dependencies: dependencies, isLoading: false).isBrowsing)
        XCTAssertFalse(LargeOmniBarState.HomeTextEditingState(dependencies: dependencies, isLoading: false).isBrowsing)
        XCTAssertFalse(SmallOmniBarState.HomeEmptyEditingState(dependencies: dependencies, isLoading: false).isBrowsing)

    }

    func testWhenLargeEditingThenShowSearchLoupe() {
        let testee = LargeOmniBarState.BrowsingTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertFalse(testee.showSearchLoupe)

        let testee2 = LargeOmniBarState.BrowsingTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertFalse(testee2.showSearchLoupe)
    }

    func testWhenInHomeEmptyEditingStateWithoutVoiceSearchThenCorrectButtonsAreShown() {
        let testee = LargeOmniBarState.HomeEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)

        XCTAssertFalse(testee.showBackground)
        XCTAssertFalse(testee.showPrivacyIcon)
        XCTAssertFalse(testee.showClear)
        XCTAssertTrue(testee.showMenu)
        XCTAssertFalse(testee.showSettings)
        XCTAssertFalse(testee.showCancel)
        XCTAssertTrue(testee.showSearchLoupe)
        XCTAssertFalse(testee.showVoiceSearch)
        XCTAssertFalse(testee.showAbort)
        XCTAssertFalse(testee.showRefresh)
        XCTAssertFalse(testee.showAIChatButton)
        XCTAssertTrue(testee.hasLargeWidth)
        XCTAssertTrue(testee.showBackButton)
        XCTAssertTrue(testee.showForwardButton)
        XCTAssertTrue(testee.showBookmarksButton)
    }

    func testWhenInHomeEmptyEditingStateWithVoiceSearchWithAIChatEnabledThenCorrectButtonsAreShown() {
        let testee = LargeOmniBarState.HomeEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger, aiChatSettings: mockAIChatSettingsEnabled), isLoading: false)

        XCTAssertFalse(testee.showBackground)
        XCTAssertFalse(testee.showPrivacyIcon)
        XCTAssertFalse(testee.showClear)
        XCTAssertTrue(testee.showMenu)
        XCTAssertFalse(testee.showSettings)
        XCTAssertFalse(testee.showCancel)
        XCTAssertFalse(testee.showSearchLoupe)
        XCTAssertTrue(testee.showVoiceSearch)
        XCTAssertFalse(testee.showAbort)
        XCTAssertFalse(testee.showRefresh)
        XCTAssertTrue(testee.showAIChatButton)
        XCTAssertTrue(testee.hasLargeWidth)
        XCTAssertTrue(testee.showBackButton)
        XCTAssertTrue(testee.showForwardButton)
        XCTAssertTrue(testee.showBookmarksButton)
    }

    func testWhenInHomeEmptyEditingStateWithoutVoiceSearchWithAIChatEnabledThenCorrectButtonsAreShown() {
        let testee = LargeOmniBarState.HomeEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger, aiChatSettings: mockAIChatSettingsEnabled), isLoading: false)

        XCTAssertFalse(testee.showBackground)
        XCTAssertFalse(testee.showPrivacyIcon)
        XCTAssertFalse(testee.showClear)
        XCTAssertTrue(testee.showMenu)
        XCTAssertFalse(testee.showSettings)
        XCTAssertFalse(testee.showCancel)
        XCTAssertTrue(testee.showSearchLoupe)
        XCTAssertFalse(testee.showVoiceSearch)
        XCTAssertFalse(testee.showAbort)
        XCTAssertFalse(testee.showRefresh)
        XCTAssertTrue(testee.showAIChatButton)
        XCTAssertTrue(testee.hasLargeWidth)
        XCTAssertTrue(testee.showBackButton)
        XCTAssertTrue(testee.showForwardButton)
        XCTAssertTrue(testee.showBookmarksButton)
    }

    func testWhenInHomeEmptyEditingStateWithVoiceSearchThenCorrectButtonsAreShown() {
        let testee = LargeOmniBarState.HomeEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)

        XCTAssertFalse(testee.showBackground)
        XCTAssertFalse(testee.showPrivacyIcon)
        XCTAssertFalse(testee.showClear)
        XCTAssertTrue(testee.showMenu)
        XCTAssertFalse(testee.showSettings)
        XCTAssertFalse(testee.showCancel)
        XCTAssertFalse(testee.showSearchLoupe)
        XCTAssertTrue(testee.showVoiceSearch)
        XCTAssertFalse(testee.showAbort)
        XCTAssertFalse(testee.showRefresh)
        XCTAssertFalse(testee.showAIChatButton)
        XCTAssertTrue(testee.hasLargeWidth)
        XCTAssertTrue(testee.showBackButton)
        XCTAssertTrue(testee.showForwardButton)
        XCTAssertTrue(testee.showBookmarksButton)
    }

    func testWhenEnteringHomeEmptyEditingStateThenTextIsCleared() {
        let testee = LargeOmniBarState.HomeEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertTrue(testee.clearTextOnStart)
    }

    func testWhenInHomeEmptyEditingStateThenEditingStartedMaintainsState() {
        let testee = LargeOmniBarState.HomeEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onEditingStartedState.name, LargeOmniBarState.HomeEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInHomeEmptyEditingStateThenEditingStoppedTrainsitionsToNonEditingState() {
        let testee = LargeOmniBarState.HomeEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onEditingStoppedState.name, LargeOmniBarState.HomeNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInHomeEmptyEditingStateThenEnteringTextTransitionsToTextEditingState() {
        let testee = LargeOmniBarState.HomeEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onTextEnteredState.name, LargeOmniBarState.HomeTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInHomeEmptyEditingStateThenClearingTextMaintainsState() {
        let testee = LargeOmniBarState.HomeEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onTextClearedState.name, LargeOmniBarState.HomeEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInHomeEmptyEditingStateThenBrowsingStartedTransitionsToBrowsingNonEditingState() {
        let testee = LargeOmniBarState.HomeEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onBrowsingStartedState.name, LargeOmniBarState.BrowsingNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInHomeEmptyEditingStateThenBrowsingStoppedMaintainsState() {
        let testee = LargeOmniBarState.HomeEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onBrowsingStoppedState.name, LargeOmniBarState.HomeEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInHomeTextEditingStateWithoutVoiceSearchThenCorrectButtonsAreShown() {
        let testee = LargeOmniBarState.HomeTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)

        XCTAssertFalse(testee.showBackground)
        XCTAssertFalse(testee.showPrivacyIcon)
        XCTAssertTrue(testee.showClear)
        XCTAssertTrue(testee.showMenu)
        XCTAssertFalse(testee.showSettings)
        XCTAssertFalse(testee.showCancel)
        XCTAssertTrue(testee.showSearchLoupe)
        XCTAssertFalse(testee.showVoiceSearch)
        XCTAssertFalse(testee.showAbort)
        XCTAssertFalse(testee.showRefresh)

        XCTAssertTrue(testee.hasLargeWidth)
        XCTAssertTrue(testee.showBackButton)
        XCTAssertTrue(testee.showForwardButton)
        XCTAssertTrue(testee.showBookmarksButton)
        XCTAssertFalse(testee.showAIChatButton)
    }

    func testWhenInHomeTextEditingStateWithVoiceSearchThenCorrectButtonsAreShown() {
        let testee = LargeOmniBarState.HomeTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)

        XCTAssertFalse(testee.showBackground)
        XCTAssertFalse(testee.showPrivacyIcon)
        XCTAssertTrue(testee.showClear)
        XCTAssertTrue(testee.showMenu)
        XCTAssertFalse(testee.showSettings)
        XCTAssertFalse(testee.showCancel)
        XCTAssertFalse(testee.showSearchLoupe)
        XCTAssertTrue(testee.showVoiceSearch)
        XCTAssertFalse(testee.showAbort)
        XCTAssertFalse(testee.showRefresh)
        XCTAssertTrue(testee.hasLargeWidth)
        XCTAssertTrue(testee.showBackButton)
        XCTAssertTrue(testee.showForwardButton)
        XCTAssertTrue(testee.showBookmarksButton)
        XCTAssertFalse(testee.showAIChatButton)
    }
    func testWhenEnteringHomeTextEditingStateThenTextIsNotCleared() {
        let testee = LargeOmniBarState.HomeTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertFalse(testee.clearTextOnStart)
    }

    func testWhenInHomeTextEditingStateThenEditingStartedMaintainsState() {
        let testee = LargeOmniBarState.HomeTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onEditingStartedState.name, LargeOmniBarState.HomeTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInHomeTextEditingStateThenEditingStoppedTrainsitionsToNonEditingState() {
        let testee = LargeOmniBarState.HomeTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onEditingStoppedState.name, LargeOmniBarState.HomeNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInHomeTextEditingStateThenEnteringTextMaintainstState() {
        let testee = LargeOmniBarState.HomeTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onTextEnteredState.name, LargeOmniBarState.HomeTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInHomeTextEditingStateThenClearingTextTransitionsToEmptyEditingState() {
        let testee = LargeOmniBarState.HomeTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onTextClearedState.name, LargeOmniBarState.HomeEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInHomeTextEditingStateThenBrowsingStartedTransitionsToBrowsingNonEditingState() {
        let testee = LargeOmniBarState.HomeTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onBrowsingStartedState.name, LargeOmniBarState.BrowsingNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInHomeTextEditingStateThenBrowsingStoppedTransitionsToHomeTextEditingState() {
        let testee = LargeOmniBarState.HomeTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onBrowsingStoppedState.name, LargeOmniBarState.HomeEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInHomeNonEditingStateWithVoiceSearchThenCorrectButtonsAreShown() {
        let testee = LargeOmniBarState.HomeNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertTrue(testee.showBackground)
        XCTAssertFalse(testee.showPrivacyIcon)
        XCTAssertFalse(testee.showClear)
        XCTAssertTrue(testee.showMenu)
        XCTAssertFalse(testee.showSettings)
        XCTAssertFalse(testee.showCancel)
        XCTAssertTrue(testee.showSearchLoupe)
        XCTAssertTrue(testee.showVoiceSearch)
        XCTAssertFalse(testee.showAbort)
        XCTAssertFalse(testee.showRefresh)
        XCTAssertFalse(testee.showCustomizableButton)

        XCTAssertTrue(testee.hasLargeWidth)
        XCTAssertTrue(testee.showBackButton)
        XCTAssertTrue(testee.showForwardButton)
        XCTAssertTrue(testee.showBookmarksButton)
        XCTAssertFalse(testee.showAIChatButton)
    }

    func testWhenInHomeNonEditingStateWithoutVoiceSearchThenCorrectButtonsAreShown() {
        let testee = LargeOmniBarState.HomeNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertTrue(testee.showBackground)
        XCTAssertFalse(testee.showPrivacyIcon)
        XCTAssertFalse(testee.showClear)
        XCTAssertTrue(testee.showMenu)
        XCTAssertFalse(testee.showSettings)
        XCTAssertFalse(testee.showCancel)
        XCTAssertTrue(testee.showSearchLoupe)
        XCTAssertFalse(testee.showVoiceSearch)
        XCTAssertFalse(testee.showAbort)
        XCTAssertFalse(testee.showRefresh)
        XCTAssertFalse(testee.showCustomizableButton)

        XCTAssertTrue(testee.hasLargeWidth)
        XCTAssertTrue(testee.showBackButton)
        XCTAssertTrue(testee.showForwardButton)
        XCTAssertTrue(testee.showBookmarksButton)
        XCTAssertFalse(testee.showAIChatButton)
    }

    func testWhenEnteringHomeNonEditingStateThenTextIsCleared() {
        let testee = LargeOmniBarState.HomeNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertTrue(testee.clearTextOnStart)
    }

    func testWhenCustomizeNTPIconsIsEnabledAndButtonDoesNotRequireWebPageThenHomeNonEditingStateShowsCustomizableButton() {
        mockFeatureFlagger.enabledFeatureFlags = [.customizeNTPIcons]
        let mobileCustomization = MobileCustomization(keyValueStore: MockThrowingKeyValueStore(), isPad: false)
        var customizationState = mobileCustomization.state
        customizationState.currentAddressBarButton = .home
        mobileCustomization.persist(customizationState)
        let testee = LargeOmniBarState.HomeNonEditingState(
            dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper,
                                                featureFlagger: mockFeatureFlagger,
                                                mobileCustomization: mobileCustomization),
            isLoading: false)

        XCTAssertTrue(testee.showCustomizableButton)
    }

    func testWhenCustomizeNTPIconsIsEnabledAndButtonRequiresWebPageThenHomeNonEditingStateHidesCustomizableButton() {
        mockFeatureFlagger.enabledFeatureFlags = [.customizeNTPIcons]
        let mobileCustomization = MobileCustomization(keyValueStore: MockThrowingKeyValueStore(), isPad: false)
        let testee = LargeOmniBarState.HomeNonEditingState(
            dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper,
                                                featureFlagger: mockFeatureFlagger,
                                                mobileCustomization: mobileCustomization),
            isLoading: false)

        XCTAssertFalse(testee.showCustomizableButton)
    }

    func testWhenInHomeNonEditingStateThenEditingStartedTransitionsToEmptyEditingState() {
        let testee = LargeOmniBarState.HomeNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onEditingStartedState.name, LargeOmniBarState.HomeEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInHomeNonEditingStateThenEditingStoppedMaintainsState() {
        let testee = LargeOmniBarState.HomeNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onEditingStoppedState.name, LargeOmniBarState.HomeNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInHomeNonEditingStateThenEnteringTextTransitionsToTextEditingState() {
        let testee = LargeOmniBarState.HomeNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onTextEnteredState.name, LargeOmniBarState.HomeTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInHomeNonEditingStateThenClearingTextTransitionsToEmptyEditingState() {
        let testee = LargeOmniBarState.HomeNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onTextClearedState.name, LargeOmniBarState.HomeEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInHomeNonEditingStateThenBrowsingStartedTransitionsToBrowsingNonEditingState() {
        let testee = LargeOmniBarState.HomeNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onBrowsingStartedState.name, LargeOmniBarState.BrowsingNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInHomeNonEditingStateThenBrowsingStoppedTransitionsToHomeNonEditingState() {
        let testee = LargeOmniBarState.HomeNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onBrowsingStoppedState.name, LargeOmniBarState.HomeNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInBrowserEmptyEditingStateWithoutVoiceSearchThenCorrectButtonsAreShown() {
        let testee = LargeOmniBarState.BrowsingEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertFalse(testee.showBackground)
        XCTAssertFalse(testee.showPrivacyIcon)
        XCTAssertFalse(testee.showClear)
        XCTAssertTrue(testee.showMenu)
        XCTAssertFalse(testee.showSettings)
        XCTAssertFalse(testee.showCancel)
        XCTAssertTrue(testee.showSearchLoupe)
        XCTAssertFalse(testee.showVoiceSearch)
        XCTAssertFalse(testee.showAbort)
        XCTAssertFalse(testee.showRefresh)

        XCTAssertTrue(testee.hasLargeWidth)
        XCTAssertTrue(testee.showBackButton)
        XCTAssertTrue(testee.showForwardButton)
        XCTAssertTrue(testee.showBookmarksButton)
        XCTAssertFalse(testee.showAIChatButton)
    }

    func testWhenInBrowserEmptyEditingStateWithVoiceSearchThenCorrectButtonsAreShown() {
        let testee = LargeOmniBarState.BrowsingEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertFalse(testee.showBackground)
        XCTAssertFalse(testee.showPrivacyIcon)
        XCTAssertFalse(testee.showClear)
        XCTAssertTrue(testee.showMenu)
        XCTAssertFalse(testee.showSettings)
        XCTAssertFalse(testee.showCancel)
        XCTAssertFalse(testee.showSearchLoupe)
        XCTAssertTrue(testee.showVoiceSearch)
        XCTAssertFalse(testee.showAbort)
        XCTAssertFalse(testee.showRefresh)

        XCTAssertTrue(testee.hasLargeWidth)
        XCTAssertTrue(testee.showBackButton)
        XCTAssertTrue(testee.showForwardButton)
        XCTAssertTrue(testee.showBookmarksButton)
        XCTAssertFalse(testee.showAIChatButton)
    }

    func testWhenInBrowserEmptyEditingStateWithVoiceSearchWithAIChatThenCorrectButtonsAreShown() {
        let testee = LargeOmniBarState.BrowsingEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger, aiChatSettings: mockAIChatSettingsEnabled), isLoading: false)
        XCTAssertFalse(testee.showBackground)
        XCTAssertFalse(testee.showPrivacyIcon)
        XCTAssertFalse(testee.showClear)
        XCTAssertTrue(testee.showMenu)
        XCTAssertFalse(testee.showSettings)
        XCTAssertFalse(testee.showCancel)
        XCTAssertFalse(testee.showSearchLoupe)
        XCTAssertTrue(testee.showVoiceSearch)
        XCTAssertFalse(testee.showAbort)
        XCTAssertFalse(testee.showRefresh)

        XCTAssertTrue(testee.hasLargeWidth)
        XCTAssertTrue(testee.showBackButton)
        XCTAssertTrue(testee.showForwardButton)
        XCTAssertTrue(testee.showBookmarksButton)
        XCTAssertTrue(testee.showAIChatButton)
    }

    func testWhenEnteringBrowserEmptyEditingStateThenTextIsCleared() {
        let testee = LargeOmniBarState.BrowsingEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertTrue(testee.clearTextOnStart)
    }

    func testWhenInBrowsingEmptyEditingStateThenEditingStartedMaintainsState() {
        let testee = LargeOmniBarState.BrowsingEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onEditingStartedState.name, LargeOmniBarState.BrowsingEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInBrowsingEmptyEditingStateThenEditingStoppedTrainsitionsToBrowsingNonEditingState() {
        let testee = LargeOmniBarState.BrowsingEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onEditingStoppedState.name, LargeOmniBarState.BrowsingNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInBrowsingEmptyEditingStateThenEnteringTextTransitionsToTextEditingState() {
        let testee = LargeOmniBarState.BrowsingEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onTextEnteredState.name, LargeOmniBarState.BrowsingTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInBrowsingEmptyEditingStateThenClearingMaintainsState() {
        let testee = LargeOmniBarState.BrowsingEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onTextClearedState.name, LargeOmniBarState.BrowsingEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInBrowsingEmptyEditingStateThenBrowsingStartedMaintainsState() {
        let testee = LargeOmniBarState.BrowsingEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onBrowsingStartedState.name, LargeOmniBarState.BrowsingEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInBrowsingEmptyEditingStateThenBrowsingStoppedTransitionsToHomeEmptyEditingState() {
        let testee = LargeOmniBarState.BrowsingEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onBrowsingStoppedState.name, LargeOmniBarState.HomeEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInBrowsingTextEditingStateWithVoiceSearchThenCorrectButtonsAreShown() {
        let testee = LargeOmniBarState.BrowsingTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertFalse(testee.showBackground)
        XCTAssertFalse(testee.showPrivacyIcon)
        XCTAssertTrue(testee.showClear)
        XCTAssertTrue(testee.showMenu)
        XCTAssertFalse(testee.showSettings)
        XCTAssertFalse(testee.showCancel)
        XCTAssertFalse(testee.showSearchLoupe)
        XCTAssertTrue(testee.showVoiceSearch)
        XCTAssertFalse(testee.showAbort)
        XCTAssertFalse(testee.showRefresh)

        XCTAssertTrue(testee.hasLargeWidth)
        XCTAssertTrue(testee.showBackButton)
        XCTAssertTrue(testee.showForwardButton)
        XCTAssertTrue(testee.showBookmarksButton)
        XCTAssertFalse(testee.showAIChatButton)
    }

    func testWhenInBrowsingTextEditingStateWithoutVoiceSearchThenCorrectButtonsAreShown() {
        let testee = LargeOmniBarState.BrowsingTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertFalse(testee.showBackground)
        XCTAssertFalse(testee.showPrivacyIcon)
        XCTAssertTrue(testee.showClear)
        XCTAssertTrue(testee.showMenu)
        XCTAssertFalse(testee.showSettings)
        XCTAssertFalse(testee.showCancel)
        XCTAssertFalse(testee.showSearchLoupe)
        XCTAssertFalse(testee.showVoiceSearch)
        XCTAssertFalse(testee.showAbort)
        XCTAssertFalse(testee.showRefresh)

        XCTAssertTrue(testee.hasLargeWidth)
        XCTAssertTrue(testee.showBackButton)
        XCTAssertTrue(testee.showForwardButton)
        XCTAssertTrue(testee.showBookmarksButton)
        XCTAssertFalse(testee.showAIChatButton)
    }

    func testWhenEnteringBrowsingTextEditingStateThenTextIsMaintained() {
        let testee = LargeOmniBarState.BrowsingTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertFalse(testee.clearTextOnStart)
    }

    func testWhenInBrowsingTextEditingStateThenEditingStartedMaintainsState() {
        let testee = LargeOmniBarState.BrowsingTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onEditingStartedState.name, LargeOmniBarState.BrowsingTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInBrowsingTextEditingStateThenEditingStoppedTrainsitionsToNonEditingState() {
        let testee = LargeOmniBarState.BrowsingTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onEditingStoppedState.name, LargeOmniBarState.BrowsingNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInBrowsingTextEditingStateThenEnteringTextMaintainstState() {
        let testee = LargeOmniBarState.BrowsingTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onTextEnteredState.name, LargeOmniBarState.BrowsingTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInBrowsingTextEditingStateThenClearingTextTransitionsToEmptyEditingState() {
        let testee = LargeOmniBarState.BrowsingTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onTextClearedState.name, LargeOmniBarState.BrowsingEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInBrowsingTextEditingStateThenBrowsingStartedMaintainsState() {
        let testee = LargeOmniBarState.BrowsingTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onBrowsingStartedState.name, LargeOmniBarState.BrowsingTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInBrowsingTextEditingStateThenBrowsingStoppedTransitionsToHomeTextEditingState() {
        let testee = LargeOmniBarState.BrowsingTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onBrowsingStoppedState.name, LargeOmniBarState.HomeEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInBrowsingNonEditingStateThenCorrectButtonsAreShown() {
        let testee = LargeOmniBarState.BrowsingNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertTrue(testee.showBackground)
        XCTAssertTrue(testee.showPrivacyIcon)
        XCTAssertFalse(testee.showClear)
        XCTAssertTrue(testee.showMenu)
        XCTAssertFalse(testee.showSettings)
        XCTAssertFalse(testee.showCancel)
        XCTAssertFalse(testee.showSearchLoupe)
        XCTAssertFalse(testee.showAbort)
        XCTAssertTrue(testee.showRefresh)
        XCTAssertTrue(testee.showCustomizableButton)

        XCTAssertTrue(testee.hasLargeWidth)
        XCTAssertTrue(testee.showBackButton)
        XCTAssertTrue(testee.showForwardButton)
        XCTAssertTrue(testee.showBookmarksButton)
        XCTAssertFalse(testee.showAIChatButton)
    }
    
    func testWhenInBrowsingNonEditingStateThenRefreshButtonIsHiddenIfNotEnabled() {
        let mockAppSettings = AppSettingsMock()
        mockAppSettings.currentRefreshButtonPosition = .menu
        let dependencies = MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper,
                                                 featureFlagger: mockFeatureFlagger,
                                                 appSettings: mockAppSettings)
        let testee = LargeOmniBarState.BrowsingNonEditingState(dependencies: dependencies, isLoading: false)
        XCTAssertFalse(testee.showRefresh)
        XCTAssertFalse(testee.showRefreshOutsideAddressBar)
    }

    func testWhenEnteringBrowsingNonEditingStateThenTextIsMaintained() {
        let testee = LargeOmniBarState.BrowsingTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertFalse(testee.clearTextOnStart)
    }

    func testWhenInBrowsingNonEditingStateThenEditingStartedTransitionsToTextEditingState() {
        let testee = LargeOmniBarState.BrowsingNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onEditingStartedState.name, LargeOmniBarState.BrowsingTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInBrowsingNonEditingStateThenEditingStoppedMaintainsState() {
        let testee = LargeOmniBarState.BrowsingNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onEditingStoppedState.name, LargeOmniBarState.BrowsingNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInBrowsingNonEditingStateThenEnteringTextTransitionsToTextEditingState() {
        let testee = LargeOmniBarState.BrowsingNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onTextEnteredState.name, LargeOmniBarState.BrowsingTextEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInBrowsingNonEditingStateThenClearingTextTransitionsToEmptyEditingState() {
        let testee = LargeOmniBarState.BrowsingNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onTextClearedState.name, LargeOmniBarState.BrowsingEmptyEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInBrowsingNonEditingStateThenBrowsingStartedMaintainstState() {
        let testee = LargeOmniBarState.BrowsingNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onBrowsingStartedState.name, LargeOmniBarState.BrowsingNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenInBrowsingNonEditingStateThenBrowsingStoppedTransitionsToHomeNonEditingState() {
        let testee = LargeOmniBarState.BrowsingNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false)
        XCTAssertEqual(testee.onBrowsingStoppedState.name, LargeOmniBarState.HomeNonEditingState(dependencies: MockOmnibarDependency(voiceSearchHelper: enabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger), isLoading: false).name)
    }

    func testWhenIPadThenAIChatButtonAndModeToggleAreShown() {
        UIDevice.swizzleCurrent()
        defer { UIDevice.unswizzleCurrent() }
        MockUIDevice.mockUserInterfaceIdiom = .pad

        mockAIChatSettingsEnabled.isAIChatTabBarUserSettingsEnabled = true
        let dependencies = MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper,
                                                 featureFlagger: mockFeatureFlagger,
                                                 aiChatSettings: mockAIChatSettingsEnabled,
                                                 aiChatAddressBarExperience: narrowIPadExperience(mockAIChatSettingsEnabled))
        let testee = LargeOmniBarState.BrowsingEmptyEditingState(dependencies: dependencies, isLoading: false)
        XCTAssertTrue(testee.showAIChatButton)
        XCTAssertTrue(testee.showAIChatModeToggle)
    }

    func testWhenIPhoneThenShowAIChatModeToggleIsFalse() {
        UIDevice.swizzleCurrent()
        defer { UIDevice.unswizzleCurrent() }
        MockUIDevice.mockUserInterfaceIdiom = .phone

        let dependencies = MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper,
                                                 featureFlagger: mockFeatureFlagger,
                                                 aiChatSettings: mockAIChatSettingsEnabled)
        let testee = LargeOmniBarState.BrowsingEmptyEditingState(dependencies: dependencies, isLoading: false)
        XCTAssertTrue(testee.showAIChatButton)
        XCTAssertFalse(testee.showAIChatModeToggle)
    }

    func testWhenAIChatButtonHiddenThenShowAIChatModeToggleIsFalse() {
        UIDevice.swizzleCurrent()
        defer { UIDevice.unswizzleCurrent() }
        MockUIDevice.mockUserInterfaceIdiom = .pad

        let dependencies = MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper,
                                                 featureFlagger: mockFeatureFlagger)
        let testee = LargeOmniBarState.BrowsingNonEditingState(dependencies: dependencies, isLoading: false)
        XCTAssertFalse(testee.showAIChatButton)
        XCTAssertFalse(testee.showAIChatModeToggle)
    }

    func testWhenAIChatSearchInputSettingDisabledThenAIChatButtonIsShownAndModeToggleIsHidden() {
        UIDevice.swizzleCurrent()
        defer { UIDevice.unswizzleCurrent() }
        MockUIDevice.mockUserInterfaceIdiom = .pad

        let aiChatSettings = MockAIChatSettingsProvider(isAIChatEnabled: true,
                                                        isAIChatAddressBarUserSettingsEnabled: true,
                                                        isAIChatTabBarUserSettingsEnabled: true,
                                                        isAIChatSearchInputUserSettingsEnabled: false)
        let dependencies = MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper,
                                                 featureFlagger: mockFeatureFlagger,
                                                 aiChatSettings: aiChatSettings,
                                                 aiChatAddressBarExperience: narrowIPadExperience(aiChatSettings))
        let testee = LargeOmniBarState.BrowsingEmptyEditingState(dependencies: dependencies, isLoading: false)
        XCTAssertTrue(testee.showAIChatButton)
        XCTAssertFalse(testee.showAIChatModeToggle)
    }

    func testWhenLargeWidthAndRefreshEnabledThenShowRefreshOutsideAddressBarIsTrue() {
        let appSettings = AppSettingsMock()
        appSettings.currentRefreshButtonPosition = .addressBar
        let dependencies = MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper,
                                                 featureFlagger: mockFeatureFlagger,
                                                 appSettings: appSettings)
        let testee = LargeOmniBarState.BrowsingNonEditingState(dependencies: dependencies, isLoading: false)
        XCTAssertTrue(testee.showRefreshOutsideAddressBar)
    }

    // MARK: - AI Chat Mode State Tests

    func testWhenInAIChatModeStateThenAIChatButtonIsAlwaysHidden() {
        let dependencies = MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger)
        let testee = LargeOmniBarState.AIChatModeState(dependencies: dependencies, isLoading: false)

        XCTAssertFalse(testee.showAIChatButton)
        XCTAssertTrue(testee.showRefresh)
        XCTAssertTrue(testee.showCustomizableButton)
    }

    func testWhenInAIChatModeStateThenCorrectButtonsAreShown() {
        let dependencies = MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger)
        let testee = LargeOmniBarState.AIChatModeState(dependencies: dependencies, isLoading: false)

        XCTAssertTrue(testee.hasLargeWidth)
        XCTAssertTrue(testee.showBackButton)
        XCTAssertTrue(testee.showForwardButton)
        XCTAssertTrue(testee.showBookmarksButton)
        XCTAssertFalse(testee.showAIChatButton)
        XCTAssertTrue(testee.showPrivacyIcon)
        XCTAssertTrue(testee.showBackground)
        XCTAssertFalse(testee.showClear)
        XCTAssertTrue(testee.showMenu)
        XCTAssertFalse(testee.showSettings)
        XCTAssertFalse(testee.showCancel)
        XCTAssertFalse(testee.showSearchLoupe)
        XCTAssertFalse(testee.showVoiceSearch)
        XCTAssertFalse(testee.showAbort)
        XCTAssertTrue(testee.showRefresh)
        XCTAssertTrue(testee.showCustomizableButton)
        XCTAssertFalse(testee.showDismiss)
        XCTAssertFalse(testee.allowsTrackersAnimation)
        XCTAssertTrue(testee.isBrowsing)
    }

    func testWhenInAIChatModeStateAndLoadingThenShowsAbortNotRefresh() {
        let dependencies = MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger)
        let testee = LargeOmniBarState.AIChatModeState(dependencies: dependencies, isLoading: true)

        XCTAssertTrue(testee.showAbort)
        XCTAssertFalse(testee.showRefresh)
    }

    func testWhenInAIChatModeStateAndRefreshDisabledThenRefreshIsHidden() {
        let appSettings = AppSettingsMock()
        appSettings.currentRefreshButtonPosition = .menu
        let dependencies = MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger, appSettings: appSettings)
        let testee = LargeOmniBarState.AIChatModeState(dependencies: dependencies, isLoading: false)

        XCTAssertFalse(testee.showAbort)
        XCTAssertFalse(testee.showRefresh)
    }

    func testWhenInAIChatModeStateThenTextIsNotCleared() {
        let dependencies = MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger)
        let testee = LargeOmniBarState.AIChatModeState(dependencies: dependencies, isLoading: false)
        XCTAssertFalse(testee.clearTextOnStart)
    }

    func testWhenEditingStartsFromAIChatModeThenTransitionsToBrowsingTextEditingState() {
        let dependencies = MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger)
        let testee = LargeOmniBarState.AIChatModeState(dependencies: dependencies, isLoading: false)
        XCTAssertEqual(testee.onEditingStartedState.name, LargeOmniBarState.BrowsingTextEditingState(dependencies: dependencies, isLoading: false).name)
    }

    func testWhenEditingStopsFromAIChatModeThenMaintainsState() {
        let dependencies = MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger)
        let testee = LargeOmniBarState.AIChatModeState(dependencies: dependencies, isLoading: false)
        XCTAssertTrue(testee.onEditingStoppedState is LargeOmniBarState.AIChatModeState)
    }

    func testWhenTextIsClearedFromAIChatModeThenTransitionsToBrowsingEmptyEditingState() {
        let dependencies = MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger)
        let testee = LargeOmniBarState.AIChatModeState(dependencies: dependencies, isLoading: false)
        XCTAssertEqual(testee.onTextClearedState.name, LargeOmniBarState.BrowsingEmptyEditingState(dependencies: dependencies, isLoading: false).name)
    }

    func testWhenTextIsEnteredFromAIChatModeThenTransitionsToBrowsingTextEditingState() {
        let dependencies = MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger)
        let testee = LargeOmniBarState.AIChatModeState(dependencies: dependencies, isLoading: false)
        XCTAssertEqual(testee.onTextEnteredState.name, LargeOmniBarState.BrowsingTextEditingState(dependencies: dependencies, isLoading: false).name)
    }

    func testWhenBrowsingStartsFromAIChatModeThenTransitionsToBrowsingNonEditingState() {
        let dependencies = MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger)
        let testee = LargeOmniBarState.AIChatModeState(dependencies: dependencies, isLoading: false)
        XCTAssertTrue(testee.onBrowsingStartedState is LargeOmniBarState.BrowsingNonEditingState)
    }

    func testWhenBrowsingStopsFromAIChatModeThenTransitionsToHomeNonEditingState() {
        let dependencies = MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger)
        let testee = LargeOmniBarState.AIChatModeState(dependencies: dependencies, isLoading: false)
        XCTAssertEqual(testee.onBrowsingStoppedState.name, LargeOmniBarState.HomeNonEditingState(dependencies: dependencies, isLoading: false).name)
    }

    func testWhenEnteringPhoneStateFromAIChatModeThenTransitionsToSmallAIChatTabModeState() {
        let dependencies = MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger)
        let testee = LargeOmniBarState.AIChatModeState(dependencies: dependencies, isLoading: false)
        XCTAssertTrue(testee.onEnterPhoneState is SmallOmniBarState.AIChatTabModeState)
    }

    func testWhenEnteringAIChatFromAIChatModeThenMaintainsState() {
        let dependencies = MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger)
        let testee = LargeOmniBarState.AIChatModeState(dependencies: dependencies, isLoading: false)
        XCTAssertTrue(testee.onEnterAIChatState is LargeOmniBarState.AIChatModeState)
    }

    func testWhenEnteringAIChatFromBrowsingNonEditingStateThenTransitionsToAIChatModeState() {
        let dependencies = MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger)
        let testee = LargeOmniBarState.BrowsingNonEditingState(dependencies: dependencies, isLoading: false)
        XCTAssertTrue(testee.onEnterAIChatState is LargeOmniBarState.AIChatModeState)
    }

    func testWhenEnteringAIChatFromHomeNonEditingStateThenTransitionsToAIChatModeState() {
        let dependencies = MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger)
        let testee = LargeOmniBarState.HomeNonEditingState(dependencies: dependencies, isLoading: false)
        XCTAssertTrue(testee.onEnterAIChatState is LargeOmniBarState.AIChatModeState)
    }

    func testWhenInAIChatModeStateThenIsBrowsingIsTrue() {
        let dependencies = MockOmnibarDependency(voiceSearchHelper: disabledVoiceSearchHelper, featureFlagger: mockFeatureFlagger)
        let testee = LargeOmniBarState.AIChatModeState(dependencies: dependencies, isLoading: false)
        XCTAssertTrue(testee.isBrowsing)
    }

    /// On iPad the address bar button shows only below large width with the Tab Bar shortcut on.
    private func narrowIPadExperience(_ aiChatSettings: MockAIChatSettingsProvider) -> AIChatAddressBarExperience {
        AIChatAddressBarExperience(aiChatSettings: aiChatSettings, largeWidthProvider: NarrowWidthProvider())
    }
}

private struct NarrowWidthProvider: LargeWidthProviding {
    var isLargeWidth: Bool { false }
}
