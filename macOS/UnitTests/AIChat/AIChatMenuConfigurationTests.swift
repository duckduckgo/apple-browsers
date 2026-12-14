//
//  AIChatMenuConfigurationTests.swift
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

import AIChat
import Combine
import FeatureFlags_macOS
import PrivacyConfig
import XCTest
@testable import DuckDuckGo_Privacy_Browser

class AIChatMenuConfigurationTests: XCTestCase {
    var configuration: AIChatMenuConfiguration!
    var mockStorage: MockAIChatPreferencesStorage!
    var remoteSettings: MockRemoteAISettings!
    var featureFlagger: MockFeatureFlagger!

    override func setUp() {
        super.setUp()
        mockStorage = MockAIChatPreferencesStorage()
        remoteSettings = MockRemoteAISettings()
        featureFlagger = MockFeatureFlagger()
        configuration = AIChatMenuConfiguration(storage: mockStorage, remoteSettings: remoteSettings, featureFlagger: featureFlagger)
    }

    override func tearDown() {
        configuration = nil
        mockStorage = nil
        remoteSettings = nil
        featureFlagger = nil
        super.tearDown()
    }

    func testShouldDisplayNewTabPageShortcut() {
        mockStorage.showShortcutOnNewTabPage = true
        let result = configuration.shouldDisplayNewTabPageShortcut

        XCTAssertTrue(result, "New Tab Page shortcut should be displayed when enabled.")
    }

    func testNewTabPageValuesChangedPublisher() {
        let expectation = self.expectation(description: "Values changed publisher should emit a value.")

        let cancellable = configuration.valuesChangedPublisher.sink {
            expectation.fulfill()
        }

        mockStorage.updateNewTabPageShortcutDisplay(to: true)

        waitForExpectations(timeout: 1) { error in
            XCTAssertNil(error, "Values changed publisher did not emit a value in time.")
        }
        cancellable.cancel()
    }

    func testShouldDisplayApplicationMenuShortcut() {
        remoteSettings.isAIChatEnabled = true
        mockStorage.isAIFeaturesEnabled = true
        featureFlagger.featuresStub["aiChatMainMenuShortcut"] = true
        let result = configuration.shouldDisplayApplicationMenuShortcut

        XCTAssertTrue(result, "Application menu shortcut should be displayed when AI Chat is enabled.")
    }

    func testShouldDisplayAddressBarShortcut() {
        mockStorage.showShortcutInAddressBar = true
        let result = configuration.shouldDisplayAddressBarShortcut

        XCTAssertTrue(result, "Address bar shortcut should be displayed when enabled.")
    }

    func testAddressBarValuesChangedPublisher() {
        let expectation = self.expectation(description: "Values changed publisher should emit a value.")

        let cancellable = configuration.valuesChangedPublisher.sink {
            expectation.fulfill()
        }

        mockStorage.updateAddressBarShortcutDisplay(to: true)

        waitForExpectations(timeout: 1) { error in
            XCTAssertNil(error, "Values changed publisher did not emit a value in time.")
        }
        cancellable.cancel()
    }

    func testApplicationMenuValuesChangedPublisher() {
        let expectation = self.expectation(description: "Values changed publisher should emit a value.")

        let cancellable = configuration.valuesChangedPublisher.sink { value in
            expectation.fulfill()
        }

        mockStorage.updateApplicationMenuShortcutDisplay(to: true)

        waitForExpectations(timeout: 1) { error in
            XCTAssertNil(error, "Values changed publisher did not emit a value in time.")
        }
        cancellable.cancel()
    }

    func testOpenAIChatInSidebarPublisherValuesChangedPublisher() {
        let expectation = self.expectation(description: "Values changed publisher should emit a value.")

        let cancellable = configuration.valuesChangedPublisher.sink { value in
            expectation.fulfill()
        }

        mockStorage.updateOpenAIChatInSidebarPublisher(to: true)

        waitForExpectations(timeout: 1) { error in
            XCTAssertNil(error, "Values changed publisher did not emit a value in time.")
        }
        cancellable.cancel()
    }

    func testShouldAutomaticallySendPageContextPublisherValuesChangedPublisher() {
        let expectation = self.expectation(description: "Values changed publisher should emit a value.")

        let cancellable = configuration.valuesChangedPublisher.sink { value in
            expectation.fulfill()
        }

        mockStorage.updateShouldAutomaticallySendPageContextPublisher(to: true)

        waitForExpectations(timeout: 1) { error in
            XCTAssertNil(error, "Values changed publisher did not emit a value in time.")
        }
        cancellable.cancel()
    }

    func testShouldNotDisplayAddressBarShortcutWhenDisabled() {
        mockStorage.showShortcutInAddressBar = false
        let result = configuration.shouldDisplayAddressBarShortcut

        XCTAssertFalse(result, "Address bar shortcut should not be displayed when disabled.")
    }

    func testReset() {
        mockStorage.showShortcutOnNewTabPage = true
        mockStorage.showShortcutInApplicationMenu = true
        mockStorage.showShortcutInAddressBar = true
        mockStorage.openAIChatInSidebar = true
        mockStorage.didDisplayAIChatAddressBarOnboarding = true
        mockStorage.shouldAutomaticallySendPageContext = true

        mockStorage.reset()

        XCTAssertFalse(mockStorage.showShortcutOnNewTabPage, "New Tab Page shortcut should be reset to false.")
        XCTAssertFalse(mockStorage.showShortcutInApplicationMenu, "Application menu shortcut should be reset to false.")
        XCTAssertFalse(mockStorage.showShortcutInAddressBar, "Address bar shortcut should be reset to false.")
        XCTAssertFalse(mockStorage.openAIChatInSidebar, "Open AI Chat in sidebar should be reset to false.")
        XCTAssertFalse(mockStorage.didDisplayAIChatAddressBarOnboarding, "Address bar onboarding popover should be reset to false.")
        XCTAssertFalse(mockStorage.shouldAutomaticallySendPageContext, "Page Context should be reset to false.")
    }

    func testShouldDisplayAddressBarShortcutWhenRemoteFlagAndStorageAreTrue() {
        remoteSettings.isAddressBarShortcutEnabled = true
        mockStorage.showShortcutInAddressBar = true

        let result = configuration.shouldDisplayAddressBarShortcut

        XCTAssertTrue(result, "Address bar shortcut should be displayed when both remote flag and storage are true.")
    }

    func testShouldDisplayApplicationMenuShortcutWhenRemoteFlagAndStorageAreTrue() {
        remoteSettings.isAIChatEnabled = true
        mockStorage.isAIFeaturesEnabled = true
        featureFlagger.featuresStub["aiChatMainMenuShortcut"] = true

        let result = configuration.shouldDisplayApplicationMenuShortcut

        XCTAssertTrue(result, "Application menu shortcut should be displayed when AI Chat is enabled remotely and locally.")
    }

    func testShouldDisplayNewTabPageShortcutWhenStorageIsTrue() {
        mockStorage.showShortcutOnNewTabPage = true

        let result = configuration.shouldDisplayNewTabPageShortcut

        XCTAssertTrue(result, "New Tab Page shortcut should be displayed when storage is true.")
    }

    func testShouldOpenAIChatInSidebarPublisherWhenStorageIsTrue() {
        mockStorage.openAIChatInSidebar = true

        let result = configuration.shouldOpenAIChatInSidebar

        XCTAssertTrue(result, "Open AI Chat in sidebar should be displayed when storage is true.")
    }

    func testIsPageContextPublisherPublisherWhenFeatureFlagAndStorageAreTrue() {
        featureFlagger.featuresStub = [FeatureFlag.aiChatPageContext.rawValue: true]
        mockStorage.shouldAutomaticallySendPageContext = true

        let result = configuration.shouldAutomaticallySendPageContext

        XCTAssertTrue(result, "Automatic Page Context should be enabled when storage is true.")
    }

    func testIsPageContextPublisherPublisherWhenFeatureFlagIsFalseAndStorageIsTrue() {
        featureFlagger.featuresStub = [:]
        mockStorage.shouldAutomaticallySendPageContext = true

        let result = configuration.shouldAutomaticallySendPageContext

        XCTAssertFalse(result, "Automatic Page Context should be disabled when storage is true and feature flag is disabled.")
    }

    func testIsPageContextPublisherPublisherWhenFeatureFlagIsTrueAndStorageIsFalse() {
        featureFlagger.featuresStub = [FeatureFlag.aiChatPageContext.rawValue: true]
        mockStorage.shouldAutomaticallySendPageContext = false

        let result = configuration.shouldAutomaticallySendPageContext

        XCTAssertFalse(result, "Automatic Page Context should be disabled when storage is false and feature flag is enabled.")
    }

    func testAutoAttachFlagSendsPageContextAutomaticallyWhateverTheStoredSetting() {
        featureFlagger.featuresStub = [FeatureFlag.aiChatPageContext.rawValue: true,
                                       FeatureFlag.aiChatPageContextAutoAttach.rawValue: true]
        mockStorage.shouldAutomaticallySendPageContext = false

        XCTAssertTrue(configuration.shouldAutomaticallySendPageContext)
        XCTAssertEqual(configuration.shouldAutomaticallySendPageContextTelemetryValue, true)
    }

    func testAutoAttachFlagStillRequiresThePageContextFlag() {
        featureFlagger.featuresStub = [FeatureFlag.aiChatPageContextAutoAttach.rawValue: true]

        XCTAssertFalse(configuration.shouldAutomaticallySendPageContext)
    }

    func testAutoAttachFlagStillRequiresAIFeatures() {
        featureFlagger.featuresStub = [FeatureFlag.aiChatPageContext.rawValue: true,
                                       FeatureFlag.aiChatPageContextAutoAttach.rawValue: true]
        mockStorage.isAIFeaturesEnabled = false

        XCTAssertFalse(configuration.shouldAutomaticallySendPageContext)
    }

    func testShouldDisplayTranslationMenuItemWhenApplicationMenuShortcutIsEnabled() {
        remoteSettings.isAIChatEnabled = true
        mockStorage.isAIFeaturesEnabled = true

        let result = configuration.shouldDisplayTranslationMenuItem

        XCTAssertTrue(result, "Translation menu item should be displayed when AI Chat is enabled.")
    }

    func testShouldNotDisplayTranslationMenuItemWhenApplicationMenuShortcutIsDisabled() {
        remoteSettings.isAIChatEnabled = false
        mockStorage.isAIFeaturesEnabled = false

        let result = configuration.shouldDisplayTranslationMenuItem

        XCTAssertFalse(result, "Translation menu item should not be displayed when AI Chat is disabled.")
    }
}

class MockAIChatPreferencesStorage: AIChatPreferencesStorage {
    var isAIFeaturesEnabled: Bool = true {
        didSet {
            isAIFeaturesEnabledSubject.send(isAIFeaturesEnabled)
        }
    }

    var didDisplayAIChatAddressBarOnboarding: Bool = false

    var showShortcutOnNewTabPage: Bool = false {
        didSet {
            showShortcutOnNewTabPageSubject.send(showShortcutOnNewTabPage)
        }
    }

    var showShortcutInApplicationMenu: Bool = false {
        didSet {
            showShortcutInApplicationMenuSubject.send(showShortcutInApplicationMenu)
        }
    }

    var showShortcutInAddressBar: Bool = false {
        didSet {
            showShortcutInAddressBarSubject.send(showShortcutInAddressBar)
        }
    }

    var showShortcutInAddressBarWhenTyping: Bool = false {
        didSet {
            showShortcutInAddressBarWhenTypingSubject.send(showShortcutInAddressBarWhenTyping)
        }
    }

    var openAIChatInSidebar: Bool = false {
        didSet {
            openAIChatInSidebarSubject.send(openAIChatInSidebar)
        }
    }

    var shouldAutomaticallySendPageContext: Bool = false {
        didSet {
            shouldAutomaticallySendPageContextSubject.send(shouldAutomaticallySendPageContext)
        }
    }

    var showSearchAndDuckAIToggle: Bool = true {
        didSet {
            showSearchAndDuckAIToggleSubject.send(showSearchAndDuckAIToggle)
        }
    }

    var showSelectionTools: Bool = true {
        didSet {
            showSelectionToolsSubject.send(showSelectionTools)
        }
    }

    var showSelectionToolsExpanded: Bool = true {
        didSet {
            showSelectionToolsExpandedSubject.send(showSelectionToolsExpanded)
        }
    }

    var userDidSeeToggleOnboarding: Bool = false
    var lastUsedSidebarWidth: Double?
    var hasAcceptedTermsAndConditions: Bool = false

    var pageSummariesModel: AIChatPageSummariesModel = .duckAI {
        didSet {
            pageSummariesModelSubject.send(pageSummariesModel)
        }
    }

    private var pageSummariesModelSubject = PassthroughSubject<AIChatPageSummariesModel, Never>()
    private var isAIFeaturesEnabledSubject = PassthroughSubject<Bool, Never>()
    private var showShortcutOnNewTabPageSubject = PassthroughSubject<Bool, Never>()
    private var showShortcutInApplicationMenuSubject = PassthroughSubject<Bool, Never>()
    private var showShortcutInAddressBarSubject = PassthroughSubject<Bool, Never>()
    private var showShortcutInAddressBarWhenTypingSubject = PassthroughSubject<Bool, Never>()
    private var openAIChatInSidebarSubject = PassthroughSubject<Bool, Never>()
    private var shouldAutomaticallySendPageContextSubject = PassthroughSubject<Bool, Never>()
    private var showSearchAndDuckAIToggleSubject = PassthroughSubject<Bool, Never>()
    private var showSelectionToolsSubject = PassthroughSubject<Bool, Never>()
    private var showSelectionToolsExpandedSubject = PassthroughSubject<Bool, Never>()

    var isAIFeaturesEnabledPublisher: AnyPublisher<Bool, Never> {
        isAIFeaturesEnabledSubject.eraseToAnyPublisher()
    }

    var showShortcutOnNewTabPagePublisher: AnyPublisher<Bool, Never> {
        showShortcutOnNewTabPageSubject.eraseToAnyPublisher()
    }

    var showShortcutInApplicationMenuPublisher: AnyPublisher<Bool, Never> {
        showShortcutInApplicationMenuSubject.eraseToAnyPublisher()
    }

    var showShortcutInAddressBarPublisher: AnyPublisher<Bool, Never> {
        showShortcutInAddressBarSubject.eraseToAnyPublisher()
    }

    var showShortcutInAddressBarWhenTypingPublisher: AnyPublisher<Bool, Never> {
        showShortcutInAddressBarWhenTypingSubject.eraseToAnyPublisher()
    }

    var openAIChatInSidebarPublisher: AnyPublisher<Bool, Never> {
        openAIChatInSidebarSubject.eraseToAnyPublisher()
    }

    var shouldAutomaticallySendPageContextPublisher: AnyPublisher<Bool, Never> {
        shouldAutomaticallySendPageContextSubject.eraseToAnyPublisher()
    }

    var showSearchAndDuckAITogglePublisher: AnyPublisher<Bool, Never> {
        showSearchAndDuckAIToggleSubject.eraseToAnyPublisher()
    }

    var showSelectionToolsPublisher: AnyPublisher<Bool, Never> {
        showSelectionToolsSubject.eraseToAnyPublisher()
    }

    var showSelectionToolsExpandedPublisher: AnyPublisher<Bool, Never> {
        showSelectionToolsExpandedSubject.eraseToAnyPublisher()
    }

    var pageSummariesModelPublisher: AnyPublisher<AIChatPageSummariesModel, Never> {
        pageSummariesModelSubject.eraseToAnyPublisher()
    }

    func reset() {
        isAIFeaturesEnabled = true
        showShortcutOnNewTabPage = false
        showShortcutInApplicationMenu = false
        showShortcutInAddressBar = false
        showShortcutInAddressBarWhenTyping = false
        didDisplayAIChatAddressBarOnboarding = false
        openAIChatInSidebar = false
        shouldAutomaticallySendPageContext = false
        showSearchAndDuckAIToggle = true
        showSelectionTools = true
        showSelectionToolsExpanded = true
        userDidSeeToggleOnboarding = false
        lastUsedSidebarWidth = nil
        hasAcceptedTermsAndConditions = false
        pageSummariesModel = .duckAI
    }

    func updateNewTabPageShortcutDisplay(to value: Bool) {
        showShortcutOnNewTabPage = value
    }

    func updateApplicationMenuShortcutDisplay(to value: Bool) {
        showShortcutInApplicationMenu = value
    }

    func updateAddressBarShortcutDisplay(to value: Bool) {
        showShortcutInAddressBar = value
    }

    func updateOpenAIChatInSidebarPublisher(to value: Bool) {
        openAIChatInSidebar = value
    }

    func updateShouldAutomaticallySendPageContextPublisher(to value: Bool) {
        shouldAutomaticallySendPageContext = value
    }
}

final class MockRemoteAISettings: AIChatRemoteSettingsProvider {
    var onboardingCookieName: String
    var onboardingCookieDomain: String
    var aiChatURLIdentifiableQuery: String
    var aiChatURLIdentifiableQueryValue: String
    var aiChatURL: URL
    var isAIChatEnabled: Bool
    var isAddressBarShortcutEnabled: Bool
    var isApplicationMenuShortcutEnabled: Bool

    init(onboardingCookieName: String = "defaultCookie",
         onboardingCookieDomain: String = "defaultdomain.com",
         aiChatURLIdentifiableQuery: String = "defaultQuery",
         aiChatURLIdentifiableQueryValue: String = "defaultValue",
         aiChatURL: URL = URL(string: "https://duck.com/chat")!,
         isAIChatEnabled: Bool = true,
         isAddressBarShortcutEnabled: Bool = true,
         isApplicationMenuShortcutEnabled: Bool = true) {
        self.onboardingCookieName = onboardingCookieName
        self.onboardingCookieDomain = onboardingCookieDomain
        self.aiChatURLIdentifiableQuery = aiChatURLIdentifiableQuery
        self.aiChatURLIdentifiableQueryValue = aiChatURLIdentifiableQueryValue
        self.aiChatURL = aiChatURL
        self.isAIChatEnabled = isAIChatEnabled
        self.isAddressBarShortcutEnabled = isAddressBarShortcutEnabled
        self.isApplicationMenuShortcutEnabled = isApplicationMenuShortcutEnabled
    }
}
