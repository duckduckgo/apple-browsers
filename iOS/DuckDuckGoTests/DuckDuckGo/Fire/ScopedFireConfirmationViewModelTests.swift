//
//  ScopedFireConfirmationViewModelTests.swift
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

import XCTest
import UIKit
import AppStatistics
import Persistence
import FeatureFlags_iOS
@_spi(Testing) import PixelKit
@testable import DuckDuckGo

@MainActor
final class ScopedFireConfirmationViewModelTests: XCTestCase {
    
    private var mockFeatureFlagger: MockFeatureFlagger!
    private var mockDownloadManager: SpyDownloadManager!
    private var mockKeyValueStore: MockKeyValueStore!
    private var mockHistoryManager: MockHistoryManager!
    private var mockAppSettings: AppSettingsMock!
    private var mockDataClearingCapability: MockDataClearingCapability!
    private var pixelFiring: PixelKitMock!

    override func setUp() {
        super.setUp()
        mockFeatureFlagger = MockFeatureFlagger()
        pixelFiring = PixelKitMock()
        mockDownloadManager = SpyDownloadManager()
        mockKeyValueStore = MockKeyValueStore()
        mockHistoryManager = MockHistoryManager()
        mockAppSettings = AppSettingsMock()
        mockDataClearingCapability = MockDataClearingCapability()
    }
    
    override func tearDown() {
        mockFeatureFlagger = nil
        mockDownloadManager = nil
        mockKeyValueStore = nil
        mockHistoryManager = nil
        mockAppSettings = nil
        mockDataClearingCapability = nil
        pixelFiring = nil
        super.tearDown()
    }
    
    // MARK: - Button Action Tests
    
    func testWhenNoTabThenDeleteAllButtonFiresAllScope() {
        // Given
        var capturedRequest: FireRequest?
        let sut = makeSUT(tabViewModel: nil, onConfirm: { request in
            capturedRequest = request
        })
        
        // When
        sut.buttons[0].action()
        
        // Then
        XCTAssertEqual(capturedRequest?.options, .all)
        XCTAssertEqual(capturedRequest?.trigger, .manualFire)
        if case .all = capturedRequest?.scope {
            // Expected scope
        } else {
            XCTFail("Expected scope to be .all")
        }
    }
    
    func testWhenFireModeThenDeleteAllButtonFiresFireModeScope() {
        // Given
        var capturedRequest: FireRequest?
        let sut = makeSUT(tabViewModel: nil, browsingMode: .fire, onConfirm: { request in
            capturedRequest = request
        })
        
        // When
        sut.buttons[0].action()
        
        // Then
        if case .fireMode = capturedRequest?.scope {
            // Expected scope
        } else {
            XCTFail("Expected scope to be .fireMode")
        }
    }
    
    func testWhenNormalTabThenSecondButtonFiresTabScope() {
        // Given
        var capturedRequest: FireRequest?
        let tabViewModel = createTabViewModel()
        let sut = makeSUT(tabViewModel: tabViewModel, onConfirm: { request in
            capturedRequest = request
        })
        
        // When
        XCTAssertEqual(sut.buttons.count, 2)
        sut.buttons[1].action()
        
        // Then
        if case .tab(let vm) = capturedRequest?.scope {
            XCTAssertTrue(vm.tab == tabViewModel.tab)
        } else {
            XCTFail("Expected scope to be .tab")
        }
    }
    
    // MARK: - cancel Tests
    
    func testWhenCancelCalledThenOnCancelIsCalled() {
        // Given
        var cancelCalled = false
        let sut = makeSUT(tabViewModel: nil, onCancel: {
            cancelCalled = true
        })
        
        // When
        sut.cancel()
        
        // Then
        XCTAssertTrue(cancelCalled)
    }
    
    // MARK: - Button Layout Tests
    
    func testWhenNoTabThenSingleDeleteAllButton() {
        // Given
        let sut = makeSUT(tabViewModel: nil)
        
        // Then
        XCTAssertEqual(sut.buttons.count, 1)
        XCTAssertEqual(sut.buttons[0].title, UserText.scopedFireConfirmationDeleteAllButton)
        XCTAssertEqual(sut.buttons[0].style, .primary)
    }
    
    func testWhenNormalTabThenTwoButtonsDeleteAllFirst() {
        // Given
        let sut = makeSUT(tabViewModel: createTabViewModel())
        
        // Then
        XCTAssertEqual(sut.buttons.count, 2)
        XCTAssertEqual(sut.buttons[0].title, UserText.scopedFireConfirmationDeleteAllButton)
        XCTAssertEqual(sut.buttons[0].style, .primary)
        XCTAssertEqual(sut.buttons[1].title, UserText.scopedFireConfirmationDeleteThisTabButton)
        XCTAssertEqual(sut.buttons[1].style, .secondary)
    }
    
    func testWhenLegacyTabThenSingleDeleteAllButton() {
        // Given
        let legacyTab = Tab(supportsTabHistory: false)
        let tabViewModel = TabViewModel(tab: legacyTab, historyManager: mockHistoryManager)
        let sut = makeSUT(tabViewModel: tabViewModel)
        
        // Then
        XCTAssertEqual(sut.buttons.count, 1)
        XCTAssertEqual(sut.buttons[0].title, UserText.scopedFireConfirmationDeleteAllButton)
    }

    // MARK: - DuckAI Onboarding Context Tests

    func testWhenDuckAIOnboardingContextAndAITabThenSingleDeleteChatButtonShown() {
        // Given
        let aiTabViewModel = TabViewModel(tab: createAITab(), historyManager: mockHistoryManager)
        let sut = makeSUT(tabViewModel: aiTabViewModel, fireContext: .duckAIOnboarding)

        // Then
        XCTAssertEqual(sut.buttons.count, 1)
        XCTAssertEqual(sut.buttons[0].title, UserText.contextualChatDeleteConfirmationButton)
        XCTAssertEqual(sut.buttons[0].style, .primary)
    }

    func testWhenDuckAIOnboardingContextAndWebTabThenNoButtonsShown() {
        // Given
        let webTabViewModel = createTabViewModel()
        let sut = makeSUT(tabViewModel: webTabViewModel, fireContext: .duckAIOnboarding)

        // Then
        XCTAssertTrue(sut.buttons.isEmpty)
    }

    func testWhenDuckAIOnboardingContextThenHeaderTitleUsesContextualChatDeleteCopy() {
        // Given
        let sut = makeSUT(tabViewModel: createAITabViewModel(), fireContext: .duckAIOnboarding)

        // Then
        XCTAssertEqual(sut.headerTitle, UserText.contextualChatDeleteConfirmationTitle)
    }

    func testWhenDuckAIOnboardingContextThenNoDeleteAllButton() {
        // Given
        let sut = makeSUT(tabViewModel: createAITabViewModel(), fireContext: .duckAIOnboarding)

        // Then
        XCTAssertFalse(sut.buttons.contains { $0.title == UserText.scopedFireConfirmationDeleteAllButton })
    }

    func testWhenDuckAIOnboardingContextThenSubtitleIsNil() {
        // Given
        let sut = makeSUT(tabViewModel: createAITabViewModel(), fireContext: .duckAIOnboarding)

        // Then
        XCTAssertNil(sut.subtitle)
    }

    func testWhenDuckAIOnboardingContextAndDeleteChatTappedThenRequestUsesAIChatsOption() {
        // Given
        var capturedRequest: FireRequest?
        let aiTabViewModel = createAITabViewModel()
        let sut = makeSUT(tabViewModel: aiTabViewModel, fireContext: .duckAIOnboarding, onConfirm: { request in
            capturedRequest = request
        })

        // When
        sut.buttons[0].action()

        // Then
        XCTAssertNotNil(capturedRequest)
        XCTAssertEqual(capturedRequest?.options, [.aiChats])
        XCTAssertEqual(capturedRequest?.trigger, .manualFire)
        if case .tab(let vm) = capturedRequest?.scope {
            XCTAssertTrue(vm.tab == aiTabViewModel.tab)
        } else {
            XCTFail("Expected scope to be .tab with the correct view model")
        }
    }
    
    // MARK: - subtitle Tests - Ongoing Downloads
    
    func testWhenOngoingDownloadsExistThenSubtitleIsDownloadsWarning() {
        // Given
        let runningDownload = createRunningDownload()
        mockDownloadManager.downloadList = [runningDownload]
        
        // When
        let sut = makeSUT(tabViewModel: createTabViewModel())
        
        // Then
        XCTAssertEqual(sut.subtitle, UserText.scopedFireConfirmationDownloadsWarning)
    }
    
    // MARK: - subtitle Tests - No Tab View Model
    
    func testWhenNoTabViewModelThenSubtitleIsNil() {
        // Given/When
        let sut = makeSUT(tabViewModel: nil)
        
        // Then
        XCTAssertNil(sut.subtitle)
    }
    
    // MARK: - subtitle Tests - Tab Without History Support
    
    func testWhenTabDoesNotSupportTabHistoryThenSubtitleIsNewTabsInfo() {
        // Given
        let legacyTab = Tab(supportsTabHistory: false)
        let tabViewModel = TabViewModel(tab: legacyTab, historyManager: mockHistoryManager)
        
        // When
        let sut = makeSUT(tabViewModel: tabViewModel)
        
        // Then
        XCTAssertEqual(sut.subtitle, UserText.scopedFireConfirmationNewTabsInfo)
    }
    
    // MARK: - subtitle Tests - Fire Mode
    
    func testWhenBrowsingModeIsFireThenSubtitleIsNil() {
        // Given
        let tabViewModel = createTabViewModel()
        
        // When
        let sut = makeSUT(tabViewModel: tabViewModel, browsingMode: .fire)
        
        // Then
        XCTAssertNil(sut.subtitle)
    }
    
    // MARK: - subtitle Tests - AI Tab
    
    func testAITabSubtitle() {
        // Given
        let aiTab = createAITab()
        let tabViewModel = TabViewModel(tab: aiTab, historyManager: mockHistoryManager)
        
        // When ai clearing enabled
        mockAppSettings.autoClearAIChatHistory = true
        var sut = makeSUT(tabViewModel: tabViewModel)
        
        // Then don't show subtitle
        XCTAssertNil(sut.subtitle)

        // When ai clearing disabled
        mockAppSettings.autoClearAIChatHistory = false
        sut = makeSUT(tabViewModel: tabViewModel)

        // Then show subtitle
        XCTAssertEqual(sut.subtitle, UserText.scopedFireConfirmationDeleteThisChatDescription)
    }
    
    // MARK: - subtitle Tests - Web Tab
    
    func testWhenWebTabFirstTimeThenSubtitleIsSignOutWarning() {
        // Given
        let tabViewModel = createTabViewModel()
        
        // When first time
        var sut = makeSUT(tabViewModel: tabViewModel)
        
        // Then show subtitle
        XCTAssertEqual(sut.subtitle, UserText.scopedFireConfirmationSignOutWarning)
        
        // When second time
        sut = makeSUT(tabViewModel: tabViewModel)
        
        // Then show subtitle
        XCTAssertEqual(sut.subtitle, UserText.scopedFireConfirmationSignOutWarning)
        
        // When more than two times
        sut = makeSUT(tabViewModel: tabViewModel)
        
        // Then don't show subtitle
        XCTAssertNil(sut.subtitle)
    }
    
    // MARK: - subtitle Tests - Dax Dialogs (Onboarding)
    
    func testWhenDaxDialogsIsShowingFireDialogThenSubtitleIsNil() {
        // Given
        let mockDaxDialogsManager = MockDaxDialogsManager()
        mockDaxDialogsManager.isShowingFireDialog = true
        let tabViewModel = createTabViewModel()
        
        // When
        let sut = makeSUT(tabViewModel: tabViewModel, fireContext: .default(daxDialogsManager: mockDaxDialogsManager))
        
        // Then - subtitle is nil even though it would normally show sign out warning
        XCTAssertNil(sut.subtitle)
    }
    
    // MARK: - subtitle Tests - Priority
    
    func testWhenOngoingDownloadsExistEvenForAITabThenSubtitleIsDownloadsWarning() {
        // Given
        let runningDownload = createRunningDownload()
        mockDownloadManager.downloadList = [runningDownload]
        let aiTab = createAITab()
        let tabViewModel = TabViewModel(tab: aiTab, historyManager: mockHistoryManager)
        
        // When
        let sut = makeSUT(tabViewModel: tabViewModel)
        
        // Then - downloads warning takes priority over AI description
        XCTAssertEqual(sut.subtitle, UserText.scopedFireConfirmationDownloadsWarning)
    }
    
    func testWhenLegacyTabWithOngoingDownloadsThenSubtitleIsDownloadsWarning() {
        // Given
        let runningDownload = createRunningDownload()
        mockDownloadManager.downloadList = [runningDownload]
        let legacyTab = Tab(supportsTabHistory: false)
        let tabViewModel = TabViewModel(tab: legacyTab, historyManager: mockHistoryManager)
        
        // When
        let sut = makeSUT(tabViewModel: tabViewModel)
        
        // Then - downloads warning takes priority
        XCTAssertEqual(sut.subtitle, UserText.scopedFireConfirmationDownloadsWarning)
    }
    
    // MARK: - Fire Button Refinements Tests

    func testWhenRefinementsEnabledOnAITabThenSingleDeleteChatButton() {
        // Given
        mockDataClearingCapability.isFireButtonRefinementsEnabled = true
        let tabViewModel = TabViewModel(tab: createAITab(), historyManager: mockHistoryManager)

        // When
        let sut = makeSUT(tabViewModel: tabViewModel)

        // Then
        XCTAssertEqual(sut.buttons.count, 1)
        XCTAssertEqual(sut.buttons[0].title, UserText.scopedFireConfirmationDeleteThisChatButton)
        XCTAssertEqual(sut.buttons[0].style, .primary)
        XCTAssertEqual(sut.headerTitle, UserText.contextualChatDeleteConfirmationTitle)
    }

    func testWhenRefinementsDisabledOnAITabThenTwoButtonsDeleteAllFirst() {
        // Given
        mockDataClearingCapability.isFireButtonRefinementsEnabled = false
        let tabViewModel = TabViewModel(tab: createAITab(), historyManager: mockHistoryManager)

        // When
        let sut = makeSUT(tabViewModel: tabViewModel)

        // Then
        XCTAssertEqual(sut.buttons.count, 2)
        XCTAssertEqual(sut.buttons[0].title, UserText.scopedFireConfirmationDeleteAllButton)
        XCTAssertEqual(sut.buttons[0].style, .primary)
    }

    func testWhenRefinementsEnabledOnAITabThenSubtitleIsNil() {
        // Given
        mockDataClearingCapability.isFireButtonRefinementsEnabled = true
        mockAppSettings.autoClearAIChatHistory = false
        let tabViewModel = TabViewModel(tab: createAITab(), historyManager: mockHistoryManager)

        // When
        let sut = makeSUT(tabViewModel: tabViewModel)

        // Then
        XCTAssertNil(sut.subtitle)
    }

    func testWhenRefinementsEnabledOnAITabThenButtonBurnsSingleChat() {
        // Given
        mockDataClearingCapability.isFireButtonRefinementsEnabled = true
        var capturedRequest: FireRequest?
        let tabViewModel = TabViewModel(tab: createAITab(), historyManager: mockHistoryManager)
        let sut = makeSUT(tabViewModel: tabViewModel, onConfirm: { capturedRequest = $0 })

        // When
        sut.buttons[0].action()

        // Then
        if case .tab = capturedRequest?.scope {
            // Expected single tab scope
        } else {
            XCTFail("Expected scope to be .tab for AI-only mode")
        }
    }

    func testWhenRefinementsEnabledOnNormalTabThenDeleteThisTabIsPrimary() {
        // Given
        mockDataClearingCapability.isFireButtonRefinementsEnabled = true

        // When
        let sut = makeSUT(tabViewModel: createTabViewModel())

        // Then
        XCTAssertEqual(sut.buttons.count, 2)
        XCTAssertEqual(sut.buttons[0].title, UserText.scopedFireConfirmationDeleteThisTabButton)
        XCTAssertEqual(sut.buttons[0].style, .primary)
        XCTAssertEqual(sut.buttons[1].title, UserText.scopedFireConfirmationDeleteAllButton)
        XCTAssertEqual(sut.buttons[1].style, .secondary)
    }

    func testWhenRefinementsDisabledOnNormalTabThenDeleteAllIsPrimary() {
        // Given
        mockDataClearingCapability.isFireButtonRefinementsEnabled = false

        // When
        let sut = makeSUT(tabViewModel: createTabViewModel())

        // Then
        XCTAssertEqual(sut.buttons.count, 2)
        XCTAssertEqual(sut.buttons[0].title, UserText.scopedFireConfirmationDeleteAllButton)
        XCTAssertEqual(sut.buttons[0].style, .primary)
        XCTAssertEqual(sut.buttons[1].title, UserText.scopedFireConfirmationDeleteThisTabButton)
        XCTAssertEqual(sut.buttons[1].style, .secondary)
    }

    // MARK: - Single Tab Context Tests

    func testWhenSingleTabContextThenSingleDeleteTabButton() {
        // When
        let sut = makeSUT(tabViewModel: createTabViewModel(), fireContext: .singleTab)

        // Then
        XCTAssertEqual(sut.buttons.count, 1)
        XCTAssertEqual(sut.buttons[0].title, UserText.scopedFireConfirmationDeleteTabButton)
        XCTAssertEqual(sut.buttons[0].style, .primary)
    }

    func testWhenSingleTabContextThenTitleIsSingleTabAlertTitle() {
        // When
        let sut = makeSUT(tabViewModel: createTabViewModel(), fireContext: .singleTab)

        // Then
        XCTAssertEqual(sut.headerTitle, UserText.scopedFireConfirmationAlertSingleTabTitle)
    }

    func testWhenSingleTabContextThenSubtitleIsNil() {
        // When
        let sut = makeSUT(tabViewModel: createTabViewModel(), fireContext: .singleTab)

        // Then
        XCTAssertNil(sut.subtitle)
    }

    func testWhenSingleTabContextButtonTappedThenBurnsTargetTab() {
        // Given
        var capturedRequest: FireRequest?
        let tabViewModel = createTabViewModel()
        let sut = makeSUT(tabViewModel: tabViewModel,
                          fireContext: .singleTab,
                          onConfirm: { capturedRequest = $0 })

        // When
        sut.buttons[0].action()

        // Then
        XCTAssertNotNil(capturedRequest)
        XCTAssertEqual(capturedRequest?.options, .all)
        XCTAssertEqual(capturedRequest?.trigger, .manualFire)
        if case .tab(let vm) = capturedRequest?.scope {
            XCTAssertTrue(vm.tab == tabViewModel.tab)
        } else {
            XCTFail("Expected scope to be .tab with the target view model")
        }
    }

    // MARK: - Single Tab "Delete All" Only Tests

    func testWhenSingleTabThenOnlyDeleteAllShown() {
        // Given
        mockDataClearingCapability.isFireButtonRefinementsEnabled = true

        // When
        let sut = makeSUT(tabViewModel: createTabViewModel(), isSingleTab: true)

        // Then
        XCTAssertEqual(sut.buttons.count, 1)
        XCTAssertEqual(sut.buttons[0].title, UserText.scopedFireConfirmationDeleteAllButton)
        XCTAssertEqual(sut.buttons[0].style, .primary)
    }

    func testWhenSingleTabWithRefinementsDisabledThenOnlyDeleteAllShown() {
        // Given
        mockDataClearingCapability.isFireButtonRefinementsEnabled = false

        // When
        let sut = makeSUT(tabViewModel: createTabViewModel(), isSingleTab: true)

        // Then
        XCTAssertEqual(sut.buttons.count, 1)
        XCTAssertEqual(sut.buttons[0].title, UserText.scopedFireConfirmationDeleteAllButton)
        XCTAssertEqual(sut.buttons[0].style, .primary)
    }

    func testWhenMultipleTabsThenNormalButtons() {
        // Given
        mockDataClearingCapability.isFireButtonRefinementsEnabled = true

        // When
        let sut = makeSUT(tabViewModel: createTabViewModel(), isSingleTab: false)

        // Then
        XCTAssertEqual(sut.buttons.count, 2)
        XCTAssertEqual(sut.buttons[0].title, UserText.scopedFireConfirmationDeleteThisTabButton)
        XCTAssertEqual(sut.buttons[1].title, UserText.scopedFireConfirmationDeleteAllButton)
    }

    func testWhenSingleAITabThenChatConfirmationUnaffected() {
        // Given
        mockDataClearingCapability.isFireButtonRefinementsEnabled = true

        // When
        let sut = makeSUT(tabViewModel: createAITabViewModel(), isSingleTab: true)

        // Then
        XCTAssertEqual(sut.buttons.count, 1)
        XCTAssertEqual(sut.buttons[0].title, UserText.scopedFireConfirmationDeleteThisChatButton)
    }

    func testWhenSingleTabDeleteAllShownThenTitleIsSingular() {
        // Given
        mockDataClearingCapability.isFireButtonRefinementsEnabled = true

        // When
        let sut = makeSUT(tabViewModel: createTabViewModel(), isSingleTab: true)

        // Then
        XCTAssertEqual(sut.headerTitle, UserText.scopedFireConfirmationAlertSingleTabTitle)
    }

    func testWhenSingleTabDeleteAllTappedThenBurnsAll() {
        // Given
        var capturedRequest: FireRequest?
        mockDataClearingCapability.isFireButtonRefinementsEnabled = true
        let sut = makeSUT(tabViewModel: createTabViewModel(),
                          isSingleTab: true,
                          onConfirm: { capturedRequest = $0 })

        // When
        sut.buttons[0].action()

        // Then
        XCTAssertNotNil(capturedRequest)
        XCTAssertEqual(capturedRequest?.options, .all)
        XCTAssertEqual(capturedRequest?.trigger, .manualFire)
        if case .all = capturedRequest?.scope {
            // Expected all-scope burn
        } else {
            XCTFail("Expected scope to be .all")
        }
    }

    func testSlideToDeleteFlagChangesOnNextPresentation() {
        let tab = createTabViewModel()
        var confirmationUIs: [FireRequest.ConfirmationUI?] = []
        let onConfirm: (FireRequest) -> Void = { confirmationUIs.append($0.confirmationUI) }

        mockFeatureFlagger.enabledFeatureFlags = []
        let disabled = makeSUT(tabViewModel: tab, onConfirm: onConfirm)
        XCTAssertFalse(disabled.buttons.contains { $0.style == .slide })

        mockFeatureFlagger.enabledFeatureFlags = [.slideToDelete]
        let enabled = makeSUT(tabViewModel: tab, onConfirm: onConfirm)
        let slider = enabled.buttons.first { $0.style == .slide }
        XCTAssertEqual(slider?.title, UserText.scopedFireConfirmationSlideToDeleteAll)
        XCTAssertEqual(slider?.accessibilityIdentifier, "alert.forget-data.confirm")
        XCTAssertFalse(disabled.buttons.contains { $0.style == .slide })
        disabled.buttons.forEach { $0.action() }

        mockFeatureFlagger.enabledFeatureFlags = []
        XCTAssertFalse(makeSUT(tabViewModel: tab).buttons.contains { $0.style == .slide })
        enabled.buttons.forEach { $0.action() }

        XCTAssertEqual(confirmationUIs, [.legacy, .legacy, .slide, .slide])
    }

    func testSlideToDeleteDoesNotChangeScopedConfirmations() {
        mockFeatureFlagger.enabledFeatureFlags = [.slideToDelete]
        let contexts: [ScopedFireConfirmationViewModel.FireContext] = [
            .singleTab, .contextualChat(onDelete: {}), .duckAIOnboarding,
            .custom(title: "History", subtitle: "", action: "Delete"),
            .deleteChats(count: 2, onDelete: {})
        ]
        for context in contexts {
            let sut = makeSUT(tabViewModel: createAITabViewModel(), fireContext: context)
            XCTAssertFalse(sut.buttons.contains { $0.style == .slide })
        }
    }

    func testSliderStartsFireThroughImmediateConfirmationInBothBrowsingModes() throws {
        mockFeatureFlagger.enabledFeatureFlags = [.slideToDelete]
        for mode: BrowsingMode in [.normal, .fire] {
            var immediateRequest: FireRequest?
            let sut = makeSUT(tabViewModel: createTabViewModel(), source: .tabSwitcher, isSingleTab: true, browsingMode: mode,
                              onConfirm: { _ in XCTFail("Slider must not wait for animated dismissal") },
                              onConfirmBeforeDismiss: { immediateRequest = $0 })

            try XCTUnwrap(sut.buttons.first { $0.style == .slide }).action()

            let request = try XCTUnwrap(immediateRequest)
            XCTAssertEqual(request.options, .all)
            XCTAssertEqual(request.trigger, .manualFire)
            XCTAssertEqual(request.source, .tabSwitcher)
            XCTAssertEqual(request.confirmationUI, .slide)
            switch (mode, request.scope) {
            case (.normal, .all), (.fire, .fireMode): break
            default: XCTFail("Unexpected delete-all scope")
            }
        }
    }

    func testWhenSlideToDeleteDisabledThenConfirmationUsesExistingHandler() throws {
        mockFeatureFlagger.enabledFeatureFlags = []
        var didConfirm = false
        let sut = makeSUT(tabViewModel: nil, onConfirm: { _ in didConfirm = true },
                          onConfirmBeforeDismiss: { _ in XCTFail("Ordinary button must keep animated dismissal") })

        try XCTUnwrap(sut.buttons.first).action()

        XCTAssertTrue(didConfirm)
    }

    func testThisTabConfirmationTimingFollowsSlideToDeleteFlagOnNextPresentation() throws {
        let tab = createTabViewModel()
        for mode: BrowsingMode in [.normal, .fire] {
            for refinementsEnabled in [false, true] {
                mockDataClearingCapability.isFireButtonRefinementsEnabled = refinementsEnabled
                for slideToDeleteEnabled in [false, true, false] {
                    mockFeatureFlagger.enabledFeatureFlags = slideToDeleteEnabled ? [.slideToDelete] : []
                    var request: FireRequest?
                    var confirmedBeforeDismiss = false
                    let sut = makeSUT(tabViewModel: tab, source: .tabSwitcher, browsingMode: mode,
                                      onConfirm: { request = $0 },
                                      onConfirmBeforeDismiss: {
                                          request = $0
                                          confirmedBeforeDismiss = true
                                      })

                    try XCTUnwrap(sut.buttons.first { $0.accessibilityIdentifier == "Fire.Confirmation.Button.ThisTab" }).action()

                    XCTAssertEqual(confirmedBeforeDismiss, slideToDeleteEnabled)
                    XCTAssertEqual(request?.options, .all)
                    XCTAssertEqual(request?.trigger, .manualFire)
                    XCTAssertEqual(request?.source, .tabSwitcher)
                    if case .tab(let confirmedTab) = request?.scope {
                        XCTAssertEqual(confirmedTab.tab, tab.tab)
                    } else {
                        XCTFail("Expected tab-scoped request")
                    }
                }
            }
        }
    }

    func testWhenFireAnimationIsNoneThenBothActionsConfirmAfterDismissal() throws {
        mockFeatureFlagger.enabledFeatureFlags = [.slideToDelete]
        mockAppSettings.currentFireButtonAnimation = .none
        let tab = createTabViewModel()

        for refinementsEnabled in [false, true] {
            mockDataClearingCapability.isFireButtonRefinementsEnabled = refinementsEnabled
            var requests: [FireRequest] = []
            let sut = makeSUT(tabViewModel: tab,
                              onConfirm: { requests.append($0) },
                              onConfirmBeforeDismiss: { _ in XCTFail("Fire without an animation must wait for dismissal") })

            try XCTUnwrap(sut.buttons.first { $0.style == .slide }).action()
            XCTAssertEqual(requests.count, 1)
            switch requests.first?.scope {
            case .all: break
            default: XCTFail("Expected delete-all request")
            }

            try XCTUnwrap(sut.buttons.first { $0.accessibilityIdentifier == "Fire.Confirmation.Button.ThisTab" }).action()
            XCTAssertEqual(requests.count, 2)
            if case .tab(let confirmedTab) = requests.last?.scope {
                XCTAssertEqual(confirmedTab.tab, tab.tab)
            } else {
                XCTFail("Expected tab-scoped request")
            }
            XCTAssertEqual(requests.map(\.confirmationUI), [.slide, .slide])
        }
    }

    func testSingleChatConfirmationStartsBeforeDismissalWhenAnimationIsEnabled() throws {
        mockDataClearingCapability.isFireButtonRefinementsEnabled = true
        let tab = createAITabViewModel()

        for mode: BrowsingMode in [.normal, .fire] {
            for slideToDeleteEnabled in [false, true] {
                mockFeatureFlagger.enabledFeatureFlags = slideToDeleteEnabled ? [.slideToDelete] : []
                for animation: FireButtonAnimationType in [.fireRising, .none] {
                    mockAppSettings.currentFireButtonAnimation = animation
                    var request: FireRequest?
                    var startedBeforeDismissal = false
                    let sut = makeSUT(tabViewModel: tab, browsingMode: mode,
                                      onConfirm: { request = $0 },
                                      onConfirmBeforeDismiss: {
                                          request = $0
                                          startedBeforeDismissal = true
                                      })

                    try XCTUnwrap(sut.buttons.first).action()

                    XCTAssertEqual(startedBeforeDismissal, animation != .none)
                    XCTAssertNil(request?.confirmationUI)
                    if case .tab(let confirmedTab) = request?.scope {
                        XCTAssertEqual(confirmedTab.tab, tab.tab)
                    } else {
                        XCTFail("Expected chat tab to be cleared")
                    }
                }
            }
        }
    }

    func testWhenSlideToDeleteEnabledThenOtherScopedConfirmationsKeepExistingHandler() throws {
        mockFeatureFlagger.enabledFeatureFlags = [.slideToDelete]
        mockDataClearingCapability.isFireButtonRefinementsEnabled = true
        let contexts: [(ScopedFireConfirmationViewModel.FireContext, TabViewModel)] = [
            (.singleTab, createTabViewModel()),
            (.duckAIOnboarding, createAITabViewModel()),
            (.custom(title: "History", subtitle: "", action: "Delete"), createTabViewModel())
        ]
        for (context, tab) in contexts {
            var request: FireRequest?
            let sut = makeSUT(tabViewModel: tab, fireContext: context,
                              onConfirm: { request = $0 },
                              onConfirmBeforeDismiss: { _ in XCTFail("Scoped confirmation must keep animated dismissal") })

            try XCTUnwrap(sut.buttons.first).action()

            XCTAssertNotNil(request)
            XCTAssertNil(request?.confirmationUI)
        }
    }

    func testSlideRequiresFullForwardDragAndCompletesOnlyOnce() {
        var state = SlideToDeleteState()
        XCTAssertEqual(state.progress(translation: -20, travel: 200), 0)
        XCTAssertEqual(state.progress(translation: 100, travel: 200), 0.5)
        XCTAssertEqual(state.progress(translation: 300, travel: 200), 1)
        XCTAssertFalse(state.complete(translation: 0, travel: 200))
        XCTAssertFalse(state.complete(translation: -200, travel: 200))
        XCTAssertFalse(state.complete(translation: 188, travel: 200))
        XCTAssertFalse(state.complete(translation: 200, travel: 0))
        XCTAssertFalse(state.isComplete)
        XCTAssertTrue(state.complete(translation: 190, travel: 200))
        XCTAssertTrue(state.isComplete)
        XCTAssertFalse(state.complete(translation: 200, travel: 200))
    }

    func testSlideHapticRearmsWhenMovingBelowCompletionThreshold() {
        var state = SlideToDeleteState()
        XCTAssertFalse(state.updateDrag(translation: -200, travel: 200))
        XCTAssertFalse(state.updateDrag(translation: 200, travel: 0))
        XCTAssertFalse(state.updateDrag(translation: 188, travel: 200))
        XCTAssertTrue(state.updateDrag(translation: 190, travel: 200))
        XCTAssertFalse(state.isComplete)
        XCTAssertFalse(state.updateDrag(translation: 200, travel: 200))
        XCTAssertFalse(state.updateDrag(translation: 189, travel: 200))
        XCTAssertTrue(state.updateDrag(translation: 191, travel: 200))
        XCTAssertFalse(state.updateDrag(translation: 200, travel: 200))
        XCTAssertFalse(state.complete(translation: 100, travel: 200))
        XCTAssertFalse(state.isComplete)
    }

    func testSlideHapticResetsAfterCancelledDrag() {
        var state = SlideToDeleteState()
        XCTAssertTrue(state.updateDrag(translation: 190, travel: 200))
        XCTAssertFalse(state.complete(translation: 100, travel: 200))
        state.resetDrag()
        XCTAssertFalse(state.updateDrag(translation: 188, travel: 200))
        XCTAssertTrue(state.updateDrag(translation: 190, travel: 200))
    }

    func testCompletedSlideDoesNotProvideMoreHaptics() {
        var state = SlideToDeleteState()
        XCTAssertTrue(state.updateDrag(translation: 190, travel: 200))
        XCTAssertTrue(state.complete(translation: 200, travel: 200))
        state.resetDrag()
        XCTAssertFalse(state.updateDrag(translation: 200, travel: 200))
    }

    func testFastSlideRequestsHapticWhenOnlyReleaseReachesThreshold() {
        var state = SlideToDeleteState()
        XCTAssertFalse(state.updateDrag(translation: 150, travel: 200))
        XCTAssertTrue(state.endDrag(translation: 200, travel: 200))
        XCTAssertTrue(state.isComplete)
        XCTAssertFalse(state.endDrag(translation: 200, travel: 200))
    }

    func testReleaseDoesNotRepeatThresholdHaptic() {
        var state = SlideToDeleteState()
        XCTAssertTrue(state.updateDrag(translation: 195, travel: 200))
        XCTAssertFalse(state.endDrag(translation: 200, travel: 200))
        XCTAssertTrue(state.isComplete)
    }

    func testReversingAfterThresholdDoesNotCompleteOnPartialRelease() {
        var state = SlideToDeleteState()
        XCTAssertTrue(state.updateDrag(translation: 200, travel: 200))
        XCTAssertFalse(state.updateDrag(translation: 100, travel: 200))
        XCTAssertFalse(state.endDrag(translation: 100, travel: 200))
        XCTAssertFalse(state.isComplete)
        XCTAssertTrue(state.endDrag(translation: 190, travel: 200))
        XCTAssertTrue(state.isComplete)
    }

    func testSlideTouchFeedbackFiresOncePerTouchAndRearmsAfterRelease() {
        let feedback = SlideToDeleteFeedback()
        let view = UIView()
        feedback.attach(to: view)
        XCTAssertTrue(feedback.beginTouch())
        XCTAssertFalse(feedback.beginTouch())
        feedback.endTouch()
        XCTAssertTrue(feedback.beginTouch())
        XCTAssertFalse(feedback.beginTouch())
        feedback.endTouch()
    }

    func testSlideStyleHonorsOriginalAndFallsBackForUnsupportedGlass() {
        XCTAssertEqual(SlideToDeleteStyle.defaultValue.resolved(isGlassAvailable: true), .glass)
        XCTAssertEqual(SlideToDeleteStyle.defaultValue.resolved(isGlassAvailable: false), .original)
        XCTAssertEqual(SlideToDeleteStyle.original.resolved(isGlassAvailable: true), .original)
        XCTAssertEqual(SlideToDeleteStyle.original.resolved(isGlassAvailable: false), .original)
        XCTAssertEqual(SlideToDeleteStyle.glass.resolved(isGlassAvailable: true), .glass)
        XCTAssertEqual(SlideToDeleteStyle.glass.resolved(isGlassAvailable: false), .original)
    }

    // MARK: - Settings Button

    func testWhenSettingsButtonFlagOnThenFireButtonSheetOpensSettingsAndFiresPixel() throws {
        mockFeatureFlagger.enabledFeatureFlags = [.fireSheetSettingsButton]
        var didOpenSettings = false

        let sut = makeSUT(tabViewModel: createTabViewModel(), source: .tabSwitcher, onOpenSettings: { didOpenSettings = true })
        sut.onOpenSettings?()

        XCTAssertTrue(didOpenSettings)
        XCTAssertEqual(pixelFiring.actualFireCalls.count, 1)
        let fireCall = try XCTUnwrap(pixelFiring.actualFireCalls.first)
        XCTAssertEqual(fireCall.pixel.name, "fire_confirmation-settings-tapped")
        XCTAssertEqual(fireCall.pixel.parameters, ["source": "tabSwitcher"])
        XCTAssertEqual(fireCall.frequency, .dailyAndCount)
    }

    func testWhenSettingsButtonFlagOffThenSheetHasNoSettingsButton() {
        mockFeatureFlagger.enabledFeatureFlags = []

        let sut = makeSUT(tabViewModel: createTabViewModel(), onOpenSettings: { })

        XCTAssertNil(sut.onOpenSettings)
    }

    func testWhenSheetIsNotFromFireButtonThenItHasNoSettingsButton() {
        mockFeatureFlagger.enabledFeatureFlags = [.fireSheetSettingsButton]

        let sut = makeSUT(tabViewModel: createTabViewModel(), fireContext: .singleTab, onOpenSettings: { })

        XCTAssertNil(sut.onOpenSettings)
    }

    func testWhenFireOnboardingDialogIsShowingThenSheetHasNoSettingsButton() {
        mockFeatureFlagger.enabledFeatureFlags = [.fireSheetSettingsButton]
        let daxDialogsManager = MockDaxDialogsManager()
        daxDialogsManager.isShowingFireDialog = true

        let sut = makeSUT(tabViewModel: createTabViewModel(),
                          fireContext: .default(daxDialogsManager: daxDialogsManager),
                          onOpenSettings: { })

        XCTAssertNil(sut.onOpenSettings)
    }

    func testWhenChatsSheetsShowSettingsButtonThenPixelNamesTheirSource() throws {
        mockFeatureFlagger.enabledFeatureFlags = [.fireSheetSettingsButton]
        let cases: [(ScopedFireConfirmationViewModel.FireContext, String)] = [
            (.deleteChats(count: 2, onDelete: { }), "chatHistory"),
            (.contextualChat(onDelete: { }), "contextualChat")
        ]

        for (fireContext, expectedSource) in cases {
            let sut = makeSUT(tabViewModel: nil, fireContext: fireContext, onOpenSettings: { })
            try XCTUnwrap(sut.onOpenSettings)()

            XCTAssertEqual(pixelFiring.actualFireCalls.last?.pixel.parameters, ["source": expectedSource])
        }
    }

    // MARK: - subtitle Tests - Duck.ai Chats Not Deleted

    func testWhenWebTabSignOutWarningsUsedUpThenChatsNoticeShowsThreeTimesThenNothing() {
        let tabViewModel = createTabViewModel()

        let subtitles = (0..<6).map { _ in makeNoticeSUT(tabViewModel: tabViewModel, hasDuckAIChats: true).subtitle }

        XCTAssertEqual(subtitles, [
            UserText.scopedFireConfirmationSignOutWarning,
            UserText.scopedFireConfirmationSignOutWarning,
            UserText.scopedFireConfirmationChatsNotDeletedHint,
            UserText.scopedFireConfirmationChatsNotDeletedHint,
            UserText.scopedFireConfirmationChatsNotDeletedHint,
            nil
        ])
    }

    func testWhenChatsNoticeConditionsNotMetThenWebTabSubtitleIsNil() {
        let tabViewModel = createTabViewModel()
        mockKeyValueStore.set(2, forKey: "com.duckduckgo.fire.signOutWarningShowCount")

        XCTAssertNil(makeNoticeSUT(tabViewModel: tabViewModel, hasDuckAIChats: false).subtitle, "no chats")
        XCTAssertNil(makeNoticeSUT(tabViewModel: tabViewModel, browsingMode: .fire, hasDuckAIChats: true).subtitle, "fire mode")

        mockAppSettings.autoClearAIChatHistory = true
        XCTAssertNil(makeNoticeSUT(tabViewModel: tabViewModel, hasDuckAIChats: true).subtitle, "Delete All already deletes chats")
    }

    func testWhenChatsNoticeEnabledThenOtherSubtitlesTakePriority() {

        XCTAssertEqual(makeNoticeSUT(tabViewModel: createAITabViewModel(), hasDuckAIChats: true).subtitle,
                       UserText.scopedFireConfirmationDeleteThisChatDescription)
        XCTAssertEqual(makeNoticeSUT(tabViewModel: TabViewModel(tab: Tab(supportsTabHistory: false), historyManager: mockHistoryManager),
                               hasDuckAIChats: true).subtitle,
                       UserText.scopedFireConfirmationNewTabsInfo)

        mockDownloadManager.downloadList = [createRunningDownload()]
        XCTAssertEqual(makeNoticeSUT(tabViewModel: createTabViewModel(), hasDuckAIChats: true).subtitle,
                       UserText.scopedFireConfirmationDownloadsWarning)
    }

    func testWhenSheetHasNoSettingsButtonThenChatsNoticeIsHidden() {
        mockKeyValueStore.set(2, forKey: "com.duckduckgo.fire.signOutWarningShowCount")

        XCTAssertNotNil(makeNoticeSUT(tabViewModel: createTabViewModel()).subtitle)

        XCTAssertNil(makeNoticeSUT(tabViewModel: createTabViewModel(), isSettingsButtonFlagOn: false).subtitle)
    }

    func testWhenNoTabViewModelThenChatsNoticeShowsOnlyInTabSwitcher() {

        let tabSwitcher = makeNoticeSUT(tabViewModel: nil, source: .tabSwitcher, hasDuckAIChats: true)
        XCTAssertEqual(tabSwitcher.subtitle, UserText.scopedFireConfirmationChatsNotDeletedHint)
        XCTAssertEqual(tabSwitcher.subtitleAccessibilityLabel, UserText.scopedFireConfirmationChatsNotDeletedHintAccessibilityLabel)
        XCTAssertNil(makeNoticeSUT(tabViewModel: nil, source: .settings, hasDuckAIChats: true).subtitle)
        XCTAssertNil(makeNoticeSUT(tabViewModel: nil, source: .tabSwitcher, browsingMode: .fire, hasDuckAIChats: true).subtitle)
    }

    // MARK: - Helpers

    /// A sheet that can show the chats notice: it has the settings button the notice points to.
    private func makeNoticeSUT(tabViewModel: TabViewModel?,
                               source: FireRequest.Source = .browsing,
                               browsingMode: BrowsingMode = .normal,
                               hasDuckAIChats: Bool = true,
                               isSettingsButtonFlagOn: Bool = true) -> ScopedFireConfirmationViewModel {
        mockFeatureFlagger.enabledFeatureFlags = isSettingsButtonFlagOn ? [.fireSheetSettingsButton] : []
        return makeSUT(tabViewModel: tabViewModel, source: source, browsingMode: browsingMode, hasDuckAIChats: hasDuckAIChats, onOpenSettings: { })
    }

    private func makeSUT(tabViewModel: TabViewModel?,
                         source: FireRequest.Source = .browsing,
                         fireContext: ScopedFireConfirmationViewModel.FireContext = .default(daxDialogsManager: MockDaxDialogsManager()),
                         isSingleTab: Bool = false,
                         browsingMode: BrowsingMode = .normal,
                         hasDuckAIChats: Bool = false,
                         onConfirm: @escaping (FireRequest) -> Void = { _ in },
                         onCancel: @escaping () -> Void = { },
                         onOpenSettings: (() -> Void)? = nil,
                         onConfirmBeforeDismiss: ((FireRequest) -> Void)? = nil) -> ScopedFireConfirmationViewModel {
        return ScopedFireConfirmationViewModel(tabViewModel: tabViewModel,
                                               source: source,
                                               fireContext: fireContext,
                                               isSingleTab: isSingleTab,
                                               downloadManager: mockDownloadManager,
                                               keyValueStore: mockKeyValueStore,
                                               appSettings: mockAppSettings,
                                               dataClearingCapability: mockDataClearingCapability,
                                               featureFlagger: mockFeatureFlagger,
                                               pixelFiring: pixelFiring,
                                               browsingMode: browsingMode,
                                               hasDuckAIChats: hasDuckAIChats,
                                               onConfirm: onConfirm,
                                               onCancel: onCancel,
                                               onOpenSettings: onOpenSettings,
                                               onConfirmBeforeDismiss: onConfirmBeforeDismiss)
    }
    
    private func createTabViewModel() -> TabViewModel {
        let tab = Tab()
        return TabViewModel(tab: tab, historyManager: mockHistoryManager)
    }
    
    private func createAITab() -> Tab {
        let aiChatURL = URL(string: "https://duckduckgo.com/?ia=chat")!
        let link = Link(title: "AI Chat", url: aiChatURL)
        return Tab(link: link)
    }

    private func createAITabViewModel() -> TabViewModel {
        let aiTab = createAITab()
        return TabViewModel(tab: aiTab, historyManager: mockHistoryManager)
    }
    
    private func createRunningDownload(temporary: Bool = false) -> Download {
        let mockSession = MockDownloadSession()
        mockSession.isRunning = true
        return Download(url: URL(string: "https://example.com/file.zip")!,
                        filename: "file.zip",
                        mimeType: .unknown,
                        temporary: temporary,
                        downloadSession: mockSession)
    }
}

// MARK: - MockKeyValueStore

private class MockKeyValueStore: KeyValueStoring {
    private var storage: [String: Any] = [:]
    
    func object(forKey defaultName: String) -> Any? {
        storage[defaultName]
    }
    
    func set(_ value: Any?, forKey defaultName: String) {
        storage[defaultName] = value
    }
    
    func removeObject(forKey defaultName: String) {
        storage.removeValue(forKey: defaultName)
    }
}
