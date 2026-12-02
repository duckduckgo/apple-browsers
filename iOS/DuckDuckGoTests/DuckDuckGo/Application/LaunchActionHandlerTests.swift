//
//  LaunchActionHandlerTests.swift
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

import UIKit
import Testing
import Core
@testable import DuckDuckGo
@_spi(Testing) import PixelKit

final class MockURLHandler: URLHandling {

    var handleURLCalled = false
    var lastHandledURL: URL?
    var shouldProcessDeepLinkResult = true

    func handleURL(_ url: URL) {
        handleURLCalled = true
        lastHandledURL = url
    }

    func shouldProcessDeepLink(_ url: URL) -> Bool {
        shouldProcessDeepLinkResult
    }

}

final class MockShortcutItemHandler: ShortcutItemHandling {

    var handleShortcutItemCalled = false
    var lastHandledShortcutItem: UIApplicationShortcutItem?

    func handleShortcutItem(_ item: UIApplicationShortcutItem) {
        handleShortcutItemCalled = true
        lastHandledShortcutItem = item
    }

}

final class MockUserActivityHandler: UserActivityHandling {

    var handleUserActivityCalled = false
    var lastHandledUserActivity: NSUserActivity?
    var handleUserActivityResult = true

    @discardableResult
    func handleUserActivity(_ userActivity: NSUserActivity) -> Bool {
        handleUserActivityCalled = true
        lastHandledUserActivity = userActivity
        return handleUserActivityResult
    }

}

final class MockKeyboardPresenter: KeyboardPresenting {

    var showKeyboardOnLaunchCalled = false
    var showKeyboardOnNewTabPageCreatedCallCount = 0
    var appOpenKeyboardDeclinedCallCount = 0
    var lastBackgroundDate: Date?
    var isAfterIdleReturn = false
    var hasCompletedAuthentication = true

    func showKeyboardOnLaunch(lastBackgroundDate: Date?, hasCompletedAuthentication: Bool, isAfterIdleReturn: Bool) {
        showKeyboardOnLaunchCalled = true
        self.lastBackgroundDate = lastBackgroundDate
        self.hasCompletedAuthentication = hasCompletedAuthentication
        self.isAfterIdleReturn = isAfterIdleReturn
    }

    func showKeyboardOnNewTabPageCreated() {
        showKeyboardOnNewTabPageCreatedCallCount += 1
    }

    func appOpenKeyboardDeclined() {
        appOpenKeyboardDeclinedCallCount += 1
    }

}

@MainActor
final class MockIdleReturnLaunchDelegate: IdleReturnLaunchDelegate {
    var showNewTabPageAfterIdleReturnCalled = false
    var lastIsFirstForeground: Bool?
    var showNewTabPageAfterIdleReturnResult: IdleReturnNewTabPageResult = .suppressed
    var completesNewTabPageImmediately = true
    var newTabPageCompletion: ((IdleReturnNewTabPageResult) -> Void)?
    var markLastUsedTabAsResumedAfterIdleCalled = false
    var recordNewTabPageDrawnAtLaunchCalled = false
    var recordNewTabPageDrawnAtLaunchResult: IdleReturnNewTabPageResult = .openedNewTab
    var recordOrdinaryReturnCalled = false
    var lastTimeAwayMs: Int?
    var releaseHeldNewTabPageCalled = false

    func recordOrdinaryReturn(timeAwayMs: Int?) {
        recordOrdinaryReturnCalled = true
        lastTimeAwayMs = timeAwayMs
    }

    func showNewTabPageAfterIdleReturn(timeAwayMs: Int?, isFirstForeground: Bool, completion: @escaping (IdleReturnNewTabPageResult) -> Void) {
        showNewTabPageAfterIdleReturnCalled = true
        lastIsFirstForeground = isFirstForeground
        lastTimeAwayMs = timeAwayMs
        if completesNewTabPageImmediately {
            completion(showNewTabPageAfterIdleReturnResult)
        } else {
            newTabPageCompletion = completion
        }
    }

    func recordNewTabPageDrawnAtLaunch(timeAwayMs: Int?, completion: @escaping (IdleReturnNewTabPageResult) -> Void) {
        recordNewTabPageDrawnAtLaunchCalled = true
        lastTimeAwayMs = timeAwayMs
        completion(recordNewTabPageDrawnAtLaunchResult)
    }

    func markLastUsedTabAsResumedAfterIdle(timeAwayMs: Int?) {
        markLastUsedTabAsResumedAfterIdleCalled = true
        lastTimeAwayMs = timeAwayMs
    }

    func releaseHeldNewTabPage() {
        releaseHeldNewTabPageCalled = true
    }
}

@MainActor
final class LaunchActionHandlerTests {

    let urlHandler = MockURLHandler()
    let shortcutItemHandler = MockShortcutItemHandler()
    let userActivityHandler = MockUserActivityHandler()
    let keyboardPresenter = MockKeyboardPresenter()
    let launchSourceManager = MockLaunchSourceManager()
    let idleReturnDelegate = MockIdleReturnLaunchDelegate()
    let pixelKitMock = PixelKitMock()
    lazy var launchActionHandler = makeHandler()

    func makeHandler(outcome: IdleReturnOutcome = .ordinary(timeAwayMs: nil),
                     drewNewTabPage: Bool = false) -> LaunchActionHandler {
        LaunchActionHandler(
            urlHandler: urlHandler,
            shortcutItemHandler: shortcutItemHandler,
            userActivityHandler: userActivityHandler,
            keyboardPresenter: keyboardPresenter,
            launchSourceService: launchSourceManager,
            idleReturnOutcome: outcome,
            drewNewTabPage: drewNewTabPage,
            idleReturnDelegate: idleReturnDelegate,
            pixelFiring: pixelKitMock
        )
    }

    @Test("Open URL when LaunchAction is .openURL")
    func openURL() {
        let url = URL(string: "https://example.com")!
        let action = LaunchAction.openURL(url)

        launchActionHandler.handleLaunchAction(action)

        #expect(urlHandler.handleURLCalled)
        #expect(urlHandler.lastHandledURL == url)
    }

    @Test("Do not open URL when shouldProcessDeepLink returns false")
    func doNotOpenURLWhenShouldProcessDeepLinkReturnsFalse() {
        let url = URL(string: "https://example.com")!
        let action = LaunchAction.openURL(url)

        urlHandler.shouldProcessDeepLinkResult = false

        launchActionHandler.handleLaunchAction(action)

        #expect(!urlHandler.handleURLCalled)
    }

    @Test("Handle shortcut item when LaunchAction is .handleShortcutItem")
    func handleShortcutItem() {
        let shortcutItem = UIApplicationShortcutItem(type: "TestType", localizedTitle: "Test")
        let action = LaunchAction.handleShortcutItem(shortcutItem)

        launchActionHandler.handleLaunchAction(action)

        #expect(shortcutItemHandler.handleShortcutItemCalled)
        #expect(shortcutItemHandler.lastHandledShortcutItem == shortcutItem)
    }

    @available(iOS 16, *)
    @Test("Handle user activity when LaunchAction is .handleUserActivity", .timeLimit(.minutes(1)))
    func handleUserActivity() {
        let userActivity = NSUserActivity(activityType: "BEBrowserDataExchangeImportActivity")
        let action = LaunchAction.handleUserActivity(userActivity)

        launchActionHandler.handleLaunchAction(action)

        #expect(userActivityHandler.handleUserActivityCalled)
        #expect(userActivityHandler.lastHandledUserActivity?.activityType == userActivity.activityType)
    }

    @available(iOS 16, *)
    @Test("A page handed off from another device opens in a tab and fires the pixel", .timeLimit(.minutes(1)))
    func handedOffPageOpens() {
        let url = URL(string: "https://example.com/article")!
        let userActivity = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)
        userActivity.webpageURL = url

        launchActionHandler.handleLaunchAction(.handleUserActivity(userActivity))

        #expect(urlHandler.lastHandledURL == url)
        #expect(!userActivityHandler.handleUserActivityCalled)
        #expect(pixelKitMock.actualFireCalls.map(\.pixel.name) == ["browsing-handoff_page-opened"])
        #expect(pixelKitMock.actualFireCalls.first?.frequency == .dailyAndCount)
    }

    @available(iOS 16, *)
    @Test("A handed-off page does not open or fire the pixel while deep links are held back", .timeLimit(.minutes(1)))
    func handedOffPageHeldBack() {
        let userActivity = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)
        userActivity.webpageURL = URL(string: "https://example.com")!
        urlHandler.shouldProcessDeepLinkResult = false

        launchActionHandler.handleLaunchAction(.handleUserActivity(userActivity))

        #expect(!urlHandler.handleURLCalled)
        #expect(pixelKitMock.actualFireCalls.isEmpty)
    }

    @available(iOS 16, *)
    @Test("A browsing activity without a web page goes to the user activity handler", .timeLimit(.minutes(1)))
    func handedOffActivityWithoutPage() {
        let userActivity = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)

        launchActionHandler.handleLaunchAction(.handleUserActivity(userActivity))

        #expect(!urlHandler.handleURLCalled)
        #expect(userActivityHandler.handleUserActivityCalled)
        #expect(pixelKitMock.actualFireCalls.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A standard launch passes the authentication state to the keyboard", .timeLimit(.minutes(1)), arguments: [false, true])
    func passesAuthenticationStateToKeyboard(hasCompletedAuthentication: Bool) {
        let action = LaunchAction(actionToHandle: nil,
                                  lastBackgroundDate: Date(),
                                  isFirstForeground: false,
                                  hasCompletedAuthentication: hasCompletedAuthentication)

        launchActionHandler.handleLaunchAction(action)

        #expect(keyboardPresenter.showKeyboardOnLaunchCalled)
        #expect(keyboardPresenter.hasCompletedAuthentication == hasCompletedAuthentication)
    }

    @available(iOS 16, *)
    @Test("Record ordinary return when a standard launch is not after idle", .timeLimit(.minutes(1)))
    func recordOrdinaryReturnWhenNotAfterIdle() {
        let handler = makeHandler(outcome: .ordinary(timeAwayMs: nil))

        handler.handleLaunchAction(.standardLaunch(lastBackgroundDate: Date(), isFirstForeground: false))

        #expect(idleReturnDelegate.recordOrdinaryReturnCalled)
    }

    @available(iOS 16, *)
    @Test("Do not record ordinary return when the return is after idle", .timeLimit(.minutes(1)))
    func noOrdinaryReturnWhenAfterIdle() {
        let handler = makeHandler(outcome: .afterIdle(treatment: .ntp, timeAwayMs: nil))

        handler.handleLaunchAction(.standardLaunch(lastBackgroundDate: Date(), isFirstForeground: false))

        #expect(!idleReturnDelegate.recordOrdinaryReturnCalled)
        #expect(idleReturnDelegate.showNewTabPageAfterIdleReturnCalled)
    }

    @Test(
        "Fire App Launched From external pixel when scheme is http or https",
        arguments: [
            "http://www.example.com",
            "https://www.example.com",
        ]
    )
    func fireAppLaunchedFromExternalPixelWhenSchemeIsHttpOrHttps(_ path: String) throws {
        // GIVEN
        let url = try #require(URL(string: path))
        let action = LaunchAction.openURL(url)
        #expect(pixelKitMock.actualFireCalls.count == 0)

        // WHEN
        launchActionHandler.handleLaunchAction(action)

        // THEN
        #expect(pixelKitMock.actualFireCalls.count == 1)
        #expect(pixelKitMock.actualFireCalls.first?.pixel.name == Pixel.Event.appLaunchFromExternalLink.name)
    }

    @Test(
        "Fire App Launched From external pixel when scheme is http or https",
        arguments: [
            "ddgQuickLink://http://www.example.com",
            "ddgQuickLink:/https://www.example.com",
        ]
    )
    func fireAppLaunchedFromExternalPixelWhenSchemeIsDDGQuickLink(_ path: String) throws {
        // GIVEN
        let url = try #require(URL(string: path))
        let action = LaunchAction.openURL(url)
        #expect(pixelKitMock.actualFireCalls.count == 0)

        // WHEN
        launchActionHandler.handleLaunchAction(action)

        // THEN
        #expect(pixelKitMock.actualFireCalls.count == 1)
        #expect(pixelKitMock.actualFireCalls.first?.pixel.name == Pixel.Event.appLaunchFromShareExtension.name)
    }

    // MARK: - LaunchSourceManager Integration Tests

    @Test("LaunchSourceManager is set to URL when handling openURL action")
    func launchSourceManagerSetToURLWhenHandlingOpenURL() {
        let url = URL(string: "https://example.com")!
        let action = LaunchAction.openURL(url)
        
        #expect(launchSourceManager.source == .standard)
        #expect(launchSourceManager.setSourceCallCount == 0)
        
        launchActionHandler.handleLaunchAction(action)
        
        #expect(launchSourceManager.source == .URL)
        #expect(launchSourceManager.lastSetSource == .URL)
        #expect(launchSourceManager.setSourceCallCount == 1)
    }
    
    @Test("LaunchSourceManager is set to shortcut when handling shortcut item action")
    func launchSourceManagerSetToShortcutWhenHandlingShortcutItem() {
        let shortcutItem = UIApplicationShortcutItem(type: "TestType", localizedTitle: "Test")
        let action = LaunchAction.handleShortcutItem(shortcutItem)
        
        #expect(launchSourceManager.source == .standard)
        #expect(launchSourceManager.setSourceCallCount == 0)
        
        launchActionHandler.handleLaunchAction(action)
        
        #expect(launchSourceManager.source == .shortcut)
        #expect(launchSourceManager.lastSetSource == .shortcut)
        #expect(launchSourceManager.setSourceCallCount == 1)
    }
    
    @Test("LaunchSourceManager is set to standard when standard launch")
    func launchSourceManagerSetToStandardWhenShowingKeyboard() {
        let date = Date()
        let action = LaunchAction.standardLaunch(lastBackgroundDate: date, isFirstForeground: false)

        launchSourceManager.setSource(.URL)
        #expect(launchSourceManager.source == .URL)
        
        launchActionHandler.handleLaunchAction(action)
        
        #expect(launchSourceManager.source == .standard)
        #expect(launchSourceManager.lastSetSource == .standard)
        #expect(launchSourceManager.setSourceCallCount == 2)
    }
    
    @Test("LaunchSourceManager source is set before URL processing when shouldProcessDeepLink is false")
    func launchSourceManagerSourceSetBeforeURLProcessingWhenShouldProcessDeepLinkIsFalse() {
        let url = URL(string: "https://example.com")!
        let action = LaunchAction.openURL(url)
        
        urlHandler.shouldProcessDeepLinkResult = false
        
        launchActionHandler.handleLaunchAction(action)
        
        #expect(launchSourceManager.source == .URL)
        #expect(launchSourceManager.lastSetSource == .URL)
        #expect(launchSourceManager.setSourceCallCount == 1)
        #expect(!urlHandler.handleURLCalled)
    }
    
    @Test("LaunchSourceManager maintains source across multiple actions")
    func launchSourceManagerMaintainsSourceAcrossMultipleActions() {

        #expect(launchSourceManager.source == .standard)
        
        let urlAction = LaunchAction.openURL(URL(string: "https://example.com")!)
        launchActionHandler.handleLaunchAction(urlAction)
        #expect(launchSourceManager.source == .URL)
        #expect(launchSourceManager.setSourceCallCount == 1)
        
        let shortcutAction = LaunchAction.handleShortcutItem(UIApplicationShortcutItem(type: "TestType", localizedTitle: "Test"))
        launchActionHandler.handleLaunchAction(shortcutAction)
        #expect(launchSourceManager.source == .shortcut)
        #expect(launchSourceManager.setSourceCallCount == 2)
        
        let keyboardAction = LaunchAction.standardLaunch(lastBackgroundDate: Date(), isFirstForeground: false)
        launchActionHandler.handleLaunchAction(keyboardAction)
        #expect(launchSourceManager.source == .standard)
        #expect(launchSourceManager.setSourceCallCount == 3)
    }
    
    @Test("LaunchSourceManager integration with all LaunchAction types")
    func launchSourceManagerIntegrationWithAllLaunchActionTypes() {

        let testCases: [(LaunchAction, LaunchSource)] = [
            (.openURL(URL(string: "https://example.com")!), .URL),
            (.handleShortcutItem(UIApplicationShortcutItem(type: "TestType", localizedTitle: "Test")), .shortcut),
            (.standardLaunch(lastBackgroundDate: Date(), isFirstForeground: false), .standard)
        ]
        
        for (index, (action, expectedSource)) in testCases.enumerated() {
            launchActionHandler.handleLaunchAction(action)

            #expect(launchSourceManager.source == expectedSource, "Failed at index \(index) for action \(action)")
            #expect(launchSourceManager.lastSetSource == expectedSource, "Failed at index \(index) for action \(action)")
            #expect(launchSourceManager.setSourceCallCount == index + 1, "Failed at index \(index) for action \(action)")
        }
    }

    // MARK: - Idle return

    @available(iOS 16, macOS 13, *)
    @Test("A suppressed idle New Tab Page result does not request keyboard focus", .timeLimit(.minutes(1)))
    func whenIdleReturnNTPTreatmentIsSuppressedThenKeyboardIsNotRequested() {
        let date = Date()
        let handler = makeHandler(outcome: .afterIdle(treatment: .ntp, timeAwayMs: nil))
        idleReturnDelegate.showNewTabPageAfterIdleReturnResult = .suppressed
        idleReturnDelegate.showNewTabPageAfterIdleReturnCalled = false
        keyboardPresenter.showKeyboardOnLaunchCalled = false

        handler.handleLaunchAction(.standardLaunch(lastBackgroundDate: date, isFirstForeground: false))

        #expect(idleReturnDelegate.showNewTabPageAfterIdleReturnCalled)
        #expect(!idleReturnDelegate.markLastUsedTabAsResumedAfterIdleCalled)
        #expect(!keyboardPresenter.showKeyboardOnLaunchCalled)
        #expect(keyboardPresenter.showKeyboardOnNewTabPageCreatedCallCount == 0)
        #expect(keyboardPresenter.appOpenKeyboardDeclinedCallCount == 1)
        #expect(idleReturnDelegate.lastIsFirstForeground == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test(
        "When idle return keeps the current NTP then keyboard focus waits for preparation",
        .timeLimit(.minutes(1)),
        arguments: [false, true]
    )
    func whenIdleReturnKeepsCurrentNTPThenKeyboardIsCalled(isFirstForeground: Bool) throws {
        let date = Date()
        let handler = makeHandler(outcome: .afterIdle(treatment: .ntp, timeAwayMs: nil))
        idleReturnDelegate.completesNewTabPageImmediately = false

        handler.handleLaunchAction(.standardLaunch(lastBackgroundDate: date,
                                                   isFirstForeground: isFirstForeground,
                                                   hasCompletedAuthentication: false))

        #expect(idleReturnDelegate.showNewTabPageAfterIdleReturnCalled)
        #expect(idleReturnDelegate.lastIsFirstForeground == isFirstForeground)
        #expect(!idleReturnDelegate.markLastUsedTabAsResumedAfterIdleCalled)
        #expect(!keyboardPresenter.showKeyboardOnLaunchCalled)
        #expect(keyboardPresenter.showKeyboardOnNewTabPageCreatedCallCount == 0)

        let completion = try #require(idleReturnDelegate.newTabPageCompletion)
        completion(.keptCurrent)

        #expect(keyboardPresenter.showKeyboardOnLaunchCalled)
        #expect(keyboardPresenter.lastBackgroundDate == (isFirstForeground ? nil : date))
        #expect(!keyboardPresenter.hasCompletedAuthentication)
        #expect(!keyboardPresenter.isAfterIdleReturn)
        #expect(keyboardPresenter.showKeyboardOnNewTabPageCreatedCallCount == 0)
        #expect(keyboardPresenter.appOpenKeyboardDeclinedCallCount == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("An inactivity-created New Tab Page requests focus only after creation, including short returns", .timeLimit(.minutes(1)))
    func createdNewTabPageWaitsForCompletion() throws {
        let handler = makeHandler(outcome: .afterIdle(treatment: .ntp, timeAwayMs: nil))
        idleReturnDelegate.completesNewTabPageImmediately = false

        handler.handleLaunchAction(.standardLaunch(lastBackgroundDate: Date().addingTimeInterval(-5), isFirstForeground: false))

        #expect(idleReturnDelegate.showNewTabPageAfterIdleReturnCalled)
        #expect(!keyboardPresenter.showKeyboardOnLaunchCalled)
        #expect(keyboardPresenter.showKeyboardOnNewTabPageCreatedCallCount == 0)

        let completion = try #require(idleReturnDelegate.newTabPageCompletion)
        completion(.openedNewTab)

        #expect(!keyboardPresenter.showKeyboardOnLaunchCalled)
        #expect(keyboardPresenter.showKeyboardOnNewTabPageCreatedCallCount == 1)
        #expect(keyboardPresenter.appOpenKeyboardDeclinedCallCount == 0)
    }

    @available(iOS 16, *)
    @Test("The time away reported to the delegate comes from the outcome decided on foreground",
          .timeLimit(.minutes(1)),
          arguments: [IdleReturnOutcome.afterIdle(treatment: .ntp, timeAwayMs: 42_000),
                      .afterIdle(treatment: .lut, timeAwayMs: 42_000),
                      .ordinary(timeAwayMs: 42_000)])
    func timeAwayComesFromTheForegroundOutcome(outcome: IdleReturnOutcome) {
        let handler = makeHandler(outcome: outcome)

        handler.handleLaunchAction(.standardLaunch(lastBackgroundDate: Date(), isFirstForeground: false, hasCompletedAuthentication: true))

        #expect(idleReturnDelegate.lastTimeAwayMs == 42_000)
    }

    @available(iOS 16, *)
    @Test(
        "When idle return with LUT treatment then markLastUsedTabAsResumedAfterIdle is called and keyboard shows",
        .timeLimit(.minutes(1))
    )
    func whenIdleReturnLUTTreatmentThenLUTHandlerIsCalled() {
        let date = Date()
        let handler = makeHandler(outcome: .afterIdle(treatment: .lut, timeAwayMs: nil))
        idleReturnDelegate.markLastUsedTabAsResumedAfterIdleCalled = false
        idleReturnDelegate.showNewTabPageAfterIdleReturnCalled = false
        keyboardPresenter.showKeyboardOnLaunchCalled = false

        handler.handleLaunchAction(.standardLaunch(lastBackgroundDate: date, isFirstForeground: false))

        #expect(idleReturnDelegate.markLastUsedTabAsResumedAfterIdleCalled)
        #expect(!idleReturnDelegate.showNewTabPageAfterIdleReturnCalled)
        #expect(keyboardPresenter.showKeyboardOnLaunchCalled)
        #expect(keyboardPresenter.lastBackgroundDate == date)
        #expect(keyboardPresenter.isAfterIdleReturn)
        #expect(keyboardPresenter.appOpenKeyboardDeclinedCallCount == 0)
    }

    @available(iOS 16, *)
    @Test(
        "When no idle return then showKeyboardOnLaunch is called and neither delegate is called",
        .timeLimit(.minutes(1))
    )
    func whenNoIdleReturnThenKeyboardIsCalled() {
        let date = Date()
        let handler = makeHandler(outcome: .ordinary(timeAwayMs: nil))
        idleReturnDelegate.showNewTabPageAfterIdleReturnCalled = false
        idleReturnDelegate.markLastUsedTabAsResumedAfterIdleCalled = false
        keyboardPresenter.showKeyboardOnLaunchCalled = false

        handler.handleLaunchAction(.standardLaunch(lastBackgroundDate: date, isFirstForeground: false))

        #expect(!idleReturnDelegate.showNewTabPageAfterIdleReturnCalled)
        #expect(!idleReturnDelegate.markLastUsedTabAsResumedAfterIdleCalled)
        #expect(keyboardPresenter.showKeyboardOnLaunchCalled)
        #expect(keyboardPresenter.lastBackgroundDate == date)
        #expect(!keyboardPresenter.isAfterIdleReturn)
        #expect(keyboardPresenter.appOpenKeyboardDeclinedCallCount == 0)
    }

    @available(iOS 16, *)
    @Test("When isFirstForeground is true then keyboard presenter receives nil so keyboard shows on cold start", .timeLimit(.minutes(1)))
    func whenFirstForegroundThenKeyboardReceivesNil() {
        let date = Date()
        let handler = makeHandler(outcome: .ordinary(timeAwayMs: nil))
        keyboardPresenter.showKeyboardOnLaunchCalled = false

        handler.handleLaunchAction(.standardLaunch(lastBackgroundDate: date, isFirstForeground: true))

        #expect(keyboardPresenter.showKeyboardOnLaunchCalled)
        #expect(keyboardPresenter.lastBackgroundDate == nil)
    }

    @available(iOS 16, *)
    @Test("A New Tab Page drawn at launch records its arrival, even when the return now evaluates as ordinary", .timeLimit(.minutes(1)))
    func drawnNewTabPageRecordsItsArrival() {
        let handler = makeHandler(outcome: .ordinary(timeAwayMs: 42_000), drewNewTabPage: true)

        handler.handleLaunchAction(.standardLaunch(lastBackgroundDate: Date(), isFirstForeground: true))

        #expect(idleReturnDelegate.recordNewTabPageDrawnAtLaunchCalled)
        #expect(!idleReturnDelegate.showNewTabPageAfterIdleReturnCalled)
        #expect(!idleReturnDelegate.recordOrdinaryReturnCalled)
        #expect(!idleReturnDelegate.releaseHeldNewTabPageCalled)
        #expect(idleReturnDelegate.lastTimeAwayMs == 42_000)
    }

    @available(iOS 16, *)
    @Test("The keyboard follows a drawn New Tab Page like one opened after idle", .timeLimit(.minutes(1)))
    func drawnNewTabPageRaisesTheKeyboard() {
        let handler = makeHandler(drewNewTabPage: true)

        handler.handleLaunchAction(.standardLaunch(lastBackgroundDate: Date(), isFirstForeground: true))

        #expect(keyboardPresenter.showKeyboardOnNewTabPageCreatedCallCount == 1)
        #expect(!keyboardPresenter.showKeyboardOnLaunchCalled)
    }

    @available(iOS 16, *)
    @Test("A drawn New Tab Page is recorded once, then returns are evaluated again", .timeLimit(.minutes(1)))
    func drawnNewTabPageIsRecordedOnce() {
        let handler = makeHandler(outcome: .ordinary(timeAwayMs: nil), drewNewTabPage: true)
        handler.handleLaunchAction(.standardLaunch(lastBackgroundDate: Date(), isFirstForeground: true))
        idleReturnDelegate.recordNewTabPageDrawnAtLaunchCalled = false

        handler.handleLaunchAction(.standardLaunch(lastBackgroundDate: Date(), isFirstForeground: false))

        #expect(!idleReturnDelegate.recordNewTabPageDrawnAtLaunchCalled)
        #expect(idleReturnDelegate.recordOrdinaryReturnCalled)
    }

    @available(iOS 16, *)
    @Test("A launch action handled first releases the drawn New Tab Page as ordinary, without the keyboard", .timeLimit(.minutes(1)),
          arguments: ["url", "shortcut", "activity"])
    func launchActionReleasesTheDrawnNewTabPage(kind: String) {
        let action: LaunchAction = switch kind {
        case "url": .openURL(URL(string: "https://example.com")!)
        case "shortcut": .handleShortcutItem(UIApplicationShortcutItem(type: "test", localizedTitle: "Test"))
        default: .handleUserActivity(NSUserActivity(activityType: "test"))
        }
        let handler = makeHandler(outcome: .ordinary(timeAwayMs: 42_000), drewNewTabPage: true)

        handler.handleLaunchAction(action)

        #expect(idleReturnDelegate.releaseHeldNewTabPageCalled)
        #expect(!idleReturnDelegate.recordNewTabPageDrawnAtLaunchCalled)
        #expect(keyboardPresenter.showKeyboardOnNewTabPageCreatedCallCount == 0)
        #expect(keyboardPresenter.appOpenKeyboardDeclinedCallCount == 1)
    }

    @available(iOS 16, *)
    @Test("A launch action handled first leaves no drawn New Tab Page for a later return", .timeLimit(.minutes(1)))
    func launchActionTakesTheDrawnNewTabPage() {
        let handler = makeHandler(outcome: .ordinary(timeAwayMs: nil), drewNewTabPage: true)
        handler.handleLaunchAction(.openURL(URL(string: "https://example.com")!))
        idleReturnDelegate.recordNewTabPageDrawnAtLaunchCalled = false

        handler.handleLaunchAction(.standardLaunch(lastBackgroundDate: Date(), isFirstForeground: false))

        #expect(!idleReturnDelegate.recordNewTabPageDrawnAtLaunchCalled)
        #expect(idleReturnDelegate.recordOrdinaryReturnCalled)
    }

    @available(iOS 16, *)
    @Test("A launch action records and releases nothing when the launch didn't draw the New Tab Page", .timeLimit(.minutes(1)))
    func launchActionWithoutDrawnNewTabPageRecordsNothing() {
        launchActionHandler.handleLaunchAction(.openURL(URL(string: "https://example.com")!))

        #expect(!idleReturnDelegate.recordNewTabPageDrawnAtLaunchCalled)
        #expect(!idleReturnDelegate.releaseHeldNewTabPageCalled)
    }

}

@MainActor
struct IdleReturnForegroundScreenTests {

    @available(iOS 16, macOS 13, *)
    @Test("A screen or page opened during the launch wait counts as the user acting", .timeLimit(.minutes(1)))
    func userActedDuringLaunchWait() {
        let screenLeftOpen = UIViewController()
        let onNewTabPage = IdleReturnForegroundScreen(presented: nil, wasOnNewTabPage: true, isProtectionEnabled: true)
        let withScreenLeftOpen = IdleReturnForegroundScreen(presented: screenLeftOpen, wasOnNewTabPage: false, isProtectionEnabled: true)

        #expect(!onNewTabPage.userActed(presented: nil, isOnNewTabPage: true))
        #expect(onNewTabPage.userActed(presented: UIViewController(), isOnNewTabPage: true))
        #expect(onNewTabPage.userActed(presented: nil, isOnNewTabPage: false))
        #expect(!withScreenLeftOpen.userActed(presented: screenLeftOpen, isOnNewTabPage: false))
        #expect(!withScreenLeftOpen.userActed(presented: nil, isOnNewTabPage: true))
        #expect(withScreenLeftOpen.userActed(presented: UIViewController(), isOnNewTabPage: false))
        withExtendedLifetime(screenLeftOpen) {}
    }

    @available(iOS 16, macOS 13, *)
    @Test("With the launch wait protection on, the screen left open is the one captured at foreground", .timeLimit(.minutes(1)))
    func screenLeftOpenWithProtectionOn() {
        let screenLeftOpen = UIViewController()
        let screen = IdleReturnForegroundScreen(presented: screenLeftOpen, wasOnNewTabPage: true, isProtectionEnabled: true)

        #expect(screen.screenLeftOpen(current: UIViewController()) === screenLeftOpen)
        withExtendedLifetime(screenLeftOpen) {}
    }

    @available(iOS 16, macOS 13, *)
    @Test("With the launch wait protection off, nothing counts as acting and the current screen is the one closed",
          .timeLimit(.minutes(1)))
    func protectionOff() {
        let screenLeftOpen = UIViewController()
        let openedDuringWait = UIViewController()
        let screen = IdleReturnForegroundScreen(presented: screenLeftOpen, wasOnNewTabPage: true, isProtectionEnabled: false)

        #expect(!screen.userActed(presented: openedDuringWait, isOnNewTabPage: false))
        #expect(screen.screenLeftOpen(current: openedDuringWait) === openedDuringWait)
        withExtendedLifetime(screenLeftOpen) {}
    }
}
