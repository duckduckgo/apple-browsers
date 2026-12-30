//
//  PopoverSuggestionsCoordinatorTests.swift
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

import AIChat
import BrowserServicesKitTestsUtils
import Onboarding
import RemoteMessaging
@_spi(Testing) import Subscription
import SwiftUI
import XCTest
@testable import DuckDuckGo

@MainActor
final class PopoverSuggestionsCoordinatorTests: XCTestCase {

    private var sut: PopoverSuggestionsCoordinator!
    private var tray: SuggestionTrayViewController!
    private var host: PopoverHost!

    override func setUp() async throws {
        try await super.setUp()
        host = PopoverHost()
        tray = makeTray()
        tray.loadViewIfNeeded()
        sut = PopoverSuggestionsCoordinator(
            dependencies: .init(historyManager: MockHistoryManager(),
                                bookmarksDatabase: MockBookmarksDatabase.make(),
                                featureFlagger: MockFeatureFlagger(),
                                aiChatSettings: MockAIChatSettingsProvider(),
                                appSettings: AppSettingsMock(),
                                privacyConfigurationManager: MockPrivacyConfigurationManager(),
                                aiChatSyncCleaner: nil,
                                duckAiNativeStorageHandler: nil,
                                tabsModelProvider: { TabsModel(desktop: true) },
                                isFireTab: { true }),
            tray: tray,
            host: host,
            navigationDelegate: host)
    }

    override func tearDown() async throws {
        sut.teardown()
        sut = nil
        tray = nil
        host = nil
        try await super.tearDown()
    }

    func testLateDuckAIResultsDoNotReopenThePopoverWhileAnotherListHidesIt() throws {
        sut.present(.duckAISuggestions(query: "@"))
        let lateResults = try XCTUnwrap(tray.onPopoverDuckAIContentChanged)
        host.updateCount = 0
        lateResults(true)
        XCTAssertGreaterThan(host.updateCount, 0, "Late results re-present a Duck.ai list that is current")

        sut.present(.none)
        host.updateCount = 0
        lateResults(true)

        XCTAssertEqual(host.updateCount, 0)
    }

    private func makeTray() -> SuggestionTrayViewController {
        let favorites = MockFavoritesListInteracting()
        let appSettings = AppSettingsMock()
        return SuggestionTrayViewController(
            favoritesViewModel: favorites,
            bookmarksDatabase: MockBookmarksDatabase.make(),
            historyManager: MockHistoryManager(),
            tabsModelProvider: { TabsModel(desktop: true) },
            featureFlagger: MockFeatureFlagger(),
            appSettings: appSettings,
            aiChatSettings: MockAIChatSettingsProvider(),
            featureDiscovery: MockFeatureDiscovery(),
            newTabPageDependencies: .init(
                favoritesModel: favorites,
                homePageMessagesConfiguration: HomePageMessagesConfigurationMock(homeMessages: []),
                subscriptionDataReporting: nil,
                newTabDialogFactory: DialogFactory(),
                newTabDaxDialogManager: MockDaxDialogsManager(),
                onboardingFlowProvider: OnboardingFlow(),
                faviconLoader: MockFavoritesFaviconLoading(),
                faviconsCache: MockFavoritesFaviconCaching(),
                remoteMessagingActionHandler: MockRemoteMessagingActionHandler(),
                remoteMessagingImageLoader: MockRemoteMessagingImageLoader(),
                remoteMessagingPixelReporter: nil,
                appSettings: appSettings,
                subscriptionManager: SubscriptionManagerMock(),
                internalUserCommands: NoDebugCommands(),
                floatingUIManager: FloatingUIOff()),
            productSurfaceTelemetry: MockProductSurfaceTelemetry(),
            hideBorder: false)
    }
}

private final class PopoverHost: PopoverSuggestionsHosting, SuggestionTrayDuckAINavigationDelegate {
    var updateCount = 0

    func showPopoverSearchList(query: String) { updateCount += 1 }
    func showPopoverDuckAIList(query: String) { updateCount += 1 }
    func showPopoverFavorites() -> Bool {
        updateCount += 1
        return false
    }
    func hidePopover() { updateCount += 1 }

    func suggestionTrayDidSelectDuckAI(_ selection: DuckAISuggestionsSelection) {}
    func suggestionTrayDidDeleteDuckAIURLSuggestion() {}
    func suggestionTrayRequestsDuckAIChatDeletionConfirmation(for chat: AIChatSuggestion,
                                                              sourceRect: CGRect,
                                                              onConfirm: @escaping () -> Void,
                                                              onCancel: @escaping () -> Void) {}
}

private final class OnboardingFlow: OnboardingFlowProviding {
    var currentOnboardingFlow: OnboardingFlowType = .default
}

private struct NoDebugCommands: URLBasedDebugCommands {
    func handle(url: URL) -> Bool { false }
}

private struct FloatingUIOff: FloatingUIManaging {
    let isFloatingUIEnabled = false
    let isFloatingTabSwitcherEnabled = false
    let isDuckAIAndInputLiquidGlassEnabled = false
}

private struct DialogFactory: NewTabDaxDialogProviding {
    func createDaxDialog(for homeDialog: DaxDialogs.HomeScreenSpec,
                         onCompletion: @escaping (Bool) -> Void,
                         onManualDismiss: @escaping () -> Void) -> some View { EmptyView() }

    func createDuckAIFireOnboardingCompletionDialog(message: String, onDismiss: @escaping () -> Void) -> AnyView { AnyView(EmptyView()) }

    func createEndOfJourneyDialog(content: OnboardingEndOfJourneyContent,
                                  onAction: @escaping (OnboardingEndOfJourneyAction) -> Void) -> AnyView { AnyView(EmptyView()) }
}
