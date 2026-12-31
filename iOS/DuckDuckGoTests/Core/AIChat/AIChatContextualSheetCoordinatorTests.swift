//
//  AIChatContextualSheetCoordinatorTests.swift
//  DuckDuckGo
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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
@testable import AIChat
import BrowserServicesKit
import BrowserServicesKitTestsUtils
import Combine
import AppTelemetry
import DuckAiDataStore
import WebKit
@testable import DuckDuckGo

final class AIChatContextualSheetCoordinatorTests: XCTestCase {

    @MainActor
    func testContextualDepartureCancelsPermissionButKeepsBindingUntilClearActiveChat() async throws {
        let fixture = BrowserToolsBridgeFixture()
        defer { fixture.cleanUp() }
        sut.browserToolsOwner = fixture.owner
        sut.browserToolsService = fixture.service
        sut.browserToolScopeFactory = { [weak fixture] in fixture?.makeScope() }
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        let sheet = try XCTUnwrap(sut.sheetViewController)
        sheet.loadViewIfNeeded()
        let webController = try XCTUnwrap(sut.browserToolsWebViewController)
        webController.browserToolsPermissionPresenter = fixture.presenter
        sut.browserToolsPermissionPresenter = fixture.presenter
        webController.configureContentHandler(with: fixture.script)
        fixture.script.webView = fixture.webView
        guard case .granted(_, let performExecution) = try await fixture.authorizeListing() else {
            return XCTFail("Expected native authorization")
        }
        sut.tabWillLeaveScreen()
        sut.parkSurfaceForResize(animated: false)
        sut.tabDidReturnToScreen(presentedFrom: host)
        XCTAssertTrue(sut.sheetViewController === sheet)
        let retained = await performExecution { .success([:]) }
        XCTAssertNil(retained)
        let allowed = await fixture.invoke()
        XCTAssertEqual(allowed, fixture.success)
        guard case .granted(_, let performAfterClearing) = try await fixture.authorizeListing() else {
            return XCTFail("Expected native authorization")
        }
        sut.clearActiveChat()
        let cancelled = await performAfterClearing {
            XCTFail("Cleared chat must not execute")
            return .success([:])
        }
        XCTAssertNil(cancelled)
        let detached = await fixture.invoke()
        XCTAssertEqual(detached, .failure(callId: "call", error: .unavailable))
        let lateScript = AIChatUserScript(handler: fixture.handler, debugSettings: AIChatDebugSettings(userDefault: fixture.defaults))
        webController.configureContentHandler(with: lateScript)
        lateScript.webView = fixture.webView
        let lateInvocation = await fixture.handler.executeClientTool(params: fixture.params(), source: lateScript)
        XCTAssertEqual(lateInvocation, .failure(callId: "call", error: .unavailable))
        XCTAssertNil(webController.browserToolScopeFactory)
    }

    // MARK: - Mocks

    private final class MockPageContextHandler: AIChatPageContextHandling {
        var triggerContextCollectionCallCount = 0
        var lastTriggerContextCollectionTrigger: PageContextExtractionTrigger?
        var triggerContextCollectionReturnValue = true
        var clearCallCount = 0
        var clearAttachedContextCallCount = 0
        var resubscribeCallCount = 0
        var onTriggerContextCollection: (() -> Void)?

        private let contextSubject = CurrentValueSubject<AIChatPageContext?, Never>(nil)
        var contextPublisher: AnyPublisher<AIChatPageContext?, Never> {
            contextSubject.eraseToAnyPublisher()
        }

        private let documentReadInProgressSubject = CurrentValueSubject<Bool, Never>(false)
        var documentReadInProgressPublisher: AnyPublisher<Bool, Never> {
            documentReadInProgressSubject.eraseToAnyPublisher()
        }

        func sendContext(_ context: AIChatPageContext?) {
            contextSubject.send(context)
        }

        func sendDocumentReadInProgress(_ inProgress: Bool) {
            documentReadInProgressSubject.send(inProgress)
        }

        private let userReadFailureSubject = PassthroughSubject<PageContextExtractionOutcome, Never>()
        var userReadFailurePublisher: AnyPublisher<PageContextExtractionOutcome, Never> {
            userReadFailureSubject.eraseToAnyPublisher()
        }

        func sendDocumentTooLarge() {
            userReadFailureSubject.send(.prevented(PageContextExtractionOutcome.documentTooLargeCategory))
        }

        var isCurrentPageAttachableReturnValue = true
        var reportAttachabilityMeasurementCallCount = 0
        var lastReportAttachabilityMeasurementTrigger: PageContextExtractionTrigger?

        func triggerContextCollection(trigger: PageContextExtractionTrigger) -> Bool {
            triggerContextCollectionCallCount += 1
            lastTriggerContextCollectionTrigger = trigger
            onTriggerContextCollection?()
            return triggerContextCollectionReturnValue
        }

        func isCurrentPageAttachable() -> Bool {
            isCurrentPageAttachableReturnValue
        }

        func reportAttachabilityMeasurement(trigger: PageContextExtractionTrigger) {
            reportAttachabilityMeasurementCallCount += 1
            lastReportAttachabilityMeasurementTrigger = trigger
        }

        func clear() {
            clearCallCount += 1
            contextSubject.send(nil)
        }

        func resubscribe() {
            resubscribeCallCount += 1
        }

        func clearAttachedContext() {
            clearAttachedContextCallCount += 1
            contextSubject.send(nil)
        }
    }

    private final class MockDelegate: AIChatContextualSheetCoordinatorDelegate {
        var didRequestToLoadURLs: [URL] = []
        var onLoad: (() -> Void)?
        var didRequestExpandURLs: [URL] = []
        var openSettingsCallCount = 0
        var openSyncSettingsCallCount = 0

        func aiChatContextualSheetCoordinator(_ coordinator: AIChatContextualSheetCoordinator, didRequestToLoad url: URL) {
            didRequestToLoadURLs.append(url)
            onLoad?()
        }

        func aiChatContextualSheetCoordinator(_ coordinator: AIChatContextualSheetCoordinator, didRequestToLoadClosingSheet url: URL) -> Bool {
            didRequestToLoadURLs.append(url)
            return true
        }

        func aiChatContextualSheetCoordinator(_ coordinator: AIChatContextualSheetCoordinator, didRequestExpandWithURL url: URL,
                                              entrySource: AIChatEntryPointSource) {
            didRequestExpandURLs.append(url)
        }

        var viewAllChatsCallCount = 0

        func aiChatContextualSheetCoordinatorDidRequestViewAllChats(_ coordinator: AIChatContextualSheetCoordinator) {
            viewAllChatsCallCount += 1
        }

        func aiChatContextualSheetCoordinatorDidRequestOpenSettings(_ coordinator: AIChatContextualSheetCoordinator) {
            openSettingsCallCount += 1
        }

        func aiChatContextualSheetCoordinatorDidRequestOpenSyncSettings(_ coordinator: AIChatContextualSheetCoordinator) {
            openSyncSettingsCallCount += 1
        }

        func aiChatContextualSheetCoordinatorDidRequestOpenDataClearingSettings(_ coordinator: AIChatContextualSheetCoordinator) {}

        var contextualChatURLUpdates: [URL?] = []

        func aiChatContextualSheetCoordinator(_ coordinator: AIChatContextualSheetCoordinator, didUpdateContextualChatURL url: URL?) {
            contextualChatURLUpdates.append(url)
        }

        func aiChatContextualSheetCoordinator(_ coordinator: AIChatContextualSheetCoordinator, didRequestOpenDownloadWithFileName fileName: String) {
        }

        var deletedChatIDs: [String] = []

        func aiChatContextualSheetCoordinator(_ coordinator: AIChatContextualSheetCoordinator, didRequestDeleteChatWithID chatID: String) {
            deletedChatIDs.append(chatID)
        }

        var newVoiceChatCallCount = 0

        func aiChatContextualSheetCoordinatorDidRequestNewVoiceChat(_ coordinator: AIChatContextualSheetCoordinator) {
            newVoiceChatCallCount += 1
        }

        var submittedPromptOrigins: [AIChatEntryPointSource?] = []

        func aiChatContextualSheetCoordinator(_ coordinator: AIChatContextualSheetCoordinator,
                                              didSubmitDuckAIPromptWithOrigin origin: AIChatEntryPointSource?) {
            submittedPromptOrigins.append(origin)
        }

        var closedSurfaceCount = 0
        var closedWithDeletedChat: [Bool] = []

        func aiChatContextualSheetCoordinatorDidCloseSurface(_ coordinator: AIChatContextualSheetCoordinator, chatDeleted: Bool) {
            closedSurfaceCount += 1
            closedWithDeletedChat.append(chatDeleted)
        }

        var newChatCount = 0

        func aiChatContextualSheetCoordinatorDidStartNewChat(_ coordinator: AIChatContextualSheetCoordinator) {
            newChatCount += 1
        }
    }

    private final class MockPresentingViewController: UIViewController {
        var presentedVC: UIViewController?
        var presentAnimated: Bool?
        var presentCallCount = 0

        override func present(_ viewControllerToPresent: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
            presentedVC = viewControllerToPresent
            presentAnimated = flag
            presentCallCount += 1
            completion?()
        }
    }

    private final class MockFloatingInputFeature: AIChatContextualFloatingInputFeatureProviding {
        var isAvailable = false
    }

    /// Takes the sheet in as a child without loading its view, the way the iPad sidebar adopts it.
    private final class RecordingSidebarHost: UIViewController, AIChatContextualSidebarHosting {
        var canPresentContextualSidebar = true
        /// Off, modal presentations are only counted. On, they really happen, which needs the host in a window.
        var presentsModally = false
        /// On, an animated dismissal leaves the child in place, as the column does while it slides out.
        var holdsDismissals = false
        var sidebarPresentations: [UIViewController] = []
        var sidebarPresentationsAnimated: [Bool] = []
        var sidebarDismissals: [UIViewController] = []
        var sidebarDetachments: [UIViewController] = []
        var modalPresentationCount = 0
        var onDismiss: (() -> Void)?
        private weak var slidingOutViewController: UIViewController?

        func presentContextualSidebar(_ viewController: UIViewController, animated: Bool, coversPage: Bool) {
            sidebarPresentations.append(viewController)
            sidebarPresentationsAnimated.append(animated)
            slidingOutViewController = nil
            guard viewController.parent !== self else { return }
            addChild(viewController)
            viewController.didMove(toParent: self)
        }

        func isContextualSidebarShowing(_ viewController: UIViewController) -> Bool {
            viewController.parent === self && viewController !== slidingOutViewController
        }

        func dismissContextualSidebar(_ viewController: UIViewController, animated: Bool, completion: (() -> Void)?) {
            sidebarDismissals.append(viewController)
            onDismiss?()
            guard !holdsDismissals || !animated else {
                slidingOutViewController = viewController
                return
            }
            viewController.willMove(toParent: nil)
            viewController.removeFromParent()
            completion?()
        }

        func detachContextualSidebar(_ viewController: UIViewController, animated: Bool) {
            sidebarDetachments.append(viewController)
            viewController.willMove(toParent: nil)
            viewController.removeFromParent()
        }

        override func present(_ viewControllerToPresent: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
            modalPresentationCount += 1
            guard presentsModally else {
                completion?()
                return
            }
            super.present(viewControllerToPresent, animated: false, completion: completion)
        }
    }

    @MainActor
    private final class MockSelectionJourneyInstrumentation: DuckAISelectionJourneyInstrumenting {
        var attachedCounts: [Int] = []
        var removedCounts: [Int] = []
        var dismissalCount = 0
        var selectionSuggestionsViewedCount = 0
        var selectedSuggestionActions: [AIChatTextSelectionAction?] = []
        var deliveryTimeoutCount = 0
        var promptSubmittedCount = 0
        var clearReasons: [DuckAISelectionJourneyWideEventData.TerminalReason] = []

        func selectionAttached(currentCount: Int) { attachedCounts.append(currentCount) }
        func selectionRemoved(remainingCount: Int) { removedCounts.append(remainingCount) }
        func surfaceDismissed() { dismissalCount += 1 }
        func selectionSuggestionsViewed() { selectionSuggestionsViewedCount += 1 }
        func selectionSuggestionSelected(_ action: AIChatTextSelectionAction?) { selectedSuggestionActions.append(action) }
        func selectionSuggestionDeliveryTimedOut() { deliveryTimeoutCount += 1 }
        func promptSubmitted() { promptSubmittedCount += 1 }
        func selectionsCleared(reason: DuckAISelectionJourneyWideEventData.TerminalReason) { clearReasons.append(reason) }
    }

    // MARK: - Properties

    private var sut: AIChatContextualSheetCoordinator!
    private var mockDelegate: MockDelegate!
    private var mockPresentingVC: MockPresentingViewController!
    private var mockNativeStorage: MockDuckAiChatStorage!
    private let savedChatID = "760d681e-9173-4abd-a120-d660783787e9"
    private lazy var savedChatURL = URL(string: "https://duckduckgo.com/?ia=chat&chatID=\(savedChatID)")!
    private var mockSettings: MockAIChatSettingsProvider!
    private var mockFeatureFlagger: MockFeatureFlagger!
    private var mockUnifiedToggleInputFeature: MockUnifiedToggleInputFeatureProvider!
    private var mockFloatingInputFeature: MockFloatingInputFeature!
    private var mockSelectionJourneyInstrumentation: MockSelectionJourneyInstrumentation!
    private var pixelHandler: AIChatContextualModePixelHandler!
    private var mockPageContextHandler: MockPageContextHandler!
    private var contentBlockingSubject: PassthroughSubject<ContentBlockingUpdating.NewContent, Never>!
    private var originatingTabURLSubject: CurrentValueSubject<URL?, Never>!
    private var didFinishTabURLSubject: CurrentValueSubject<URL?, Never>!
    private var cancellables: Set<AnyCancellable>!
    private var firedPixelEvents: [Pixel.Event] = []
    private var firedPixelKitEventNames: [String] = []
    private var pageReadExpiries: [DispatchWorkItem] = []

    // MARK: - Setup

    @MainActor
    override func setUp() {
        super.setUp()
        mockNativeStorage = MockDuckAiChatStorage()
        mockSettings = MockAIChatSettingsProvider()
        mockFeatureFlagger = MockFeatureFlagger()
        mockUnifiedToggleInputFeature = MockUnifiedToggleInputFeatureProvider()
        mockFloatingInputFeature = MockFloatingInputFeature()
        mockSelectionJourneyInstrumentation = MockSelectionJourneyInstrumentation()
        mockPageContextHandler = MockPageContextHandler()
        contentBlockingSubject = PassthroughSubject<ContentBlockingUpdating.NewContent, Never>()
        originatingTabURLSubject = CurrentValueSubject<URL?, Never>(nil)
        didFinishTabURLSubject = CurrentValueSubject<URL?, Never>(nil)
        firedPixelEvents = []
        firedPixelKitEventNames = []
        pageReadExpiries = []
        pixelHandler = AIChatContextualModePixelHandler(
            firePixel: { [weak self] event in self?.firedPixelEvents.append(event) },
            firePixelWithParameters: { [weak self] event, _ in self?.firedPixelEvents.append(event) },
            firePixelKitEvent: { [weak self] event, _ in self?.firedPixelKitEventNames.append(event.name) }
        )
        sut = makeSUT()
        mockDelegate = MockDelegate()
        mockPresentingVC = MockPresentingViewController()
        sut.delegate = mockDelegate
        cancellables = []
    }

    @MainActor
    private func makeSUT(isPad: Bool = false) -> AIChatContextualSheetCoordinator {
        AIChatContextualSheetCoordinator(
            voiceSearchHelper: MockVoiceSearchHelper(),
            aiChatSettings: mockSettings,
            privacyConfigurationManager: MockPrivacyConfigurationManager(),
            contentBlockingAssetsPublisher: contentBlockingSubject.eraseToAnyPublisher(),
            featureDiscovery: MockFeatureDiscovery(),
            featureFlagger: mockFeatureFlagger,
            unifiedToggleInputFeature: mockUnifiedToggleInputFeature,
            floatingInputFeature: mockFloatingInputFeature,
            isPad: isPad,
            pageContextHandler: mockPageContextHandler,
            tabURLPublishers: AIChatTabURLPublishers(
                originating: originatingTabURLSubject.eraseToAnyPublisher(),
                didFinish: didFinishTabURLSubject.eraseToAnyPublisher()
            ),
            duckAiNativeStorageHandler: mockNativeStorage,
            usageContextProvider: UsageContextProvider(),
            onboardingActivationRecorder: NullSubscriptionOnboardingActivationRecorder(),
            onboardingExperimentMetricStore: MockSubscriptionOnboardingExperimentMetricStore(),
            pixelHandler: pixelHandler,
            selectionJourneyInstrumentation: mockSelectionJourneyInstrumentation,
            schedulePageReadExpiry: { [unowned self] in pageReadExpiries.append($1) }
        )
    }

    override func tearDown() {
        sut = nil
        mockDelegate = nil
        mockPresentingVC = nil
        mockSettings = nil
        mockFeatureFlagger = nil
        mockUnifiedToggleInputFeature = nil
        mockFloatingInputFeature = nil
        mockSelectionJourneyInstrumentation = nil
        pixelHandler = nil
        mockPageContextHandler = nil
        contentBlockingSubject = nil
        originatingTabURLSubject = nil
        didFinishTabURLSubject = nil
        cancellables = nil
        super.tearDown()
    }

    // MARK: - iPad

    @MainActor
    func testWhenOnIPadThenTheContextualSheetBuildsTheUnifiedToggleInput() async {
        mockUnifiedToggleInputFeature.isAvailable = false
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatContextualUnifiedToggleInput]
        let iPadSUT = makeSUT(isPad: true)

        await sut.presentSheet(from: mockPresentingVC)
        await iPadSUT.presentSheet(from: MockPresentingViewController())

        XCTAssertNil(sut.persistentUTIHost)
        XCTAssertNotNil(iPadSUT.persistentUTIHost)
    }

    // MARK: - handleSelectionAction Tests

    @MainActor
    func testDismissingTabMentionsWhileSuggestionsLoadKeepsLoaderVisible() async throws {
        mockFloatingInputFeature.isAvailable = true
        mockUnifiedToggleInputFeature.isAvailable = true
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatContextualUnifiedToggleInput, .aiChatContextualAttachMoreTabs]
        await sut.presentFloatingInput(from: mockPresentingVC)
        let host = try XCTUnwrap(sut.persistentUTIHost)
        let floatingInput = try XCTUnwrap(sut.floatingInputViewController)
        XCTAssertEqual(sut.sessionState.viewState.suggestionsLoadState, .loading)

        host.onTabMentionVisibilityChanged?(true)
        host.onTabMentionVisibilityChanged?(false)
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }

        XCTAssertFalse(floatingInput.chipsViewController.view.isHidden)
        let container = try XCTUnwrap(floatingInput.chipsViewController.view.superview)
        XCTAssertEqual(container.alpha, 1)
        XCTAssertEqual(floatingInput.chipsViewController.startActionCount, 0)
        XCTAssertTrue(containsSuggestionsLoader(in: container))
    }

    @MainActor
    func testLoadingSuggestionsAfterEmptyContentRestoresFloatingContainerVisibility() async throws {
        mockFloatingInputFeature.isAvailable = true
        mockUnifiedToggleInputFeature.isAvailable = true
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatContextualUnifiedToggleInput, .aiChatContextualAttachMoreTabs]
        await sut.presentFloatingInput(from: mockPresentingVC)
        let host = try XCTUnwrap(sut.persistentUTIHost)
        let floatingInput = try XCTUnwrap(sut.floatingInputViewController)
        sut.sessionState.inputHasAttachedTabs = { true }
        sut.sessionState.refreshForAttachmentChange()
        host.onTabMentionVisibilityChanged?(true)
        host.onTabMentionVisibilityChanged?(false)
        let container = try XCTUnwrap(floatingInput.chipsViewController.view.superview)
        XCTAssertEqual(container.alpha, 0)

        sut.sessionState.inputHasAttachedTabs = { false }
        sut.sessionState.beginLoadingSuggestions()
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }

        XCTAssertEqual(container.alpha, 1)
        XCTAssertFalse(floatingInput.chipsViewController.view.isHidden)
        XCTAssertEqual(floatingInput.chipsViewController.startActionCount, 0)
        XCTAssertTrue(containsSuggestionsLoader(in: container))
    }

    @MainActor
    private func containsSuggestionsLoader(in view: UIView) -> Bool {
        view is AIChatSuggestionsLoadingView || view.subviews.contains { containsSuggestionsLoader(in: $0) }
    }

    @MainActor
    func testAttachSelectionAttachesAndPresentsTheSheet() async {
        await sut.handleSelectionAction(.ask, selection: .init(text: "selected text", url: URL(string: "https://example.com"), faviconBase64: nil), from: mockPresentingVC)

        XCTAssertEqual(sut.sessionState.attachedSelections.map(\.content), ["selected text"])
        XCTAssertEqual(mockSelectionJourneyInstrumentation.attachedCounts, [1])
        XCTAssertNotNil(sut.sheetViewController)
    }

    @MainActor
    func testLongPressImagePresentsAnUnsentDraftWithoutAutoAttachingThePage() async throws {
        mockSettings.isAutomaticContextAttachmentEnabled = true
        mockUnifiedToggleInputFeature.isAvailable = true
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatContextualUnifiedToggleInput, .aiChatTabSwitcherMenus]
        let context = makeTestContext()
        originatingTabURLSubject.send(try XCTUnwrap(URL(string: context.contextData.url)))

        let (download, finishDownload) = AsyncStream<Void>.makeStream()
        defer { finishDownload.finish() }
        let didPresent = await sut.presentSheetWithLongPressImage(from: mockPresentingVC, canPresent: { true }) { _ in
            var pendingDownload = download.makeAsyncIterator()
            _ = await pendingDownload.next()
            return nil
        }
        XCTAssertTrue(didPresent)
        XCTAssertTrue(mockPresentingVC.presentedVC is AIChatContextualSheetViewController)
        XCTAssertEqual(mockPageContextHandler.lastTriggerContextCollectionTrigger, .tabContent)

        mockPageContextHandler.sendContext(context)
        await waitForMainQueue()
        await sut.notifyPageChanged()
        XCTAssertEqual(mockPageContextHandler.lastTriggerContextCollectionTrigger, .tabContent)
        mockPageContextHandler.sendContext(context)
        await waitForMainQueue()

        let host = try XCTUnwrap(sut.persistentUTIHost)
        XCTAssertNil(host.chipViewModel.pendingAttachedContextData)
        XCTAssertNil(sut.sessionState.intendedAttachedContext)
        XCTAssertFalse(sut.sessionState.hasActiveChat)
        XCTAssertTrue(mockDelegate.submittedPromptOrigins.isEmpty)
    }

    @MainActor
    func testLongPressImageReopensWithoutAnUnsentAutomaticallyAttachedPage() async throws {
        mockSettings.isAutomaticContextAttachmentEnabled = true
        mockUnifiedToggleInputFeature.isAvailable = true
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatContextualUnifiedToggleInput, .aiChatTabSwitcherMenus]
        let context = makeTestContext()
        let url = try XCTUnwrap(URL(string: context.contextData.url))
        originatingTabURLSubject.send(url)
        await sut.presentSheet(from: mockPresentingVC)
        mockPageContextHandler.sendContext(context)
        await waitForMainQueue()

        let sheet = try XCTUnwrap(sut.sheetViewController)
        let host = try XCTUnwrap(sut.persistentUTIHost)
        XCTAssertEqual(host.chipViewModel.pendingAttachedContextData?.url, url.absoluteString)
        sut.aiChatContextualSheetViewControllerDidDismiss(sheet)

        let didPresent = await sut.presentSheetWithLongPressImage(from: mockPresentingVC, canPresent: { true }) { _ in nil }

        XCTAssertTrue(didPresent)
        XCTAssertTrue(mockPresentingVC.presentedVC === sheet)
        XCTAssertNil(host.chipViewModel.pendingAttachedContextData)
        XCTAssertEqual(mockPageContextHandler.lastTriggerContextCollectionTrigger, .tabContent)
    }

    @MainActor
    func testLongPressImageKeepsPageExplicitlyAttachedByUser() async throws {
        mockSettings.isAutomaticContextAttachmentEnabled = true
        mockUnifiedToggleInputFeature.isAvailable = true
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatContextualUnifiedToggleInput, .aiChatTabSwitcherMenus]
        let context = makeTestContext()
        originatingTabURLSubject.send(try XCTUnwrap(URL(string: context.contextData.url)))
        await sut.presentSheet(from: mockPresentingVC)
        let sheet = try XCTUnwrap(sut.sheetViewController)
        sut.sessionState.attachContextFromSuggestionTap(context)
        sut.aiChatContextualSheetViewControllerDidDismiss(sheet)

        let didPresent = await sut.presentSheetWithLongPressImage(from: mockPresentingVC, canPresent: { true }) { _ in nil }

        XCTAssertTrue(didPresent)
        let host = try XCTUnwrap(sut.persistentUTIHost)
        XCTAssertEqual(host.chipViewModel.pendingAttachedContextData?.url, context.contextData.url)
    }

    @MainActor
    func testLongPressImageRefreshesSuggestionsAfterClearingAPageFromAnotherDocument() async throws {
        mockSettings.isAutomaticContextAttachmentEnabled = true
        mockUnifiedToggleInputFeature.isAvailable = true
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatContextualUnifiedToggleInput, .aiChatTabSwitcherMenus]
        let source = makeTestContext(url: "https://example.com/first")
        originatingTabURLSubject.send(try XCTUnwrap(URL(string: source.contextData.url)))
        await sut.presentSheet(from: mockPresentingVC)
        let sheet = try XCTUnwrap(sut.sheetViewController)
        let host = try XCTUnwrap(sut.persistentUTIHost)
        sut.sessionState.attachContextFromSuggestionTap(source)
        XCTAssertEqual(host.chipViewModel.pendingAttachedContextData?.url, source.contextData.url)
        sut.aiChatContextualSheetViewControllerDidDismiss(sheet)
        let destination = makeTestContext(
            title: "Test Recipe",
            url: "https://example.com/second",
            pageTypeSignals: .init(jsonLdType: ["Recipe"], ogType: nil, lang: "")
        )
        originatingTabURLSubject.send(try XCTUnwrap(URL(string: destination.contextData.url)))

        let didPresent = await sut.presentSheetWithLongPressImage(from: mockPresentingVC, canPresent: { true }) { _ in nil }

        XCTAssertTrue(didPresent)
        XCTAssertNil(host.chipViewModel.pendingAttachedContextData)
        XCTAssertEqual(mockPageContextHandler.lastTriggerContextCollectionTrigger, .tabContent)

        // Let any queued clear finish before the page extraction returns.
        await yieldUntil({ self.sut.sessionState.suggestionsLoadState == .loaded }, timeout: 0.5)
        mockPageContextHandler.sendContext(destination)
        await yieldUntil { self.sut.sessionState.viewState.suggestions.contains { $0.id == "shopping-list" } }

        XCTAssertTrue(sut.sessionState.viewState.suggestions.contains { $0.id == "shopping-list" })
        XCTAssertNil(host.chipViewModel.pendingAttachedContextData)
    }

    @MainActor
    func testReopeningRetainedImageDraftDoesNotAutoAttachPage() async throws {
        mockSettings.isAutomaticContextAttachmentEnabled = true
        mockUnifiedToggleInputFeature.isAvailable = true
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatContextualUnifiedToggleInput, .aiChatTabSwitcherMenus]
        let context = makeTestContext()
        originatingTabURLSubject.send(try XCTUnwrap(URL(string: context.contextData.url)))

        let didPresent = await sut.presentSheetWithLongPressImage(from: mockPresentingVC, canPresent: { true }) { _ in nil }
        XCTAssertTrue(didPresent)
        let sheet = try XCTUnwrap(sut.sheetViewController)
        sut.sessionState.inputHasImageDraft = { true }
        sut.aiChatContextualSheetViewControllerDidDismiss(sheet)
        await sut.presentSheet(from: mockPresentingVC)
        mockPageContextHandler.sendContext(context)
        await waitForMainQueue()

        XCTAssertTrue(mockPresentingVC.presentedVC === sheet)
        XCTAssertEqual(mockPageContextHandler.lastTriggerContextCollectionTrigger, .tabContent)
        XCTAssertNil(sut.sessionState.intendedAttachedContext)
    }

    @MainActor
    func testExplicitPageAttachmentTakesPrecedenceOverPendingImageDraftSignals() async throws {
        mockSettings.isAutomaticContextAttachmentEnabled = true
        mockUnifiedToggleInputFeature.isAvailable = true
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatContextualUnifiedToggleInput, .aiChatTabSwitcherMenus]
        let context = makeTestContext()
        originatingTabURLSubject.send(try XCTUnwrap(URL(string: context.contextData.url)))

        let didPresent = await sut.presentSheetWithLongPressImage(from: mockPresentingVC, canPresent: { true }) { _ in nil }
        XCTAssertTrue(didPresent)
        let host = try XCTUnwrap(sut.persistentUTIHost)
        XCTAssertEqual(mockPageContextHandler.lastTriggerContextCollectionTrigger, .tabContent)
        host.onAttachRequested?()
        mockPageContextHandler.sendContext(context)
        await waitForMainQueue()

        XCTAssertEqual(host.chipViewModel.pendingAttachedContextData?.url, context.contextData.url)
    }

    @MainActor
    func testLongPressImageDoesNotPresentWithContextualInputDisabled() async {
        mockUnifiedToggleInputFeature.isAvailable = true
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatTabSwitcherMenus]

        let didPresent = await sut.presentSheetWithLongPressImage(from: mockPresentingVC, canPresent: { true }) { _ in
            XCTFail("An unavailable contextual input must not start loading the image")
            return nil
        }

        XCTAssertFalse(didPresent)
        XCTAssertNil(mockPresentingVC.presentedVC)
    }

    @MainActor
    func testNativePromptSubmissionWithoutPageContextCompletesSelectionJourneyAndReportsContextualOrigin() async throws {
        await sut.handleSelectionAction(.ask, selection: .init(text: "selected text", url: nil, faviconBase64: nil), from: mockPresentingVC)
        let sheet = try XCTUnwrap(sut.sheetViewController)
        XCTAssertEqual(sut.sessionState.chipState, .placeholder)

        sut.aiChatContextualSheetViewController(sheet, didSubmitPrompt: "What does this mean?", termsAccepted: false, suggestionId: nil)

        XCTAssertEqual(mockSelectionJourneyInstrumentation.promptSubmittedCount, 1)
        XCTAssertEqual(mockDelegate.submittedPromptOrigins, [.contextualChat])
    }

    @MainActor
    func testNativePromptSubmissionWithPageContextReportsContextualOrigin() async throws {
        await sut.presentSheet(from: mockPresentingVC)
        let sheet = try XCTUnwrap(sut.sheetViewController)
        sut.sessionState.attachContextFromSuggestionTap(makeTestContext())
        guard case .attached = sut.sessionState.chipState else {
            XCTFail("Expected page context to be attached")
            return
        }

        sut.aiChatContextualSheetViewController(sheet, didSubmitPrompt: "Summarize this page", termsAccepted: false, suggestionId: nil)

        XCTAssertEqual(mockDelegate.submittedPromptOrigins, [.contextualChat])
    }

    /// A chip never taps Ask, so its prompt goes out without claiming the Terms of Service.
    @MainActor
    func testWhenTheSummarizePageChipIsTappedInTheBasicInputThenThePromptCarriesTermsAcceptedFalse() async throws {
        await sut.presentSheet(from: mockPresentingVC)
        let sheet = try XCTUnwrap(sut.sheetViewController)
        var submittedTermsAccepted: [Bool] = []
        let cancellable = sut.sessionState.effects.sink { effect in
            if case .submitPrompt(_, _, let termsAccepted, _) = effect { submittedTermsAccepted.append(termsAccepted) }
        }
        defer { cancellable.cancel() }

        sheet.contextualInputViewController(AIChatContextualInputViewController(voiceSearchHelper: MockVoiceSearchHelper()),
                                            didSelectQuickAction: .summarizePage)

        XCTAssertEqual(submittedTermsAccepted, [false])
    }

    /// Without the input host the prompt reaches the web view through a sheet effect, after the tap has returned.
    @MainActor
    func testWhenTheSummarizePageChipIsTappedInTheBasicInputThenTheSubmitEffectIsMarkedAsASummary() async throws {
        await sut.presentSheet(from: mockPresentingVC)
        let sheet = try XCTUnwrap(sut.sheetViewController)
        var suggestionIds: [String?] = []
        let cancellable = sut.sessionState.effects.sink { effect in
            if case .submitPrompt(_, _, _, let suggestionId) = effect { suggestionIds.append(suggestionId) }
        }
        defer { cancellable.cancel() }

        sheet.contextualInputViewController(AIChatContextualInputViewController(voiceSearchHelper: MockVoiceSearchHelper()),
                                            didSelectQuickAction: .summarizePage)

        XCTAssertEqual(suggestionIds, ["summarize-page"])
    }

    @MainActor
    func testWhenAPromptIsTypedInTheBasicInputThenTheSubmitEffectIsNotMarked() async throws {
        await sut.presentSheet(from: mockPresentingVC)
        let sheet = try XCTUnwrap(sut.sheetViewController)
        var suggestionIds: [String?] = []
        let cancellable = sut.sessionState.effects.sink { effect in
            if case .submitPrompt(_, _, _, let suggestionId) = effect { suggestionIds.append(suggestionId) }
        }
        defer { cancellable.cancel() }

        sheet.contextualInputViewController(AIChatContextualInputViewController(voiceSearchHelper: MockVoiceSearchHelper()),
                                            didSubmitPrompt: "Summarize this page.")

        XCTAssertEqual(suggestionIds, [nil])
    }

    @MainActor
    func testSelectionSuggestionSignalsAreForwardedToJourneyInstrumentation() async throws {
        await sut.handleSelectionAction(.ask, selection: .init(text: "selected text", url: nil, faviconBase64: nil), from: mockPresentingVC)
        let sheet = try XCTUnwrap(sut.sheetViewController)

        sut.aiChatContextualSheetViewController(sheet, didSelectSelectionSuggestion: .summarize)
        sut.aiChatContextualSheetViewControllerDidViewSelectionSuggestions(sheet)
        sut.aiChatContextualSheetViewControllerSelectionSuggestionDeliveryTimedOut(sheet)

        XCTAssertEqual(mockSelectionJourneyInstrumentation.selectedSuggestionActions, [.summarize])
        XCTAssertEqual(mockSelectionJourneyInstrumentation.selectionSuggestionsViewedCount, 1)
        XCTAssertEqual(mockSelectionJourneyInstrumentation.deliveryTimeoutCount, 1)
    }

    @MainActor
    func testAttachSelectionPresentsFloatingInputWhenAvailableWithoutAttachingThePage() async {
        mockFloatingInputFeature.isAvailable = true
        mockUnifiedToggleInputFeature.isAvailable = true
        originatingTabURLSubject.send(URL(string: "https://example.com"))

        await sut.handleSelectionAction(.ask, selection: .init(text: "selected text", url: URL(string: "https://example.com"), faviconBase64: nil), from: mockPresentingVC)

        XCTAssertEqual(sut.sessionState.attachedSelections.map(\.content), ["selected text"])
        XCTAssertTrue(sut.isFloatingInputPresented)
        XCTAssertNil(sut.sheetViewController)
        XCTAssertEqual(mockPageContextHandler.lastTriggerContextCollectionTrigger, .tabContent)
    }

    // MARK: - Page read errors

    @MainActor
    func testWhenAPageTheUserAttachedCannotBeReadThenTheFooterSaysSoBriefly() async throws {
        let host = try await presentInputWithPageErrors(flagOn: true)

        host.onAttachRequested?()
        mockPageContextHandler.sendContext(nil)
        await yieldUntil { host.attachmentErrorMessage != nil }

        XCTAssertEqual(host.attachmentErrorMessage, UserText.aiChatAttachPageUnreadable)
    }

    @MainActor
    func testWhenAutomaticCollectionReturnsNothingThenTheFooterStaysQuiet() async throws {
        let host = try await presentInputWithPageErrors(flagOn: true)

        mockPageContextHandler.sendContext(makeTestContext())
        mockPageContextHandler.sendContext(nil)
        await waitForMainQueue()

        XCTAssertNil(host.attachmentErrorMessage)
    }

    @MainActor
    func testWhenTheAttachedDocumentIsTooLargeThenTheSizeErrorStaysUntilAPageIsRead() async throws {
        let host = try await presentInputWithPageErrors(flagOn: true)
        let tooLarge = UserText.aiChatAttachmentFileTooLarge(maxFileSizeMB: 30)

        host.onAttachRequested?()
        mockPageContextHandler.sendDocumentTooLarge()
        mockPageContextHandler.sendContext(nil)
        await yieldUntil { host.attachmentErrorMessage != nil }
        XCTAssertEqual(host.attachmentErrorMessage, tooLarge)

        host.onAttachRequested?()
        mockPageContextHandler.sendContext(makeTestContext())
        await yieldUntil { host.attachmentErrorMessage == nil }
        XCTAssertNil(host.attachmentErrorMessage)
    }

    @MainActor
    func testWhenAutomaticCollectionAttachesAPageThenTheSizeErrorClears() async throws {
        let host = try await presentInputWithPageErrors(flagOn: true)
        host.onAttachRequested?()
        mockPageContextHandler.sendDocumentTooLarge()
        mockPageContextHandler.sendContext(nil)
        await yieldUntil { host.attachmentErrorMessage != nil }

        mockPageContextHandler.sendContext(makeTestContext())
        await waitForMainQueue()

        XCTAssertNil(host.attachmentErrorMessage)
    }

    @MainActor
    func testWhenAUserReadOutlivesTheCollectionDeadlineThenALaterEmptyUpdateShowsNoError() async throws {
        let host = try await presentInputWithPageErrors(flagOn: true)
        host.onAttachRequested?()

        pageReadExpiries.last?.perform()
        mockPageContextHandler.sendContext(nil)
        await waitForMainQueue()

        XCTAssertNil(host.attachmentErrorMessage)
    }

    @MainActor
    func testWhenTheFlagIsOffThenAFailedAttachShowsNoFooterError() async throws {
        let host = try await presentInputWithPageErrors(flagOn: false)

        host.onAttachRequested?()
        mockPageContextHandler.sendContext(nil)
        await waitForMainQueue()

        XCTAssertNil(host.attachmentErrorMessage)
    }

    @MainActor
    private func presentInputWithPageErrors(flagOn: Bool) async throws -> AIChatContextualUTIHost {
        mockFloatingInputFeature.isAvailable = true
        mockUnifiedToggleInputFeature.isAvailable = true
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatContextualUnifiedToggleInput] + (flagOn ? [.aiChatPageContextErrors] : [])
        await sut.presentFloatingInput(from: mockPresentingVC)
        await waitForMainQueue()
        return try XCTUnwrap(sut.persistentUTIHost)
    }

    @MainActor
    private func waitForMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    @MainActor
    func testLearnMoreLeavingFloatingInputDoesNotReportAbandonment() async throws {
        mockFloatingInputFeature.isAvailable = true
        mockUnifiedToggleInputFeature.isAvailable = true
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatContextualUnifiedToggleInput]
        await sut.handleSelectionAction(.ask, selection: .init(text: "selected text", url: nil, faviconBase64: nil), from: mockPresentingVC)
        XCTAssertTrue(sut.isFloatingInputPresented)
        let host = try XCTUnwrap(sut.persistentUTIHost)
        let input = try XCTUnwrap(sut.floatingInputViewController?.children.compactMap { $0 as? UnifiedToggleInputViewController }.first)
        let attachment = UnifiedToggleInputAttachment.image(AIChatImageAttachment(image: UIImage(), fileName: "retained.jpg"))
        input.addAttachment(attachment)
        host.setText("Keep this draft")
        firedPixelEvents = []
        let url = try XCTUnwrap(URL(string: "https://duckduckgo.com/duckduckgo-help-pages/duckai/ai-chat-privacy"))

        sut.openInNewTabLeavingCurrentSurface(url)

        XCTAssertFalse(sut.isFloatingInputPresented)
        XCTAssertEqual(mockDelegate.didRequestToLoadURLs, [url])
        XCTAssertFalse(firedPixelEvents.contains(.aiChatContextualFloatingInputDismissedWithoutSubmission))
        XCTAssertEqual(host.attachmentCount, 1)

        await sut.presentFloatingInput(from: mockPresentingVC)

        XCTAssertTrue(sut.persistentUTIHost === host)
        XCTAssertEqual(input.currentAttachments.map(\.id), [attachment.id])
        XCTAssertEqual(input.text, "Keep this draft")
    }

    @MainActor
    func testVoiceChatLeavingFloatingInputDoesNotReportAbandonment() async {
        mockFloatingInputFeature.isAvailable = true
        mockUnifiedToggleInputFeature.isAvailable = true
        await sut.handleSelectionAction(.ask, selection: .init(text: "selected text", url: nil, faviconBase64: nil), from: mockPresentingVC)
        XCTAssertTrue(sut.isFloatingInputPresented)
        firedPixelEvents = []

        sut.requestNewVoiceChatLeavingCurrentSurface()

        XCTAssertFalse(sut.isFloatingInputPresented)
        XCTAssertEqual(mockDelegate.newVoiceChatCallCount, 1)
        XCTAssertFalse(firedPixelEvents.contains(.aiChatContextualFloatingInputDismissedWithoutSubmission))
    }

    @MainActor
    func testAttachSelectionPresentsFloatingInputAfterInactiveSheetWasDismissed() async throws {
        await sut.presentSheet(from: mockPresentingVC)
        let retainedSheet = try XCTUnwrap(sut.sheetViewController)
        sut.aiChatContextualSheetViewControllerDidDismiss(retainedSheet)
        mockFloatingInputFeature.isAvailable = true
        mockUnifiedToggleInputFeature.isAvailable = true

        await sut.handleSelectionAction(.ask, selection: .init(text: "selected text", url: URL(string: "https://example.com"), faviconBase64: nil), from: mockPresentingVC)

        XCTAssertTrue(sut.isFloatingInputPresented)
        XCTAssertNil(sut.sheetViewController)
    }

    @MainActor
    func testAttachSelectionPresentsSheetWhenRestoringAChatDespiteFloatingInputAvailability() async {
        mockFloatingInputFeature.isAvailable = true
        mockUnifiedToggleInputFeature.isAvailable = true
        let restoreURL = URL(string: "https://duckduckgo.com/?chatID=abc")!

        await sut.handleSelectionAction(.ask, selection: .init(text: "selected text", url: URL(string: "https://example.com"), faviconBase64: nil), restoreURL: restoreURL, from: mockPresentingVC)

        XCTAssertFalse(sut.isFloatingInputPresented)
        XCTAssertNotNil(sut.sheetViewController)
        XCTAssertEqual(sut.sessionState.contextualChatURL, restoreURL)
    }

    @MainActor
    func testAttachSelectionExpandsInputForExistingChat() async throws {
        mockFloatingInputFeature.isAvailable = true
        mockUnifiedToggleInputFeature.isAvailable = true
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatContextualUnifiedToggleInput]
        sut.sessionState.handlePromptSubmission("Previous prompt")

        await sut.handleSelectionAction(.ask, selection: .init(text: "selected text", url: nil, faviconBase64: nil), from: mockPresentingVC)

        let host = try XCTUnwrap(sut.persistentUTIHost)
        XCTAssertFalse(host.isInputCollapsed)
    }

    @MainActor
    func testPresentingExistingChatWithoutSelectionKeepsInputCollapsed() async throws {
        mockFloatingInputFeature.isAvailable = true
        mockUnifiedToggleInputFeature.isAvailable = true
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatContextualUnifiedToggleInput]
        sut.sessionState.handlePromptSubmission("Previous prompt")

        await sut.presentSheet(from: mockPresentingVC)

        let host = try XCTUnwrap(sut.persistentUTIHost)
        XCTAssertTrue(host.isInputCollapsed)
    }

    /// The signals-only payload is content-free and marked unattached, so pushing it while a page is
    /// attached would clear that page on the frontend while the chip still shows it.
    @MainActor
    func testSelectionActionDoesNotCollectSignalsWhileAPageIsAttached() async {
        sut.sessionState.attachContextFromSuggestionTap(makeTestContext(title: "Attached"))
        mockPageContextHandler.triggerContextCollectionCallCount = 0

        await sut.handleSelectionAction(.ask, selection: .init(text: "selected text", url: URL(string: "https://example.com"), faviconBase64: nil), from: mockPresentingVC)

        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 0)
        XCTAssertNotNil(sut.sessionState.intendedAttachedContext)
    }

    @MainActor
    func testAttachingTheSameSelectionTwiceAttachesItOnce() async {
        let url = URL(string: "https://example.com")

        await sut.handleSelectionAction(.ask, selection: .init(text: "selected text", url: url, faviconBase64: nil), from: mockPresentingVC)
        await sut.handleSelectionAction(.ask, selection: .init(text: "selected text", url: url, faviconBase64: nil), from: mockPresentingVC)

        XCTAssertEqual(sut.sessionState.attachedSelections.count, 1)
        XCTAssertEqual(firedPixelKitEventNames.filter { $0 == AIChatContextualSelectionPixel.attached.name }.count, 1)
    }

    /// Attaching a selection must not cost the user the conversation they already had.
    @MainActor
    func testAttachSelectionRestoresThePersistedChat() async {
        let restoreURL = URL(string: "https://duckduckgo.com/?chatID=abc")!

        await sut.handleSelectionAction(.ask, selection: .init(text: "selected text", url: URL(string: "https://example.com"), faviconBase64: nil), restoreURL: restoreURL, from: mockPresentingVC)

        XCTAssertEqual(sut.sessionState.contextualChatURL, restoreURL)
    }

    // MARK: - presentSheet Tests

    @MainActor
    func testPresentSheetCreatesNewSheetWhenNoneExists() async {
        // Given
        XCTAssertNil(sut.sheetViewController)

        // When
        await sut.presentSheet(from: mockPresentingVC)

        // Then
        XCTAssertNotNil(sut.sheetViewController)
        XCTAssertTrue(mockPresentingVC.presentedVC is AIChatContextualSheetViewController)
        XCTAssertEqual(mockPresentingVC.presentAnimated, true)
    }

    @MainActor
    func testPresentSheetReusesExistingSheet() async {
        // Given
        await sut.presentSheet(from: mockPresentingVC)
        let firstSheet = sut.sheetViewController

        // When
        await sut.presentSheet(from: mockPresentingVC)
        let secondSheet = sut.sheetViewController

        // Then
        XCTAssertTrue(firstSheet === secondSheet)
    }

    @MainActor
    func testPresentSheetSetsItselfAsSheetDelegate() async {
        // When
        await sut.presentSheet(from: mockPresentingVC)

        // Then
        XCTAssertNotNil(sut.sheetViewController?.delegate)
    }

    @MainActor
    func testPresentSheetMeasuresAttachabilityWhenNoCollectionTriggered() async {
        // No page URL means no collection, but attachability is still measured.
        await sut.presentSheet(from: mockPresentingVC)

        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 0)
        XCTAssertEqual(mockPageContextHandler.reportAttachabilityMeasurementCallCount, 1)
        XCTAssertEqual(mockPageContextHandler.lastReportAttachabilityMeasurementTrigger, .navigation)
    }

    @MainActor
    func testPresentSheetAttachingPageRequestsThePageEvenWithAutoAttachOff() async {
        mockSettings.isAutomaticContextAttachmentEnabled = false

        await sut.presentSheet(from: mockPresentingVC, attachingPage: true)

        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 1)
        XCTAssertEqual(mockPageContextHandler.lastTriggerContextCollectionTrigger, .userRequest)
    }

    @MainActor
    func testURLChangeRefreshesQuickActionsForAttachability() async {
        // Covers back/forward navigation: the URL-change (originating) signal must refresh affordances,
        // not just `didFinish` (which cached back-navigations may not fire).
        await sut.presentSheet(from: mockPresentingVC)
        XCTAssertEqual(sut.sessionState.viewState.quickActions, [.askAboutPage])

        mockPageContextHandler.isCurrentPageAttachableReturnValue = false
        originatingTabURLSubject.send(URL(string: "https://example.com/image.png"))
        XCTAssertEqual(sut.sessionState.viewState.quickActions, [])

        mockPageContextHandler.isCurrentPageAttachableReturnValue = true
        originatingTabURLSubject.send(URL(string: "https://duckduckgo.com/?q=cats"))
        XCTAssertEqual(sut.sessionState.viewState.quickActions, [.askAboutPage])
    }
    
    // MARK: - Surface close

    @MainActor
    func testDismissingTheSheetReportsOneClose() async throws {
        await sut.presentSheet(from: mockPresentingVC)
        let sheet = try XCTUnwrap(sut.sheetViewController)

        sut.aiChatContextualSheetViewControllerDidDismiss(sheet)
        sut.aiChatContextualSheetViewControllerDidDismiss(sheet)

        XCTAssertEqual(mockDelegate.closedSurfaceCount, 1)
    }

    @MainActor
    func testDismissingTheFloatingInputReportsAClose() async {
        mockFloatingInputFeature.isAvailable = true
        mockUnifiedToggleInputFeature.isAvailable = true
        await sut.handleSelectionAction(.ask, selection: .init(text: "selected text", url: nil, faviconBase64: nil), from: mockPresentingVC)
        XCTAssertTrue(sut.isFloatingInputPresented)

        sut.dismissFloatingInput()

        XCTAssertEqual(mockDelegate.closedSurfaceCount, 1)
    }

    @MainActor
    func testPromotingTheFloatingInputToTheSheetIsNotAClose() async {
        mockFloatingInputFeature.isAvailable = true
        mockUnifiedToggleInputFeature.isAvailable = true
        await sut.handleSelectionAction(.ask, selection: .init(text: "selected text", url: nil, faviconBase64: nil), from: mockPresentingVC)
        XCTAssertTrue(sut.isFloatingInputPresented)

        sut.promoteFloatingInputToSheet()

        XCTAssertFalse(sut.isFloatingInputPresented)
        XCTAssertEqual(mockDelegate.closedSurfaceCount, 0)
    }

    @MainActor
    func testClearingTheChatReportsACloseOnlyWhenTheSheetWasShowing() async {
        sut.clearActiveChat()
        XCTAssertEqual(mockDelegate.closedSurfaceCount, 0)

        await sut.presentSheet(from: mockPresentingVC)
        sut.clearActiveChat()

        XCTAssertEqual(mockDelegate.closedSurfaceCount, 1)
    }

    @MainActor
    func testClearingTheChatTellsWhetherItWasDeleted() async {
        await sut.presentSheet(from: mockPresentingVC)
        sut.clearActiveChat()
        await sut.presentSheet(from: mockPresentingVC)
        sut.clearActiveChat(reason: .movedToTab)

        XCTAssertEqual(mockDelegate.closedWithDeletedChat, [true, false])
    }

    @MainActor
    func testNewChatFromTheSheetReportsANewEntryWithoutAClose() async throws {
        await sut.presentSheet(from: mockPresentingVC)
        let sheet = try XCTUnwrap(sut.sheetViewController)

        sut.aiChatContextualSheetViewControllerDidRequestNewChat(sheet)

        XCTAssertEqual(mockDelegate.newChatCount, 1)
        XCTAssertEqual(mockDelegate.closedSurfaceCount, 0)
    }

    // MARK: - clearActiveChat Tests

    @MainActor
    func testClearActiveChatRemovesSheet() async {
        // Given
        await sut.presentSheet(from: mockPresentingVC)
        XCTAssertNotNil(sut.sheetViewController)

        // When
        sut.clearActiveChat()

        // Then
        XCTAssertNil(sut.sheetViewController)
    }

    /// Both callers delete the conversation, so leaving the URL on the tab would let the address bar
    /// restore a chat the user just deleted — including after a relaunch.
    @MainActor
    func testClearActiveChatClearsThePersistedChatURL() async {
        // Given
        await sut.presentSheet(from: mockPresentingVC)
        mockDelegate.contextualChatURLUpdates = []

        // When
        sut.clearActiveChat()

        // Then
        XCTAssertEqual(mockDelegate.contextualChatURLUpdates, [nil])
    }

    @MainActor
    func testClearActiveChatThenPresentCreatesNewSheet() async {
        // Given
        await sut.presentSheet(from: mockPresentingVC)
        let firstSheet = sut.sheetViewController
        sut.clearActiveChat()

        // When
        await sut.presentSheet(from: mockPresentingVC)
        let secondSheet = sut.sheetViewController

        // Then
        XCTAssertFalse(firstSheet === secondSheet)
    }

    @MainActor
    func testPresentExistingSheetTriggersContextCollectionWhenAutoAttachEnabled() async {
        // Given - a page is loaded (collection is skipped entirely when there's no page URL)
        originatingTabURLSubject.send(URL(string: "https://example.com")!)
        mockSettings.isAutomaticContextAttachmentEnabled = false
        await sut.presentSheet(from: mockPresentingVC)
        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 1)

        // When
        mockPageContextHandler.triggerContextCollectionCallCount = 0
        mockSettings.isAutomaticContextAttachmentEnabled = true
        await sut.presentSheet(from: mockPresentingVC)

        // Then
        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 1)
    }

    @MainActor
    func testPresentExistingSheetDoesNotCollectSameAttachedURLAfterSubmit() async {
        let pageURL = URL(string: "https://example.com/page-a")!
        originatingTabURLSubject.send(pageURL)
        mockSettings.isAutomaticContextAttachmentEnabled = true

        await sut.presentSheet(from: mockPresentingVC)
        sut.sessionState.updateContext(makeTestContext(title: "Page A", url: pageURL.absoluteString))
        sut.sessionState.beginChatForUTISubmission()
        mockPageContextHandler.triggerContextCollectionCallCount = 0

        sut.aiChatContextualSheetViewControllerDidDismiss(sut.sheetViewController!)
        await sut.presentSheet(from: mockPresentingVC)

        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 0)
    }

    @MainActor
    func testNotifyPageChangedStillCollectsSameURLAfterSubmit() async {
        let pageURL = URL(string: "https://example.com/page-a")!
        originatingTabURLSubject.send(pageURL)
        mockSettings.isAutomaticContextAttachmentEnabled = true

        await sut.presentSheet(from: mockPresentingVC)
        sut.sessionState.updateContext(makeTestContext(title: "Page A", url: pageURL.absoluteString))
        sut.sessionState.beginChatForUTISubmission()
        mockPageContextHandler.triggerContextCollectionCallCount = 0

        sut.aiChatContextualSheetViewControllerDidDismiss(sut.sheetViewController!)
        await sut.notifyPageChanged()

        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 1)
    }

    // MARK: - Delegate Forwarding Tests

    @MainActor
    func testDelegateReceivesLoadURLRequest() async {
        // Given
        await sut.presentSheet(from: mockPresentingVC)
        let testURL = URL(string: "https://example.com")!

        // When
        sut.aiChatContextualSheetViewController(sut.sheetViewController!, didRequestToLoad: testURL)

        // Then
        XCTAssertEqual(mockDelegate.didRequestToLoadURLs, [testURL])
    }

    /// The link opens in a new tab, which a floating input left up would cover.
    @MainActor
    func testWhenURLIsOpenedFromFloatingInputThenInputIsDismissedAndURLIsLoaded() async {
        mockFloatingInputFeature.isAvailable = true
        mockUnifiedToggleInputFeature.isAvailable = true
        await sut.presentFloatingInput(from: mockPresentingVC)
        XCTAssertTrue(sut.isFloatingInputPresented)
        let url = URL(string: "https://duckduckgo.com/duckai/privacy-terms")!

        sut.openInNewTabLeavingCurrentSurface(url)

        XCTAssertFalse(sut.isFloatingInputPresented)
        XCTAssertEqual(mockDelegate.didRequestToLoadURLs, [url])
    }

    @MainActor
    func testDelegateReceivesExpandRequestWithURL() async {
        // Given
        await sut.presentSheet(from: mockPresentingVC)
        let expandURL = URL(string: "https://duck.ai/chat/abc123")!

        // When
        sut.aiChatContextualSheetViewController(sut.sheetViewController!, didRequestExpandWithURL: expandURL, entrySource: .contextualChat)

        // Then
        XCTAssertEqual(mockDelegate.didRequestExpandURLs, [expandURL])
    }

    /// The chat carries on in its own tab, so the tab it left starts over rather than keeping it.
    @MainActor
    func testExpandRequestResetsTheTabsContextualChat() async {
        // Given
        await sut.presentSheet(from: mockPresentingVC)
        XCTAssertNotNil(sut.sheetViewController)
        let expandURL = URL(string: "https://duck.ai/chat/abc123")!

        // When
        sut.aiChatContextualSheetViewController(sut.sheetViewController!, didRequestExpandWithURL: expandURL, entrySource: .contextualChat)

        // Then
        XCTAssertNil(sut.sheetViewController)
        XCTAssertFalse(sut.sessionState.hasActiveChat)
        XCTAssertEqual(mockDelegate.contextualChatURLUpdates.last, .some(nil))
    }

    // MARK: - Page Context Handling Tests

    @MainActor
    func testNotifyPageChangedTriggersCollectionWhenAutoAttachEnabled() async {
        mockSettings.isAutomaticContextAttachmentEnabled = true
        await sut.presentSheet(from: mockPresentingVC)
        sut.sessionState.updateContext(makeTestContext(title: "Page A"))
        mockPageContextHandler.triggerContextCollectionCallCount = 0

        await sut.notifyPageChanged()

        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 1)
    }

    @MainActor
    func testDidFinishURLPublisherTriggersCollectionWhenAutoAttachEnabled() async {
        mockSettings.isAutomaticContextAttachmentEnabled = true
        await sut.presentSheet(from: mockPresentingVC)
        mockPageContextHandler.triggerContextCollectionCallCount = 0

        didFinishTabURLSubject.send(URL(string: "https://example.com/page-b")!)
        await Task.yield()

        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 1)
    }

    @MainActor
    func testDidFinishURLPublisherInitialReplayDoesNotDuplicateCollectionWhenSheetOpens() async {
        sut = nil
        mockPageContextHandler = MockPageContextHandler()
        originatingTabURLSubject = CurrentValueSubject<URL?, Never>(URL(string: "https://example.com/page-a")!)
        didFinishTabURLSubject = CurrentValueSubject<URL?, Never>(URL(string: "https://example.com/page-a")!)
        sut = AIChatContextualSheetCoordinator(
            voiceSearchHelper: MockVoiceSearchHelper(),
            aiChatSettings: mockSettings,
            privacyConfigurationManager: MockPrivacyConfigurationManager(),
            contentBlockingAssetsPublisher: contentBlockingSubject.eraseToAnyPublisher(),
            featureDiscovery: MockFeatureDiscovery(),
            featureFlagger: mockFeatureFlagger,
            unifiedToggleInputFeature: mockUnifiedToggleInputFeature,
            pageContextHandler: mockPageContextHandler,
            tabURLPublishers: AIChatTabURLPublishers(
                originating: originatingTabURLSubject.eraseToAnyPublisher(),
                didFinish: didFinishTabURLSubject.eraseToAnyPublisher()
            ),
            usageContextProvider: UsageContextProvider(),
            onboardingActivationRecorder: NullSubscriptionOnboardingActivationRecorder(),
            onboardingExperimentMetricStore: MockSubscriptionOnboardingExperimentMetricStore()
        )
        mockSettings.isAutomaticContextAttachmentEnabled = true

        await sut.presentSheet(from: mockPresentingVC)
        await Task.yield()

        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 1)
    }

    @MainActor
    func testNotifyPageChangedTriggersCollectionAfterUserRemoveWhenAutoAttachEnabled() async {
        mockSettings.isAutomaticContextAttachmentEnabled = true
        await sut.presentSheet(from: mockPresentingVC)
        mockPageContextHandler.sendContext(makeTestContext())
        await waitForAttachedChip()
        sut.aiChatContextualSheetViewControllerDidRequestRemoveChip(sut.sheetViewController!)
        mockPageContextHandler.triggerContextCollectionCallCount = 0

        await sut.notifyPageChanged()

        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 1)
    }

    @MainActor
    func testNotifyPageChangedDoesNotRefreshSuggestionsWhenAutoAttachIsOffAndContextIsPinned() async {
        // Given
        let pageAURL = URL(string: "https://example.com/page-a")!
        let pageBURL = URL(string: "https://example.com/page-b")!
        mockSettings.isAutomaticContextAttachmentEnabled = false
        await sut.presentSheet(from: mockPresentingVC)
        originatingTabURLSubject.send(pageAURL)
        sut.sessionState.beginManualAttach()
        mockPageContextHandler.sendContext(makeTestContext(title: "Page A", url: pageAURL.absoluteString))
        await waitForAttachedChip()
        originatingTabURLSubject.send(pageBURL)
        mockPageContextHandler.triggerContextCollectionCallCount = 0

        // When
        await sut.notifyPageChanged()

        // Then
        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 0)
        XCTAssertEqual(sut.sessionState.suggestionsLoadState, .loaded)
    }

    @MainActor
    func testWhenPageNavigatesBesideTheSidebarThenAManuallyAttachedPageThatNoLongerMatchesIsCleared() async {
        let pageAURL = URL(string: "https://example.com/page-a")!
        let pageBURL = URL(string: "https://example.com/page-b")!
        mockSettings.isAutomaticContextAttachmentEnabled = false
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        originatingTabURLSubject.send(pageAURL)
        sut.sessionState.beginManualAttach()
        mockPageContextHandler.sendContext(makeTestContext(title: "Page A", url: pageAURL.absoluteString))
        await waitForAttachedChip()
        originatingTabURLSubject.send(pageBURL)

        await sut.notifyPageChanged()

        XCTAssertTrue(sut.isSheetInSidebar)
        XCTAssertEqual(sut.sessionState.chipState, .placeholder)
    }

    @MainActor
    func testWhenPageNavigatesUnderTheSheetThenTheManuallyAttachedPageStaysUntilItReopens() async {
        let pageAURL = URL(string: "https://example.com/page-a")!
        let pageBURL = URL(string: "https://example.com/page-b")!
        mockSettings.isAutomaticContextAttachmentEnabled = false
        await sut.presentSheet(from: mockPresentingVC)
        originatingTabURLSubject.send(pageAURL)
        sut.sessionState.beginManualAttach()
        mockPageContextHandler.sendContext(makeTestContext(title: "Page A", url: pageAURL.absoluteString))
        await waitForAttachedChip()
        originatingTabURLSubject.send(pageBURL)

        await sut.notifyPageChanged()

        guard case .attached = sut.sessionState.chipState else {
            return XCTFail("Expected the attached page to stay, got \(sut.sessionState.chipState)")
        }
    }

    @MainActor
    func testRemovePinnedContextImmediatelyRefreshesSuggestionsForCurrentPage() async {
        // Given
        let pageAURL = URL(string: "https://example.com/page-a")!
        let pageBURL = URL(string: "https://example.com/page-b")!
        mockSettings.isAutomaticContextAttachmentEnabled = false
        await sut.presentSheet(from: mockPresentingVC)
        originatingTabURLSubject.send(pageAURL)
        sut.sessionState.beginManualAttach()
        mockPageContextHandler.sendContext(makeTestContext(title: "Page A", url: pageAURL.absoluteString))
        await waitForAttachedChip()
        originatingTabURLSubject.send(pageBURL)
        await sut.notifyPageChanged()
        mockPageContextHandler.triggerContextCollectionCallCount = 0
        let refreshStarted = expectation(description: "suggestions refresh started")
        mockPageContextHandler.onTriggerContextCollection = {
            refreshStarted.fulfill()
        }

        // When
        sut.aiChatContextualSheetViewControllerDidRequestRemoveChip(sut.sheetViewController!)
        await fulfillment(of: [refreshStarted], timeout: 1.0)

        // Then
        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 1)
        XCTAssertEqual(mockPageContextHandler.lastTriggerContextCollectionTrigger, .tabContent)
        XCTAssertEqual(sut.sessionState.suggestionsLoadState, .loading)
    }

    @MainActor
    func testNotifyPageChangedRefreshesSuggestionsWhenAutoAttachIsOffAndContextIsNotPinned() async {
        // Given
        let pageURL = URL(string: "https://example.com/page")!
        mockSettings.isAutomaticContextAttachmentEnabled = false
        await sut.presentSheet(from: mockPresentingVC)
        originatingTabURLSubject.send(pageURL)
        mockPageContextHandler.triggerContextCollectionCallCount = 0

        // When
        await sut.notifyPageChanged()

        // Then
        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 1)
        XCTAssertEqual(mockPageContextHandler.lastTriggerContextCollectionTrigger, .tabContent)
        XCTAssertEqual(sut.sessionState.suggestionsLoadState, .loading)
    }

    @MainActor
    func testNotifyPageChangedDoesNotCollectSignalsDuringActiveChatWhenAutoAttachDisabled() async {
        mockSettings.isAutomaticContextAttachmentEnabled = false
        await sut.presentSheet(from: mockPresentingVC)
        sut.sessionState.handlePromptSubmission("Hello")
        mockPageContextHandler.triggerContextCollectionCallCount = 0

        await sut.notifyPageChanged()

        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 0)
    }

    @MainActor
    func testNotifyPageChangedDoesNotTriggerCollectionWithoutActiveSheet() async {
        mockSettings.isAutomaticContextAttachmentEnabled = true

        await sut.notifyPageChanged()

        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 0)
    }

    @MainActor
    func testRemoveChipRequestClearsHandler() async {
        mockSettings.isAutomaticContextAttachmentEnabled = true
        await sut.presentSheet(from: mockPresentingVC)
        mockPageContextHandler.sendContext(makeTestContext())

        sut.aiChatContextualSheetViewControllerDidRequestRemoveChip(sut.sheetViewController!)

        XCTAssertEqual(sut.sessionState.chipState, .placeholder)
        XCTAssertEqual(mockPageContextHandler.clearCallCount, 1)
    }

    // MARK: - Session Timer Tests

    // MARK: - Multiple Page Contexts Tests

    @MainActor
    func testNotifyPageChangedSendsNavigationSignalWhenAutoCollectOff() async {
        // Given
        mockSettings.isAutomaticContextAttachmentEnabled = false
        await sut.presentSheet(from: mockPresentingVC)

        // Start a chat so hasActiveChat is true
        sut.sessionState.handlePromptSubmission("Hello")
        mockPageContextHandler.triggerContextCollectionCallCount = 0

        var receivedNullPush = false
        sut.sessionState.effects
            .sink { effect in
                if case .deliverPageContext(let data, let targets) = effect, data == nil, targets == .frontendBridge {
                    receivedNullPush = true
                }
            }
            .store(in: &cancellables)

        // When
        await sut.notifyPageChanged()

        // Then - null signal sent to FE, no context collection triggered
        XCTAssertTrue(receivedNullPush)
        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 0)
    }

    @MainActor
    func testNotifyPageChangedDoesNotPushContextWhenSheetDismissedButRetained() async {
        // Given - sheet presented, chat started, then dismissed
        mockSettings.isAutomaticContextAttachmentEnabled = true
        await sut.presentSheet(from: mockPresentingVC)
        sut.sessionState.handlePromptSubmission("Hello")
        mockPageContextHandler.triggerContextCollectionCallCount = 0

        // Simulate dismiss (stopObservingContextUpdates + session timer)
        sut.aiChatContextualSheetViewControllerDidDismiss(sut.sheetViewController!)

        // Sheet is retained but not visible
        XCTAssertTrue(sut.hasActiveSheet)
        XCTAssertFalse(sut.isSheetPresented)

        var receivedPush = false
        sut.sessionState.effects
            .sink { effect in
                if case .deliverPageContext = effect {
                    receivedPush = true
                }
            }
            .store(in: &cancellables)

        // When
        await sut.notifyPageChanged()

        // Then
        XCTAssertFalse(receivedPush)
    }

    @MainActor
    func testNotifyPageChangedDoesNotSendNullSignalWhenSheetDismissedButRetained() async {
        // Given - auto-collect OFF, chat started, then dismissed
        mockSettings.isAutomaticContextAttachmentEnabled = false
        await sut.presentSheet(from: mockPresentingVC)
        sut.sessionState.handlePromptSubmission("Hello")

        // Simulate dismiss
        sut.aiChatContextualSheetViewControllerDidDismiss(sut.sheetViewController!)
        XCTAssertTrue(sut.hasActiveSheet)
        XCTAssertFalse(sut.isSheetPresented)

        var receivedPush = false
        sut.sessionState.effects
            .sink { effect in
                if case .deliverPageContext = effect {
                    receivedPush = true
                }
            }
            .store(in: &cancellables)

        // When - navigate while sheet is dismissed
        await sut.notifyPageChanged()

        // Then - no null signal sent (sheet not visible)
        XCTAssertFalse(receivedPush)
    }

    @MainActor
    func testImmediateUTINotifyPageChangedSendsFrontendSignalWhenSheetDismissedButRetained() async {
        // Given - immediate UTI keeps a persistent host while the sheet is dismissed
        mockUnifiedToggleInputFeature.isAvailable = true
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatContextualUnifiedToggleInput]
        mockSettings.isAutomaticContextAttachmentEnabled = false
        await sut.presentSheet(from: mockPresentingVC)
        sut.sessionState.beginChatForUTISubmission()

        sut.aiChatContextualSheetViewControllerDidDismiss(sut.sheetViewController!)
        XCTAssertTrue(sut.hasActiveSheet)
        XCTAssertFalse(sut.isSheetPresented)

        var receivedTargets: PageContextDeliveryTargets?
        sut.sessionState.effects
            .sink { effect in
                if case .deliverPageContext(let context, let targets) = effect, context == nil {
                    receivedTargets = targets
                }
            }
            .store(in: &cancellables)

        // When - navigate while the immediate UTI sheet is dismissed
        await sut.notifyPageChanged()

        // Then - the navigation still signals the frontend, and does not touch the chip
        XCTAssertTrue(receivedTargets?.contains(.frontendBridge) == true)
        XCTAssertTrue(receivedTargets?.contains(.utiChip) == false)
    }

    @MainActor
    func testImmediateUTINavigationUsesNotifyPageChangedPath() async {
        mockUnifiedToggleInputFeature.isAvailable = true
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatContextualUnifiedToggleInput]
        sut.sessionState.updateUnifiedToggleInputActive(true)
        mockSettings.isAutomaticContextAttachmentEnabled = true

        await sut.presentSheet(from: mockPresentingVC)
        mockPageContextHandler.triggerContextCollectionCallCount = 0

        originatingTabURLSubject.send(URL(string: "https://example.com/did-commit"))
        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 0)

        await sut.notifyPageChanged()
        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 1)
    }

    @MainActor
    func testImmediateUTIDoesNotAutoCollectBeforeNavigationAfterPreSubmitOptOut() async {
        mockUnifiedToggleInputFeature.isAvailable = true
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatContextualUnifiedToggleInput]
        mockSettings.isAutomaticContextAttachmentEnabled = true
        let pageURL = URL(string: "https://example.com")!

        await sut.presentSheet(from: mockPresentingVC)
        mockPageContextHandler.sendContext(makeTestContext(url: pageURL.absoluteString))
        await waitForAttachedChip()
        sut.sessionState.downgradeToPlaceholder()
        mockPageContextHandler.clearCallCount = 0
        mockPageContextHandler.triggerContextCollectionCallCount = 0

        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 0)
        XCTAssertEqual(mockPageContextHandler.clearCallCount, 0)
    }

    @MainActor
    func testImmediateUTIAutoCollectsOnNavigationAfterPreSubmitOptOut() async {
        mockUnifiedToggleInputFeature.isAvailable = true
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatContextualUnifiedToggleInput]
        mockSettings.isAutomaticContextAttachmentEnabled = true
        let pageURL = URL(string: "https://example.com")!

        await sut.presentSheet(from: mockPresentingVC)
        mockPageContextHandler.sendContext(makeTestContext(url: pageURL.absoluteString))
        await waitForAttachedChip()
        sut.sessionState.downgradeToPlaceholder()
        mockPageContextHandler.clearCallCount = 0
        mockPageContextHandler.triggerContextCollectionCallCount = 0

        await sut.notifyPageChanged()
        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 1)
        XCTAssertEqual(mockPageContextHandler.clearCallCount, 0)
    }

    @MainActor
    func testImmediateUTIAutoCollectsOnReloadAfterPreSubmitOptOut() async {
        mockUnifiedToggleInputFeature.isAvailable = true
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatContextualUnifiedToggleInput]
        mockSettings.isAutomaticContextAttachmentEnabled = true
        let pageURL = URL(string: "https://example.com")!

        await sut.presentSheet(from: mockPresentingVC)
        mockPageContextHandler.sendContext(makeTestContext(url: pageURL.absoluteString))
        sut.sessionState.downgradeToPlaceholder()
        mockPageContextHandler.clearCallCount = 0
        mockPageContextHandler.triggerContextCollectionCallCount = 0

        await sut.notifyPageChanged()
        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 1)
        XCTAssertEqual(mockPageContextHandler.clearCallCount, 0)
    }

    @MainActor
    func testNotifyPageChangedAutoCollectsWhenImmediateUTISheetIsDismissed() async {
        mockUnifiedToggleInputFeature.isAvailable = true
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatContextualUnifiedToggleInput]
        mockSettings.isAutomaticContextAttachmentEnabled = true

        await sut.presentSheet(from: mockPresentingVC)
        sut.sessionState.beginChatForUTISubmission()
        mockPageContextHandler.triggerContextCollectionCallCount = 0

        sut.aiChatContextualSheetViewControllerDidDismiss(sut.sheetViewController!)
        XCTAssertTrue(sut.hasActiveSheet)
        XCTAssertFalse(sut.isSheetPresented)

        await sut.notifyPageChanged()
        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 1)
    }

    @MainActor
    func testBaseUTIAvailableWithoutContextualFlagUsesLegacyNavigationPath() async {
        mockUnifiedToggleInputFeature.isAvailable = true
        mockFeatureFlagger.enabledFeatureFlags = []
        mockSettings.isAutomaticContextAttachmentEnabled = true
        await sut.presentSheet(from: mockPresentingVC)
        mockPageContextHandler.triggerContextCollectionCallCount = 0

        originatingTabURLSubject.send(URL(string: "https://example.com/finished"))
        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 0)

        await sut.notifyPageChanged()
        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 1)
    }

    @MainActor
    func testBaseUTIAvailableWithoutContextualFlagStillEnablesUTIChipDelivery() async {
        mockUnifiedToggleInputFeature.isAvailable = true
        mockFeatureFlagger.enabledFeatureFlags = []

        await sut.presentSheet(from: mockPresentingVC)

        XCTAssertTrue(sut.sessionState.shouldDeliverToUTIChip(makeTestContext().contextData))
    }

    // MARK: - Modal Presentation Tests

    @MainActor
    func testPresentSheetSkipsPresentationWhenSheetIsAlreadyPresented() async {
        // Given
        let window = UIWindow()
        let rootVC = UIViewController()
        window.rootViewController = rootVC
        window.makeKeyAndVisible()

        await sut.presentSheet(from: rootVC)
        let sheetVC = sut.sheetViewController!
        XCTAssertNotNil(sheetVC.presentingViewController)

        // When
        let secondPresenter = MockPresentingViewController()
        await sut.presentSheet(from: secondPresenter)

        // Then
        XCTAssertEqual(secondPresenter.presentCallCount, 0)
    }

    @MainActor
    func testDismissSheetClosesNestedModalAndSheet() async throws {
        mockSettings.aiChatURL = URL(string: "https://duck.ai")!
        let window = UIWindow()
        let presenter = UIViewController()
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        await sut.presentSheet(from: presenter)
        let sheet = try XCTUnwrap(sut.sheetViewController)
        let sheetPresented = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            presenter.presentedViewController === sheet && !sheet.isBeingPresented
        }, object: nil)
        await fulfillment(of: [sheetPresented], timeout: 5)

        let modal = UINavigationController(rootViewController: UIViewController())
        modal.modalPresentationStyle = .pageSheet
        let modalPresented = expectation(description: "Nested modal presented")
        sheet.present(modal, animated: false) { modalPresented.fulfill() }
        await fulfillment(of: [modalPresented], timeout: 5)
        XCTAssertTrue(sheet.presentedViewController === modal)
        XCTAssertNotNil(modal.viewIfLoaded?.window)

        let dismissed = expectation(description: "Contextual chat dismissed")
        sut.dismissSheet(animated: false) { dismissed.fulfill() }
        await fulfillment(of: [dismissed], timeout: 5)

        // UIKit dismisses the entire presentation stack above the root presenter.
        XCTAssertNil(presenter.presentedViewController)
        XCTAssertFalse(sut.isSheetPresented)
    }

    // MARK: - iPad Sidebar Tests

    @MainActor
    func testWhenPresenterHasRoomForASidebarThenTheSheetOpensThereInsteadOfModally() async {
        let host = makeSidebarHost()

        await sut.presentSheet(from: host)

        XCTAssertTrue(host.sidebarPresentations.first === sut.sheetViewController)
        XCTAssertEqual(host.modalPresentationCount, 0)
        XCTAssertTrue(sut.isSheetPresented)
        XCTAssertTrue(sut.isSheetInSidebar)
        XCTAssertEqual(sut.sheetViewController?.surfaceStyle, .sidebar)
    }

    @MainActor
    func testWhenSidebarFlagIsOffThenTheSheetIsPresentedModallyEvenWithRoomForASidebar() async {
        let host = RecordingSidebarHost()

        await sut.presentSheet(from: host)

        XCTAssertTrue(host.sidebarPresentations.isEmpty)
        XCTAssertEqual(host.modalPresentationCount, 1)
        XCTAssertFalse(sut.isSheetInSidebar)
        XCTAssertEqual(sut.sheetViewController?.surfaceStyle, .sheet)
    }

    @MainActor
    func testWhenPresenterHasNoRoomForASidebarThenTheSheetIsPresentedModally() async {
        let host = makeSidebarHost()
        host.canPresentContextualSidebar = false

        await sut.presentSheet(from: host)

        XCTAssertTrue(host.sidebarPresentations.isEmpty)
        XCTAssertEqual(host.modalPresentationCount, 1)
        XCTAssertFalse(sut.isSheetInSidebar)
        XCTAssertEqual(sut.sheetViewController?.surfaceStyle, .sheet)
    }

    @MainActor
    func testWhenSheetInTheSidebarIsDismissedThenItLeavesTheSidebarAndIsKeptForReopening() async {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        let sheet = sut.sheetViewController
        var didComplete = false

        sut.dismissSheet { didComplete = true }

        XCTAssertTrue(host.sidebarDismissals.first === sheet)
        XCTAssertTrue(didComplete)
        XCTAssertFalse(sut.isSheetPresented)
        XCTAssertFalse(sut.isSheetInSidebar)
        XCTAssertTrue(sut.sheetViewController === sheet)
    }

    @MainActor
    func testWhenCloseIsTappedInTheSidebarThenTheSidebarDismissesTheSheet() async throws {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        let sheet = try XCTUnwrap(sut.sheetViewController)

        sut.aiChatContextualSheetViewControllerDidRequestDismiss(sheet)

        XCTAssertTrue(host.sidebarDismissals.first === sheet)
        XCTAssertEqual(host.modalPresentationCount, 0)
        XCTAssertFalse(sut.isSheetPresented)
    }

    @MainActor
    func testWhenChatIsClearedWhileInTheSidebarThenTheSidebarClosesAndTheSheetIsDiscarded() async {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        let sheet = sut.sheetViewController

        sut.clearActiveChat()

        XCTAssertTrue(host.sidebarDismissals.first === sheet)
        XCTAssertNil(sut.sheetViewController)
        XCTAssertFalse(sut.isSheetPresented)
    }

    @MainActor
    func testWhenChatIsClearedWhileInTheSidebarThenLeavingTheSidebarDoesNotWindDownASessionThatIsGone() async {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)

        sut.clearActiveChat()

        // A dismissal would report the surface closing and start the inactivity timer; a cleared chat does neither.
        XCTAssertEqual(mockSelectionJourneyInstrumentation.dismissalCount, 0)
        XCTAssertEqual(mockSelectionJourneyInstrumentation.clearReasons, [.chatCleared])
    }

    @MainActor
    func testWhenReopenedAfterLeavingTheSidebarThenTheSameSheetReturnsToIt() async {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        let sheet = sut.sheetViewController
        sut.dismissSheet()

        await sut.presentSheet(from: host)

        XCTAssertEqual(host.sidebarPresentations.count, 2)
        XCTAssertTrue(host.sidebarPresentations.last === sheet)
        XCTAssertTrue(sut.isSheetPresented)
    }

    @MainActor
    func testWhenWindowNarrowsBetweenOpeningsThenTheSameSheetIsPresentedModally() async {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        let sheet = sut.sheetViewController
        sut.dismissSheet()
        host.canPresentContextualSidebar = false

        await sut.presentSheet(from: host)

        XCTAssertEqual(host.modalPresentationCount, 1)
        XCTAssertTrue(sut.sheetViewController === sheet)
        XCTAssertEqual(sut.sheetViewController?.surfaceStyle, .sheet)
    }

    // MARK: - Window Resize Tests

    @MainActor
    func testWhenDuckAIIsTappedWhileTheSidebarSlidesOutThenTheSameChatStaysInIt() async {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        let sheet = sut.sheetViewController
        host.holdsDismissals = true
        sut.dismissSheet()

        await sut.presentSheet(from: host)

        XCTAssertEqual(host.sidebarPresentations.count, 2)
        XCTAssertTrue(host.sidebarPresentations.last === sheet)
        XCTAssertTrue(sut.sheetViewController === sheet)
        XCTAssertTrue(sut.isSheetPresented)
        XCTAssertEqual(host.modalPresentationCount, 0)
    }

    @MainActor
    func testWhenWindowShrinksPastTheSidebarThenTheChatLeavesItWithoutClosing() async {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        let sheet = sut.sheetViewController
        host.canPresentContextualSidebar = false

        sut.parkSurfaceForResize(animated: true)

        XCTAssertTrue(host.sidebarDetachments.first === sheet)
        XCTAssertTrue(sut.hasParkedSurface)
        XCTAssertTrue(sut.isSheetPresented)
        XCTAssertEqual(mockSelectionJourneyInstrumentation.dismissalCount, 0)
    }

    @MainActor
    func testWhenParkedChatHasNoRoomForTheSidebarThenItCarriesOnAsASheet() async {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        let sheet = sut.sheetViewController
        host.canPresentContextualSidebar = false
        sut.parkSurfaceForResize(animated: true)

        sut.adaptSurface(toPresenter: host)

        XCTAssertEqual(host.modalPresentationCount, 1)
        XCTAssertTrue(sut.sheetViewController === sheet)
        XCTAssertEqual(sheet?.surfaceStyle, .sheet)
        XCTAssertFalse(sut.hasParkedSurface)
        XCTAssertTrue(sut.isSheetPresented)
    }

    @MainActor
    func testResizeAdaptsImmediatelyWhileNativeAlertWithdrawalIsPending() async throws {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        let sheet = try XCTUnwrap(sut.sheetViewController)
        let presenter = MockAIChatNativePermissionPresenter()
        presenter.autoAnswer = nil
        presenter.holdDismissal = true
        sut.browserToolsPermissionPresenter = presenter
        let prompt = ClientToolPermissionPrompt(requestID: "permission", callID: "call", toolName: "listOpenTabs", targetsOtherTab: false)
        XCTAssertTrue(presenter.present(prompt) { _ in XCTFail("Resize must not grant permission") })
        host.canPresentContextualSidebar = false

        sut.parkSurfaceForResize(animated: false)
        XCTAssertTrue(sut.hasParkedSurface)
        XCTAssertTrue(host.sidebarDetachments.first === sheet)
        XCTAssertNil(sheet.parent)
        XCTAssertEqual(host.modalPresentationCount, 0)
        XCTAssertFalse(presenter.withdrawals.isEmpty)
        XCTAssertTrue(presenter.isPresentingPermission)

        sut.adaptSurface(toPresenter: host, animated: false)
        XCTAssertEqual(host.modalPresentationCount, 1)
        XCTAssertFalse(sut.hasParkedSurface)
        XCTAssertTrue(sut.sheetViewController === sheet)
        XCTAssertTrue(sut.isSheetPresented)
        XCTAssertTrue(presenter.isPresentingPermission)

        presenter.completeDismissal()
        XCTAssertFalse(presenter.isPresentingPermission)
        XCTAssertEqual(host.sidebarDetachments.count, 1)
        XCTAssertEqual(host.modalPresentationCount, 1)
        XCTAssertFalse(sut.hasParkedSurface)
        XCTAssertTrue(sut.sheetViewController === sheet)
        XCTAssertTrue(sut.isSheetPresented)
    }

    @MainActor
    func testBrowserToolsOffWithoutAlertKeepsSurfaceChangesImmediate() async throws {
        try await assertInactivePermissionKeepsSurfaceChangesImmediate(enabled: false)
    }

    @MainActor
    func testBrowserToolsOnWithoutAlertKeepsSurfaceChangesImmediate() async throws {
        try await assertInactivePermissionKeepsSurfaceChangesImmediate(enabled: true)
    }

    @MainActor
    private func assertInactivePermissionKeepsSurfaceChangesImmediate(enabled: Bool) async throws {
        let fixture = BrowserToolsBridgeFixture(enabledFlags: enabled ? [.aiChatBrowserTools, .aiChatBrowserToolListOpenTabs] : [])
        defer { fixture.cleanUp() }
        sut.browserToolsOwner = fixture.owner
        sut.browserToolsService = fixture.service
        sut.browserToolScopeFactory = { [weak fixture] in fixture?.makeScope() }
        mockFeatureFlagger.enabledFeatureFlags = enabled ? [.aiChatBrowserTools] : []
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        let sheet = try XCTUnwrap(sut.sheetViewController)
        sut.browserToolsPermissionPresenter = fixture.presenter

        sut.parkSurfaceForResize(animated: false)
        XCTAssertTrue(host.sidebarDetachments.first === sheet)
        XCTAssertNil(sheet.parent)
        sut.adaptSurface(toPresenter: host, animated: false)
        XCTAssertTrue(sheet.parent === host)
        var completionCount = 0
        sut.dismissSheet(animated: false) { completionCount += 1 }
        XCTAssertEqual(completionCount, 1)
        XCTAssertTrue(host.sidebarDismissals.first === sheet)
        XCTAssertFalse(sut.isSheetPresented)
        XCTAssertTrue(fixture.presenter.withdrawals.isEmpty)

        await sut.presentSheet(from: host)
        var events: [String] = []
        host.onDismiss = { events.append("dismiss") }
        mockDelegate.onLoad = { events.append("load") }
        let url = URL(string: "https://example.com/inline")!
        sut.aiChatContextualSheetViewController(sheet, didRequestToLoad: url)
        XCTAssertEqual(events, ["dismiss", "load"])
        XCTAssertEqual(mockDelegate.didRequestToLoadURLs, [url])
    }

    @MainActor
    func testActivePermissionDoesNotDelayCloseAfterBrowserToolsTurnsOff() async throws {
        let fixture = BrowserToolsBridgeFixture()
        defer { fixture.cleanUp() }
        sut.browserToolsService = fixture.service
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        let presenter = holdNativePermission()
        fixture.flags.enabledFeatureFlags = []
        mockFeatureFlagger.enabledFeatureFlags.removeAll { $0 == .aiChatBrowserTools }
        var completionCount = 0

        sut.dismissSheet(animated: false) { completionCount += 1 }

        XCTAssertEqual(host.sidebarDismissals.count, 1)
        XCTAssertEqual(completionCount, 1)
        XCTAssertFalse(presenter.withdrawals.isEmpty)
        presenter.completeDismissal()
        XCTAssertEqual(host.sidebarDismissals.count, 1)
        XCTAssertEqual(completionCount, 1)
    }

    @MainActor
    func testSidebarCanLeaveAgainAfterImmediateReturnWhilePermissionWithdrawalIsPending() async throws {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        let sheet = try XCTUnwrap(sut.sheetViewController)
        let presenter = holdNativePermission()
        sut.tabWillLeaveScreen()
        sut.tabDidReturnToScreen(presentedFrom: host)
        XCTAssertTrue(sheet.parent === host)
        XCTAssertFalse(sut.hasParkedSurface)
        XCTAssertTrue(presenter.isPresentingPermission)

        sut.tabWillLeaveScreen()
        XCTAssertEqual(host.sidebarDetachments.count, 2)
        XCTAssertEqual(host.sidebarPresentations.count, 2)
        XCTAssertTrue(sut.hasParkedSurface)
        XCTAssertNil(sheet.parent)

        presenter.completeDismissal()

        XCTAssertEqual(host.sidebarDetachments.count, 2)
        XCTAssertEqual(host.sidebarPresentations.count, 2)
        XCTAssertTrue(sut.hasParkedSurface)
        XCTAssertTrue(sut.sheetViewController === sheet)
        XCTAssertNil(sheet.parent)
    }

    @MainActor
    func testTabReturnRestoresImmediatelyWhilePermissionWithdrawalIsPending() async {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        let presenter = holdNativePermission()
        sut.tabWillLeaveScreen()

        sut.tabDidReturnToScreen(presentedFrom: host)
        XCTAssertEqual(host.sidebarDetachments.count, 1)
        XCTAssertEqual(host.sidebarPresentations.count, 2)
        XCTAssertFalse(sut.hasParkedSurface)
        XCTAssertTrue(sut.sheetViewController?.parent === host)
        XCTAssertTrue(presenter.isPresentingPermission)

        presenter.completeDismissal()

        XCTAssertEqual(host.sidebarDetachments.count, 1)
        XCTAssertEqual(host.sidebarPresentations.count, 2)
        XCTAssertFalse(sut.hasParkedSurface)
        XCTAssertTrue(sut.sheetViewController?.parent === host)
    }

    @MainActor
    func testClosingParkedChatCompletesOnceWhileNativeAlertWithdrawalIsPending() async throws {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        let sheet = try XCTUnwrap(sut.sheetViewController)
        let presenter = holdNativePermission()
        sut.parkSurfaceForResize(animated: false)
        var completionCount = 0

        sut.dismissSheet(animated: false) { completionCount += 1 }
        XCTAssertNil(sheet.parent)
        XCTAssertEqual(completionCount, 1)
        XCTAssertFalse(sut.isSheetPresented)
        XCTAssertTrue(presenter.isPresentingPermission)

        sut.adaptSurface(toPresenter: host, animated: false)
        presenter.completeDismissal()
        presenter.completeDismissal()

        XCTAssertNil(sheet.parent)
        XCTAssertEqual(host.sidebarDetachments.count, 1)
        XCTAssertEqual(host.sidebarPresentations.count, 1)
        XCTAssertEqual(completionCount, 1)
        XCTAssertEqual(mockSelectionJourneyInstrumentation.dismissalCount, 1)
        XCTAssertFalse(sut.isSheetPresented)
        XCTAssertFalse(sut.hasParkedSurface)
    }

    @MainActor
    func testPresenterReplacementWithdrawsOldPermissionWithoutDelayingAdaptation() async throws {
        mockSettings.aiChatURL = URL(string: "https://duck.ai")!
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        let sheet = try XCTUnwrap(sut.sheetViewController)
        let presenter = holdNativePermission()

        sheet.loadViewIfNeeded()
        XCTAssertFalse(sut.browserToolsPermissionPresenter === presenter)
        XCTAssertFalse(presenter.withdrawals.isEmpty)
        sut.parkSurfaceForResize(animated: false)
        XCTAssertEqual(host.sidebarDetachments.count, 1)
        sut.adaptSurface(toPresenter: host, animated: false)
        XCTAssertEqual(host.sidebarPresentations.count, 2)
        XCTAssertTrue(sheet.parent === host)
        XCTAssertTrue(presenter.isPresentingPermission)

        presenter.completeDismissal()

        XCTAssertEqual(host.sidebarDetachments.count, 1)
        XCTAssertEqual(host.sidebarPresentations.count, 2)
        XCTAssertTrue(sheet.parent === host)
        XCTAssertTrue(sut.sheetViewController === sheet)
        XCTAssertTrue(sut.isSheetPresented)
    }

    @MainActor
    func testActivePermissionDoesNotDelayURLClosingSidebarThenForwarding() async throws {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        let sheet = try XCTUnwrap(sut.sheetViewController)
        let presenter = holdNativePermission()
        let url = URL(string: "https://example.com/deferred")!

        sut.aiChatContextualSheetViewController(sheet, didRequestToLoad: url)
        XCTAssertEqual(mockDelegate.didRequestToLoadURLs, [url])
        XCTAssertEqual(host.sidebarDismissals.count, 1)
        XCTAssertFalse(presenter.withdrawals.isEmpty)
        presenter.completeDismissal()

        XCTAssertEqual(host.sidebarDismissals.count, 1)
        XCTAssertEqual(mockDelegate.didRequestToLoadURLs, [url])
        XCTAssertFalse(sut.isSheetPresented)
    }

    @MainActor
    func testInactiveOldURLForwardsWithoutBlockingNewPermissionAdmission() async throws {
        let fixture = BrowserToolsBridgeFixture(enabledFlags: [])
        defer { fixture.cleanUp() }
        sut.browserToolsOwner = fixture.owner
        sut.browserToolsService = fixture.service
        sut.browserToolScopeFactory = { [weak fixture] in fixture?.makeScope() }
        mockSettings.aiChatURL = URL(string: "https://duck.ai")!
        mockFeatureFlagger.enabledFeatureFlags.removeAll { $0 == .aiChatBrowserTools }
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        let oldSheet = try XCTUnwrap(sut.sheetViewController)
        sut.clearActiveChat()
        await sut.presentSheet(from: host, opensOntoSubmittedChat: true)
        let newSheet = try XCTUnwrap(sut.sheetViewController)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1180, height: 820))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        host.view.addSubview(newSheet.view)
        let presenter = try XCTUnwrap(sut.browserToolsPermissionPresenter)
        XCTAssertTrue(presenter.isSurfaceAvailable)
        let url = URL(string: "https://example.com/old")!

        sut.aiChatContextualSheetViewController(oldSheet, didRequestToLoad: url)
        fixture.flags.enabledFeatureFlags = [.aiChatBrowserTools, .aiChatBrowserToolListOpenTabs]
        mockFeatureFlagger.enabledFeatureFlags.append(.aiChatBrowserTools)

        XCTAssertEqual(mockDelegate.didRequestToLoadURLs, [url])
        XCTAssertTrue(presenter.isSurfaceAvailable)
        XCTAssertTrue(sut.sheetViewController === newSheet)
        XCTAssertTrue(sut.isSheetPresented)
    }

    @MainActor
    func testOldSheetDismissAndURLDoNotWithdrawReplacementPermission() async throws {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        let oldSheet = try XCTUnwrap(sut.sheetViewController)
        sut.clearActiveChat()
        await sut.presentSheet(from: host)
        let newSheet = try XCTUnwrap(sut.sheetViewController)
        let presenter = holdNativePermission()

        sut.aiChatContextualSheetViewControllerDidRequestDismiss(oldSheet)
        let url = URL(string: "https://example.com/old")!
        sut.aiChatContextualSheetViewController(oldSheet, didRequestToLoad: url)

        XCTAssertEqual(mockDelegate.didRequestToLoadURLs, [url])
        XCTAssertTrue(presenter.withdrawals.isEmpty)
        XCTAssertTrue(presenter.isPresentingPermission)
        XCTAssertTrue(newSheet.parent === host)
        XCTAssertTrue(sut.isSheetPresented)
        presenter.completeDismissal()
    }

    @MainActor
    func testReopenedChatIsUnaffectedByPreviousPermissionWithdrawal() async throws {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        let sheet = try XCTUnwrap(sut.sheetViewController)
        let presenter = holdNativePermission()

        sut.dismissSheet(animated: false)
        XCTAssertNil(sheet.parent)
        XCTAssertFalse(sut.isSheetPresented)
        XCTAssertTrue(presenter.isPresentingPermission)

        await sut.presentSheet(from: host)
        XCTAssertTrue(sheet.parent === host)
        XCTAssertTrue(sut.isSheetPresented)
        XCTAssertEqual(host.sidebarPresentations.count, 2)
        XCTAssertTrue(presenter.isPresentingPermission)

        presenter.completeDismissal()

        XCTAssertTrue(sheet.parent === host)
        XCTAssertTrue(sut.sheetViewController === sheet)
        XCTAssertTrue(sut.isSheetPresented)
        XCTAssertEqual(host.sidebarPresentations.count, 2)
        XCTAssertEqual(host.sidebarDismissals.count, 1)
    }

    @MainActor
    private func holdNativePermission() -> MockAIChatNativePermissionPresenter {
        mockFeatureFlagger.enabledFeatureFlags.append(.aiChatBrowserTools)
        let presenter = MockAIChatNativePermissionPresenter()
        presenter.autoAnswer = nil
        presenter.holdDismissal = true
        sut.browserToolsPermissionPresenter = presenter
        let prompt = ClientToolPermissionPrompt(requestID: "permission", callID: "call", toolName: "listOpenTabs", targetsOtherTab: false)
        XCTAssertTrue(presenter.present(prompt) { _ in XCTFail("Leaving must not grant permission") })
        return presenter
    }

    @MainActor
    func testWhenAConversationMovesFromTheSidebarToASheetThenItKeepsItsFullHeight() async throws {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host, restoreURL: savedChatURL)
        host.canPresentContextualSidebar = false
        sut.parkSurfaceForResize(animated: true)

        sut.adaptSurface(toPresenter: host)

        let sheet = try XCTUnwrap(sut.sheetViewController)
        XCTAssertEqual(sheet.sheetPresentationController?.selectedDetentIdentifier, .large)
    }

    @MainActor
    func testWhenAChatYetToStartMovesFromTheSidebarToASheetThenItOpensAtHalfHeight() async throws {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        host.canPresentContextualSidebar = false
        sut.parkSurfaceForResize(animated: true)

        sut.adaptSurface(toPresenter: host)

        let sheet = try XCTUnwrap(sut.sheetViewController)
        XCTAssertEqual(sheet.sheetPresentationController?.selectedDetentIdentifier, .medium)
    }

    @MainActor
    func testWhenParkedChatIsDismissedThenItClosesAsIfItHadLeftTheScreen() async {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        host.canPresentContextualSidebar = false
        sut.parkSurfaceForResize(animated: true)
        var didComplete = false

        sut.dismissSheet { didComplete = true }

        XCTAssertTrue(didComplete)
        XCTAssertFalse(sut.isSheetPresented)
        XCTAssertFalse(sut.hasParkedSurface)
        XCTAssertEqual(mockSelectionJourneyInstrumentation.dismissalCount, 1)
    }

    @MainActor
    func testWhenChatIsClearedWhileParkedThenNothingIsLeftToPlace() async {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        host.canPresentContextualSidebar = false
        sut.parkSurfaceForResize(animated: true)

        sut.clearActiveChat()
        sut.adaptSurface(toPresenter: host)

        XCTAssertNil(sut.sheetViewController)
        XCTAssertFalse(sut.hasParkedSurface)
        XCTAssertEqual(host.modalPresentationCount, 0)
    }

    @MainActor
    func testWhenWindowGrowsRoomForTheSidebarThenTheSheetMovesIntoIt() async throws {
        // A real window loads the chat's web view, and any page outside Duck.ai would close the sheet as a link.
        mockSettings.aiChatURL = URL(string: "https://duck.ai")!
        let host = makeSidebarHost()
        host.presentsModally = true
        host.canPresentContextualSidebar = false
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1180, height: 820))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        await sut.presentSheet(from: host)
        let sheet = try XCTUnwrap(sut.sheetViewController)
        let presented = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            sheet.presentingViewController != nil && !sheet.isBeingPresented
        }, object: nil)
        await fulfillment(of: [presented], timeout: 5)
        host.canPresentContextualSidebar = true

        sut.adaptSurface(toPresenter: host)

        let movedIntoSidebar = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            host.sidebarPresentations.contains { $0 === sheet }
        }, object: nil)
        await fulfillment(of: [movedIntoSidebar], timeout: 5)
        XCTAssertNil(sheet.presentingViewController)
        XCTAssertEqual(sheet.surfaceStyle, .sidebar)
        XCTAssertTrue(sut.isSheetPresented)
        XCTAssertEqual(mockSelectionJourneyInstrumentation.dismissalCount, 0)
    }

    // MARK: - Sidebar Per Tab Tests

    @MainActor
    func testWhenTheTabLeavesTheScreenThenItsSidebarChatLeavesWithItStillOpen() async {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        let sheet = sut.sheetViewController

        sut.tabWillLeaveScreen()

        XCTAssertTrue(host.sidebarDetachments.first === sheet)
        XCTAssertFalse(sut.isSheetInSidebar)
        XCTAssertTrue(sut.isSheetPresented)
        XCTAssertTrue(sut.sheetViewController === sheet)
        XCTAssertEqual(mockSelectionJourneyInstrumentation.dismissalCount, 0)
    }

    @MainActor
    func testWhenTheTabComesBackThenTheSameChatReturnsToTheSidebarAtOnce() async {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        let sheet = sut.sheetViewController
        sut.tabWillLeaveScreen()

        sut.tabDidReturnToScreen(presentedFrom: host)

        XCTAssertEqual(host.sidebarPresentations.count, 2)
        XCTAssertTrue(host.sidebarPresentations.last === sheet)
        XCTAssertEqual(host.sidebarPresentationsAnimated.last, false)
        XCTAssertTrue(sut.isSheetInSidebar)
        XCTAssertFalse(sut.hasParkedSurface)
        XCTAssertEqual(host.modalPresentationCount, 0)
    }

    @MainActor
    func testWhenATabWithoutAnOpenSidebarComesBackThenNothingOpens() async {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        sut.dismissSheet()
        sut.tabWillLeaveScreen()

        sut.tabDidReturnToScreen(presentedFrom: host)

        XCTAssertEqual(host.sidebarPresentations.count, 1)
        XCTAssertFalse(sut.isSheetPresented)
    }

    @MainActor
    func testWhenTheTabLeavesThenTheVisitToDuckAIEndsOnceEvenIfAskedAgain() async {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)

        // The tabs bar asks before switching, and the switch asks again.
        sut.tabWillLeaveScreen()
        sut.tabWillLeaveScreen()

        XCTAssertEqual(host.sidebarDetachments.count, 1)
        XCTAssertEqual(mockDelegate.closedSurfaceCount, 1)
    }

    @MainActor
    func testWhenTheSidebarIsSlidingOutAsTheTabLeavesThenItStaysClosedWhenTheTabComesBack() async {
        let host = makeSidebarHost()
        host.holdsDismissals = true
        await sut.presentSheet(from: host)
        sut.dismissSheet()

        sut.tabWillLeaveScreen()
        sut.tabDidReturnToScreen(presentedFrom: host)

        XCTAssertTrue(host.sidebarDetachments.isEmpty)
        XCTAssertEqual(host.sidebarPresentations.count, 1)
        XCTAssertFalse(sut.isSheetPresented)
    }

    @MainActor
    func testWhenTheWindowNarrowedWhileTheTabWasAwayThenTheChatComesBackAsASheet() async {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        let sheet = sut.sheetViewController
        sut.tabWillLeaveScreen()
        host.canPresentContextualSidebar = false

        sut.tabDidReturnToScreen(presentedFrom: host)

        XCTAssertEqual(host.modalPresentationCount, 1)
        XCTAssertTrue(sut.sheetViewController === sheet)
        XCTAssertEqual(sheet?.surfaceStyle, .sheet)
        XCTAssertTrue(sut.isSheetPresented)
    }

    @MainActor
    func testWhenATabAwayWithItsSidebarClosesThenTheChatClosesWithoutEndingTheVisitAgain() async {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        sut.tabWillLeaveScreen()

        sut.closeSurfaceAwayWithTab()

        XCTAssertFalse(sut.isSheetPresented)
        XCTAssertFalse(sut.hasParkedSurface)
        XCTAssertEqual(mockSelectionJourneyInstrumentation.dismissalCount, 1)
        XCTAssertEqual(mockDelegate.closedSurfaceCount, 1)
    }

    @MainActor
    func testWhenTheChatIsNotAwayWithItsTabThenClosingAwayChatsLeavesItOnScreen() async {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)

        sut.closeSurfaceAwayWithTab()

        XCTAssertTrue(sut.isSheetInSidebar)
        XCTAssertTrue(sut.isSheetPresented)
    }

    @MainActor
    func testWhenChatIsClearedWhileAwayWithItsTabThenNothingComesBackWithTheTab() async {
        let host = makeSidebarHost()
        await sut.presentSheet(from: host)
        sut.tabWillLeaveScreen()

        sut.clearActiveChat()
        sut.tabDidReturnToScreen(presentedFrom: host)

        XCTAssertNil(sut.sheetViewController)
        XCTAssertEqual(host.sidebarPresentations.count, 1)
        XCTAssertEqual(mockDelegate.closedSurfaceCount, 1)
    }

    // MARK: - originatingURLPublisher Tests

    @MainActor
    func test_originatingURLPublisher_emitsTabURL() throws {
        var received: [URL?] = []
        sut.originatingURLPublisher
            .sink { received.append($0) }
            .store(in: &cancellables)

        originatingTabURLSubject.send(URL(string: "https://example.com")!)

        XCTAssertEqual(received.last??.absoluteString, "https://example.com")
    }

    @MainActor
    func test_originatingURLPublisher_emitsNilOnClear() throws {
        let url = URL(string: "https://example.com")!
        originatingTabURLSubject.send(url)

        var received: [URL?] = []
        sut.originatingURLPublisher
            .sink { received.append($0) }
            .store(in: &cancellables)

        originatingTabURLSubject.send(nil)

        XCTAssertEqual(received, [url, nil])
    }

    // MARK: - Suggestion Tap Attach Tests

    @MainActor
    func testAttachForSuggestionSkipsCollectionWhenChipAlreadyAttached() async {
        await sut.presentSheet(from: mockPresentingVC)
        sut.sessionState.attachContextFromSuggestionTap(makeTestContext())
        mockPageContextHandler.triggerContextCollectionCallCount = 0

        await sut.aiChatContextualSheetViewControllerAttachContextForSuggestion(sut.sheetViewController!)

        // Reuses the existing attachment; no fresh collection is triggered.
        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 0)
    }

    @MainActor
    func testAttachForSuggestionCollectsAndAttachesFreshContext() async {
        mockSettings.isAutomaticContextAttachmentEnabled = false
        await sut.presentSheet(from: mockPresentingVC)
        mockPageContextHandler.triggerContextCollectionCallCount = 0

        let fresh = makeTestContext(title: "Fresh", url: "https://example.com/fresh")
        mockPageContextHandler.onTriggerContextCollection = { [weak self] in
            self?.mockPageContextHandler.sendContext(fresh)
        }

        await sut.aiChatContextualSheetViewControllerAttachContextForSuggestion(sut.sheetViewController!)

        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 1)
        guard case .attached(let attached) = sut.sessionState.chipState else {
            return XCTFail("Expected chip attached after fresh collection")
        }
        XCTAssertEqual(attached.contextData.url, "https://example.com/fresh")
    }

    @MainActor
    func testAttachForSuggestionDoesNotAttachWhenCollectionUnavailable() async {
        await sut.presentSheet(from: mockPresentingVC)
        mockPageContextHandler.triggerContextCollectionCallCount = 0
        // JS collection can't start (e.g. web view torn down) → await yields nil.
        mockPageContextHandler.triggerContextCollectionReturnValue = false

        await sut.aiChatContextualSheetViewControllerAttachContextForSuggestion(sut.sheetViewController!)

        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 1)
        XCTAssertEqual(sut.sessionState.chipState.description, "placeholder")
    }

    // MARK: - Empty Page (No URL) Tests

    @MainActor
    func testPresentSheetDoesNotCollectWhenNoPageURL() async {
        // No page loaded (nil URL, e.g. iPad start/empty page).
        mockSettings.isAutomaticContextAttachmentEnabled = true

        await sut.presentSheet(from: mockPresentingVC)

        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 0)
    }

    @MainActor
    func testPresentSheetCollectsWhenPageURLPresent() async {
        originatingTabURLSubject.send(URL(string: "https://example.com/page")!)
        mockSettings.isAutomaticContextAttachmentEnabled = true

        await sut.presentSheet(from: mockPresentingVC)

        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 1)
    }

    @MainActor
    func testPresentSheetDoesNotCollectSignalsOnlyWhenNoPageURL() async {
        // Auto-attach OFF would normally collect signals-only, but not without a URL.
        mockSettings.isAutomaticContextAttachmentEnabled = false

        await sut.presentSheet(from: mockPresentingVC)

        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 0)
    }

    @MainActor
    func testPresentSheetCollectsSignalsOnlyWhenAutoAttachOff() async {
        // Auto-attach OFF + a page URL → signals-only collection with the spinner on.
        originatingTabURLSubject.send(URL(string: "https://example.com/page")!)
        mockSettings.isAutomaticContextAttachmentEnabled = false

        await sut.presentSheet(from: mockPresentingVC)

        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 1)
        XCTAssertEqual(sut.sessionState.suggestionsLoadState, .loading)
    }

    // MARK: - Fresh Context URL Filter Tests

    @MainActor
    func testAttachForSuggestionSkipsEmissionForStaleURL() async {
        // Given - the tab finished loading a target URL; the sheet is on the start surface
        mockSettings.isAutomaticContextAttachmentEnabled = false
        await sut.presentSheet(from: mockPresentingVC)
        didFinishTabURLSubject.send(URL(string: "https://example.com/target")!)
        // The didFinish sink handles the navigation in a Task; wait for its signals-only collection
        // to land before resetting the counter.
        await yieldUntil { [weak self] in self?.mockPageContextHandler.triggerContextCollectionCallCount == 1 }
        mockPageContextHandler.triggerContextCollectionCallCount = 0

        // A stale emission (previous page) arrives before the one matching the current URL
        mockPageContextHandler.onTriggerContextCollection = { [weak self] in
            self?.mockPageContextHandler.sendContext(self?.makeTestContext(title: "Stale", url: "https://other.example/old"))
            self?.mockPageContextHandler.sendContext(self?.makeTestContext(title: "Target", url: "https://example.com/target"))
        }

        // When
        await sut.aiChatContextualSheetViewControllerAttachContextForSuggestion(sut.sheetViewController!)

        // Then - only the context matching the current page attaches
        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 1)
        guard case .attached(let attached) = sut.sessionState.chipState else {
            return XCTFail("Expected chip attached after matching emission")
        }
        XCTAssertEqual(attached.contextData.url, "https://example.com/target")
        XCTAssertEqual(attached.contextData.title, "Target")
    }

    // MARK: - Initial UTI Attachment Tests

    @MainActor
    func testInitialUTIAttachmentIsPendingSubmitForPreSubmitChipWithImmediateUTI() {
        mockUnifiedToggleInputFeature.isAvailable = true
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatContextualUnifiedToggleInput]
        sut.sessionState.attachContextFromSuggestionTap(makeTestContext(title: "Attached"))

        let attachment = sut.initialUTIAttachment

        XCTAssertEqual(attachment.context?.contextData.title, "Attached")
        XCTAssertEqual(attachment.deliveryState, .pendingSubmit)
    }

    @MainActor
    func testInitialUTIAttachmentIsDeliveredForChipWhenChatActive() {
        mockUnifiedToggleInputFeature.isAvailable = true
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatContextualUnifiedToggleInput]
        sut.sessionState.attachContextFromSuggestionTap(makeTestContext(title: "Attached"))
        sut.sessionState.handlePromptSubmission("Hello")

        let attachment = sut.initialUTIAttachment

        XCTAssertEqual(attachment.context?.contextData.title, "Attached")
        XCTAssertEqual(attachment.deliveryState, .delivered)
    }

    @MainActor
    func testInitialUTIAttachmentIsDeliveredForChipWhenImmediateUTIDisabled() {
        // Base web UTI without the immediate contextual flag: carry-over arrives already delivered
        mockUnifiedToggleInputFeature.isAvailable = true
        mockFeatureFlagger.enabledFeatureFlags = []
        sut.sessionState.attachContextFromSuggestionTap(makeTestContext(title: "Attached"))

        let attachment = sut.initialUTIAttachment

        XCTAssertEqual(attachment.context?.contextData.title, "Attached")
        XCTAssertEqual(attachment.deliveryState, .delivered)
    }

    @MainActor
    func testInitialUTIAttachmentFallsBackToLatestContextWhenChatActiveWithoutChip() {
        // Auto-attach OFF stores the collected context without attaching the chip
        mockSettings.isAutomaticContextAttachmentEnabled = false
        sut.sessionState.updateContext(makeTestContext(title: "Latest"))
        sut.sessionState.handlePromptSubmission("Hello")

        let attachment = sut.initialUTIAttachment

        XCTAssertEqual(attachment.context?.contextData.title, "Latest")
        XCTAssertEqual(attachment.deliveryState, .pendingSubmit)
    }

    @MainActor
    func testInitialUTIAttachmentIsEmptyWithoutAnyContext() {
        let attachment = sut.initialUTIAttachment

        XCTAssertNil(attachment.context)
        XCTAssertEqual(attachment.deliveryState, .delivered)
    }

    // MARK: - Suggested Page Context

    @MainActor
    func testNavigatingWithAnActiveChatAndAutoAttachOffOffersTheNewPage() async throws {
        // Given
        mockUnifiedToggleInputFeature.isAvailable = true
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatContextualUnifiedToggleInput]
        mockSettings.isAutomaticContextAttachmentEnabled = false
        await sut.presentSheet(from: mockPresentingVC)
        let host = try XCTUnwrap(sut.persistentUTIHost)
        sut.sessionState.beginChatForUTISubmission()
        sut.sessionState.updateUnifiedToggleInputActive(true)
        originatingTabURLSubject.send(URL(string: "https://en.wikipedia.org/wiki/Tokamak")!)
        mockPageContextHandler.triggerContextCollectionCallCount = 0

        // When
        await sut.notifyPageChanged()
        mockPageContextHandler.sendContext(makeTestContext(title: "Tokamak", url: "https://en.wikipedia.org/wiki/Tokamak"))
        await yieldUntil { host.chipViewModel.suggestedContext != nil }

        // Then — the page was read and offered, but nothing is attached
        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 1)
        XCTAssertEqual(host.chipViewModel.suggestedContext?.title, "Tokamak")
        XCTAssertNil(host.chipViewModel.attachedContext)
        XCTAssertNil(host.chipViewModel.pendingAttachedContextData)
        XCTAssertEqual(sut.sessionState.chipState, .placeholder)
    }

    @MainActor
    func testAcceptingTheOfferAttachesThePageWithoutCollectingItAgain() async throws {
        // Given
        mockUnifiedToggleInputFeature.isAvailable = true
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatContextualUnifiedToggleInput]
        mockSettings.isAutomaticContextAttachmentEnabled = false
        await sut.presentSheet(from: mockPresentingVC)
        let host = try XCTUnwrap(sut.persistentUTIHost)
        sut.sessionState.beginChatForUTISubmission()
        sut.sessionState.updateUnifiedToggleInputActive(true)
        originatingTabURLSubject.send(URL(string: "https://en.wikipedia.org/wiki/Tokamak")!)
        await sut.notifyPageChanged()
        mockPageContextHandler.sendContext(makeTestContext(title: "Tokamak", url: "https://en.wikipedia.org/wiki/Tokamak"))
        await yieldUntil { host.chipViewModel.suggestedContext != nil }
        mockPageContextHandler.triggerContextCollectionCallCount = 0

        // When
        host.chipViewModel.tapToAttach()
        await yieldUntil { host.chipViewModel.attachedContext != nil }

        // Then
        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 0, "The page was already read")
        XCTAssertEqual(host.chipViewModel.pendingAttachedContextData?.title, "Tokamak")
        XCTAssertNil(host.chipViewModel.suggestedContext)
        XCTAssertNotNil(host.chipViewModel.attachedContext)
    }

    // MARK: - Recent chats storage

    @MainActor
    func testRecentChatsInFireModeComeFromFireStorageOnly() async throws {
        let fireStorage = MockDuckAiChatStorage()
        try mockNativeStorage.putChat(chatId: "regular", data: makeChatData(chatId: "regular"))
        try fireStorage.putChat(chatId: "fire", data: makeChatData(chatId: "fire"))

        let reader = makeRecentChatsReader(isFireMode: true, fireModeStorage: fireStorage)
        let result = await reader.fetchSuggestions(query: nil, maxChats: 5)

        XCTAssertEqual((result.pinned + result.recent).map { $0.chatId }, ["fire"])
    }

    @MainActor
    func testRecentChatsInFireModeWithoutFireStorageAreEmpty() async throws {
        try mockNativeStorage.putChat(chatId: "regular", data: makeChatData(chatId: "regular"))

        let reader = makeRecentChatsReader(isFireMode: true, fireModeStorage: nil)
        let result = await reader.fetchSuggestions(query: nil, maxChats: 5)

        XCTAssertTrue((result.pinned + result.recent).isEmpty)
    }

    @MainActor
    private func makeRecentChatsReader(isFireMode: Bool, fireModeStorage: DuckAiNativeStorageHandling?) -> AIChatSuggestionsReading {
        AIChatSuggestionsReader.makeRecentChatsReader(isFireMode: isFireMode,
                                                      nativeStorageHandler: mockNativeStorage,
                                                      fireModeStorageHandler: fireModeStorage,
                                                      featureFlagger: mockFeatureFlagger,
                                                      privacyConfig: MockPrivacyConfigurationManager())
    }

    private func makeChatData(chatId: String) throws -> Data {
        let lastEdit = AIChatSuggestion.formatISO8601Date(Date()) ?? ""
        return try JSONSerialization.data(withJSONObject: [
            "chatId": chatId,
            "title": chatId,
            "model": "gpt-4o-mini",
            "lastEdit": lastEdit,
            "pinned": false,
            "messages": [["role": "user", "content": "Hello"]]
        ] as [String: Any])
    }

    // MARK: - Open Duck.ai

    /// Rebuilt because the host snapshots availability, so it must be on before the coordinator exists.
    @MainActor
    private func makeCoordinatorWithFloatingInput() -> AIChatContextualSheetCoordinator {
        let floatingInputFeature = MockFloatingInputFeature()
        floatingInputFeature.isAvailable = true
        let coordinator = AIChatContextualSheetCoordinator(
            voiceSearchHelper: MockVoiceSearchHelper(),
            aiChatSettings: mockSettings,
            privacyConfigurationManager: MockPrivacyConfigurationManager(),
            contentBlockingAssetsPublisher: contentBlockingSubject.eraseToAnyPublisher(),
            featureDiscovery: MockFeatureDiscovery(),
            featureFlagger: mockFeatureFlagger,
            unifiedToggleInputFeature: mockUnifiedToggleInputFeature,
            floatingInputFeature: floatingInputFeature,
            pageContextHandler: mockPageContextHandler,
            tabURLPublishers: AIChatTabURLPublishers(
                originating: originatingTabURLSubject.eraseToAnyPublisher(),
                didFinish: didFinishTabURLSubject.eraseToAnyPublisher()
            ),
            usageContextProvider: UsageContextProvider(),
            onboardingActivationRecorder: NullSubscriptionOnboardingActivationRecorder(),
            onboardingExperimentMetricStore: MockSubscriptionOnboardingExperimentMetricStore()
        )
        coordinator.delegate = mockDelegate
        return coordinator
    }

    @MainActor
    func testOpenDuckAIOpensATabCarryingNoChatID() async {
        sut = makeCoordinatorWithFloatingInput()
        await sut.presentSheet(from: mockPresentingVC)

        sut.aiChatContextualSheetViewControllerDidRequestOpenDuckAI(sut.sheetViewController!)

        XCTAssertEqual(mockDelegate.didRequestExpandURLs.count, 1)
        XCTAssertNil(mockDelegate.didRequestExpandURLs.first?.duckAIChatID, "opens Duck.ai itself, not the chat being left")
    }

    /// Going to Duck.ai leaves this sheet's chat alone — only New Chat clears it.
    @MainActor
    func testOpenDuckAILeavesTheContextualChatIntact() async {
        sut = makeCoordinatorWithFloatingInput()
        await sut.presentSheet(from: mockPresentingVC)
        mockDelegate.contextualChatURLUpdates = []

        sut.aiChatContextualSheetViewControllerDidRequestOpenDuckAI(sut.sheetViewController!)

        XCTAssertTrue(mockDelegate.contextualChatURLUpdates.isEmpty, "the tab keeps the chat it can still reopen")
        XCTAssertTrue(mockDelegate.deletedChatIDs.isEmpty)
    }

    // MARK: - New Chat Reset Tests

    @MainActor
    func testNewChatCollectsSignalsOnlyWhenAutoAttachOff() async {
        mockSettings.isAutomaticContextAttachmentEnabled = false
        await sut.presentSheet(from: mockPresentingVC)
        mockPageContextHandler.triggerContextCollectionCallCount = 0
        mockDelegate.contextualChatURLUpdates = []

        sut.aiChatContextualSheetViewControllerDidRequestNewChat(sut.sheetViewController!)

        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 1)
        XCTAssertEqual(sut.sessionState.suggestionsLoadState, .loading)
        XCTAssertEqual(mockDelegate.contextualChatURLUpdates.count, 1)
        XCTAssertNil(mockDelegate.contextualChatURLUpdates[0])
    }

    @MainActor
    func testNewChatBeginsLoadingSuggestionsAndCollectsWhenAutoAttachOn() async {
        mockSettings.isAutomaticContextAttachmentEnabled = true
        await sut.presentSheet(from: mockPresentingVC)
        mockPageContextHandler.triggerContextCollectionCallCount = 0

        sut.aiChatContextualSheetViewControllerDidRequestNewChat(sut.sheetViewController!)

        XCTAssertEqual(mockPageContextHandler.triggerContextCollectionCallCount, 1)
        XCTAssertEqual(sut.sessionState.suggestionsLoadState, .loading)
    }

    // MARK: - Helpers

    private func makeSidebarHost() -> RecordingSidebarHost {
        mockFeatureFlagger.enabledFeatureFlags.append(.ipadAIChatContextSidebar)
        return RecordingSidebarHost()
    }

    /// Yields the main actor until `condition` holds (or the timeout elapses), letting
    /// main-queue context deliveries run between checks.
    private func yieldUntil(_ condition: () -> Bool, timeout: TimeInterval = 2.0) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            await Task.yield()
        }
    }

    // MARK: - Restoring a chat that may have been deleted

    @MainActor
    private func restoredURL() async -> URL? {
        await sut.presentSheet(from: mockPresentingVC, restoreURL: savedChatURL)
        return sut.sessionState.contextualChatURL
    }

    @MainActor
    func testWhenTheSavedChatIsStillInTheStoreThenItIsRestored() async throws {
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatNativeDataAccess]
        try mockNativeStorage.putChat(chatId: savedChatID, data: Data())

        let restored = await restoredURL()

        XCTAssertEqual(restored, savedChatURL)
    }

    @MainActor
    func testWhenTheSavedChatWasDeletedThenItIsNotRestored() async {
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatNativeDataAccess]

        let restored = await restoredURL()

        XCTAssertNil(restored)
    }

    @MainActor
    func testWhenAnOpenChatIsDeletedElsewhereThenItDoesNotReopen() async throws {
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatNativeDataAccess]
        try mockNativeStorage.putChat(chatId: savedChatID, data: Data())
        await sut.presentSheet(from: mockPresentingVC, restoreURL: savedChatURL)
        sut.aiChatContextualSheetViewControllerDidDismiss(try XCTUnwrap(sut.sheetViewController))
        XCTAssertTrue(sut.sessionState.hasActiveChat)

        try mockNativeStorage.deleteChat(chatId: savedChatID)
        await sut.presentSheet(from: mockPresentingVC)

        XCTAssertFalse(sut.sessionState.hasActiveChat)
        XCTAssertNil(sut.sessionState.contextualChatURL)
    }

    @MainActor
    func testWhenTheSheetIsOnScreenThenADeletionLeavesItAlone() async throws {
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatNativeDataAccess]
        try mockNativeStorage.putChat(chatId: savedChatID, data: Data())
        await sut.presentSheet(from: mockPresentingVC, restoreURL: savedChatURL)

        try mockNativeStorage.deleteChat(chatId: savedChatID)
        await sut.presentSheet(from: mockPresentingVC)

        XCTAssertNotNil(sut.sheetViewController, "clearing the chat would orphan the sheet on screen")
        XCTAssertTrue(sut.isSheetPresented)
        XCTAssertTrue(sut.sessionState.hasActiveChat)
    }

    @MainActor
    func testWhenAnOpenChatStillExistsThenItReopens() async throws {
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatNativeDataAccess]
        try mockNativeStorage.putChat(chatId: savedChatID, data: Data())
        await sut.presentSheet(from: mockPresentingVC, restoreURL: savedChatURL)

        await sut.presentSheet(from: mockPresentingVC)

        XCTAssertTrue(sut.sessionState.hasActiveChat)
        XCTAssertEqual(sut.sessionState.contextualChatURL, savedChatURL)
    }

    @MainActor
    func testWhenANewChatHasNotBeenWrittenYetThenItsAbsenceIsNotTreatedAsDeletion() async throws {
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatNativeDataAccess]
        await sut.presentSheet(from: mockPresentingVC)
        let sheet = try XCTUnwrap(sut.sheetViewController)
        sut.sessionState.handlePromptSubmission("hello", url: savedChatURL)
        sut.aiChatContextualSheetViewControllerDidDismiss(sheet)

        await sut.presentSheet(from: mockPresentingVC)

        XCTAssertTrue(sut.sessionState.hasActiveChat, "the frontend had named the chat but not yet saved it")
        XCTAssertEqual(sut.sessionState.contextualChatURL, savedChatURL)
    }

    @MainActor
    func testWhenTheBridgeConfirmedTheWriteThenALaterAbsenceIsTreatedAsDeletion() async throws {
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatNativeDataAccess]
        await sut.presentSheet(from: mockPresentingVC)
        let sheet = try XCTUnwrap(sut.sheetViewController)
        sut.sessionState.handlePromptSubmission("hello", url: savedChatURL)
        sut.aiChatContextualSheetViewController(sheet, didPersistChatWithID: savedChatID)
        sut.aiChatContextualSheetViewControllerDidDismiss(sheet)

        await sut.presentSheet(from: mockPresentingVC)

        XCTAssertFalse(sut.sessionState.hasActiveChat)
        XCTAssertNil(sut.sessionState.contextualChatURL)
    }

    @MainActor
    func testWhenTheSavedChatWasDeletedThenTheTabsStaleURLIsCleared() async {
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatNativeDataAccess]
        mockDelegate.contextualChatURLUpdates = []

        _ = await restoredURL()

        XCTAssertTrue(mockDelegate.contextualChatURLUpdates.contains { $0 == nil },
                      "the tab must be told to drop the URL of a chat that no longer exists")
    }

    @MainActor
    func testWhenTheSavedChatIsStillInTheStoreThenTheTabsURLIsLeftAlone() async throws {
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatNativeDataAccess]
        try mockNativeStorage.putChat(chatId: savedChatID, data: Data())
        mockDelegate.contextualChatURLUpdates = []

        _ = await restoredURL()

        XCTAssertFalse(mockDelegate.contextualChatURLUpdates.contains { $0 == nil },
                       "a chat that restored fine must keep the tab's URL")
    }

    @MainActor
    func testWhenTheStoreCannotBeReadThenTheSavedChatIsStillRestored() async {
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatNativeDataAccess]
        mockNativeStorage.failsReads = true

        let restored = await restoredURL()

        XCTAssertEqual(restored, savedChatURL)
    }

    @MainActor
    func testWhenTheStoreIsStillSettingUpThenTheSavedChatIsStillRestored() async {
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatNativeDataAccess]
        mockNativeStorage.setupSucceeded = nil

        let restored = await restoredURL()

        XCTAssertEqual(restored, savedChatURL)
    }

    @MainActor
    func testWhenTheStoreSetupFailedThenTheSavedChatIsStillRestored() async {
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatNativeDataAccess]
        mockNativeStorage.setupSucceeded = false

        let restored = await restoredURL()

        XCTAssertEqual(restored, savedChatURL)
    }

    @MainActor
    func testWhenTheStoreIsNotMigratedThenTheSavedChatIsStillRestored() async {
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatNativeDataAccess]
        mockNativeStorage.migrationDone = false

        let restored = await restoredURL()

        XCTAssertEqual(restored, savedChatURL)
    }

    @MainActor
    func testWhenNativeDataAccessIsOffThenTheSavedChatIsStillRestored() async {
        mockFeatureFlagger.enabledFeatureFlags = []

        let restored = await restoredURL()

        XCTAssertEqual(restored, savedChatURL)
    }

    private func makeTestContext(title: String = "Test Page",
                                 url: String = "https://example.com",
                                 pageTypeSignals: AIChatPageTypeSignals? = nil) -> AIChatPageContext {
        let contextData = AIChatPageContextData(
            title: title,
            favicon: [],
            url: url,
            content: "Test content",
            truncated: false,
            fullContentLength: 12,
            pageTypeSignals: pageTypeSignals
        )
        return AIChatPageContext(contextData: contextData, favicon: nil)
    }

    @MainActor
    private func waitForAttachedChip(file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<5 {
            if case .attached = sut.sessionState.chipState {
                return
            }
            await Task.yield()
        }

        XCTFail("Expected attached chip state", file: file, line: line)
    }

}

final class MockDuckAiChatStorage: DuckAiNativeStorageHandling {

    struct ReadFailure: Error {}

    var failsReads = false
    var migrationDone = true
    var setupSucceeded: Bool? = true

    private let backing = DuckAiNativeMemoryStorageHandler()

    func getChat(chatId: String) throws -> DuckAiChatRecord? {
        if failsReads { throw ReadFailure() }
        return try backing.getChat(chatId: chatId)
    }

    func isMigrationDone() throws -> Bool { migrationDone }
    func isMigrationDone(key: String) throws -> Bool { migrationDone }

    func putEntry(key: String, value: Any) throws { try backing.putEntry(key: key, value: value) }
    func getEntry(key: String) throws -> Any? { try backing.getEntry(key: key) }
    func getAllEntries() throws -> [String: Any] { try backing.getAllEntries() }
    func deleteEntry(key: String) throws { try backing.deleteEntry(key: key) }
    func deleteAllEntries() throws { try backing.deleteAllEntries() }
    func replaceAllEntries(_ entries: [String: Any]) throws { try backing.replaceAllEntries(entries) }
    func putChat(chatId: String, data: Data) throws { try backing.putChat(chatId: chatId, data: data) }
    func putChats(_ chats: [DuckAiChatRecord]) throws { try backing.putChats(chats) }
    func getAllChats() throws -> [DuckAiChatRecord] { try backing.getAllChats() }
    func deleteChat(chatId: String) throws { try backing.deleteChat(chatId: chatId) }
    func deleteAllChats() throws { try backing.deleteAllChats() }
    func putFile(uuid: String, chatId: String, data: Data) throws { try backing.putFile(uuid: uuid, chatId: chatId, data: data) }
    func getFile(uuid: String) throws -> DuckAiFileContent? { try backing.getFile(uuid: uuid) }
    func listFiles() throws -> [DuckAiFileMetadata] { try backing.listFiles() }
    func deleteFile(uuid: String) throws { try backing.deleteFile(uuid: uuid) }
    func deleteFiles(chatId: String) throws { try backing.deleteFiles(chatId: chatId) }
    func deleteAllFiles() throws { try backing.deleteAllFiles() }
    func markMigrationDone(key: String) throws { try backing.markMigrationDone(key: key) }
}
