//
//  ContextualDialogsManagerPathTests.swift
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

import Foundation
@_spi(Testing) import Persistence
@_spi(Testing) import Subscription
import Testing
@testable import DuckDuckGo_Privacy_Browser

/// How the manager starts a path chosen at the junction.
@MainActor
struct ContextualDialogsManagerPathTests {

    let stateStorage = MockContextualDialogStateStoring()
    let searchPathStorage = MockBlockedTrackerStoring()
    let store = InMemoryThrowingKeyValueStore()
    let uiLocker = CapturingUILocker()
    let manager: ContextualDialogsManager

    init() {
        manager = .withSearchPath(trackerMessageProvider: MockTrackerMessageProvider(),
                                  subscriptionManager: SubscriptionManagerMock.notUpsellEligible(),
                                  stateStorage: stateStorage,
                                  searchPathStorage: searchPathStorage,
                                  settings: store.throwingKeyedStoring(),
                                  uiLocker: uiLocker)
        manager.state = .notStarted
    }

    @available(iOS 16, macOS 13, *)
    @Test("Starting the search path saves it and skips Try a search", .timeLimit(.minutes(1)))
    func startSearchPath() async throws {
        manager.startPath(.search, query: "best pizza")

        #expect(try store.object(forKey: "contextual-onboarding_path-kind") as? String == "search")
        let newTab = await Tab(content: .newtab)
        #expect(manager.dialogTypeForTab(newTab) == .tryASite)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The search path never locks the UI", .timeLimit(.minutes(1)))
    func searchPathDoesNotLock() async {
        #expect(manager.uiLock == .unlocked)

        manager.startPath(.search, query: "best pizza")
        manager.state = .ongoing
        manager.fireButtonUsed()
        manager.state = .onboardingCompleted

        #expect(manager.uiLock == .unlocked)
        await lockUpdatesDelivered()
        #expect(uiLocker.calls.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The Duck.ai path locks all but Fire once, until Fire is used", .timeLimit(.minutes(1)))
    func duckAIPathLocksUntilFire() async {
        manager.startPath(.duckAI, query: "Plan a day in London")
        manager.state = .ongoing

        #expect(manager.uiLock == .locked(except: [.fire]))
        await lockUpdatesDelivered()
        #expect(uiLocker.calls == [.locked(except: [.fire])])

        manager.fireButtonUsed()

        #expect(manager.uiLock == .unlocked)
        await lockUpdatesDelivered()
        #expect(uiLocker.calls == [.locked(except: [.fire]), .unlocked])
    }

    @available(iOS 16, macOS 13, *)
    @Test("The Duck.ai path waits for its chat to be deleted until Fire is used", .timeLimit(.minutes(1)))
    func duckAIPathWaitsForChatDeletionUntilFire() {
        manager.startPath(.duckAI, query: "Plan a day in London")
        manager.state = .ongoing

        #expect(manager.isWaitingForDuckAIChatDeletion)

        manager.fireButtonUsed()

        #expect(!manager.isWaitingForDuckAIChatDeletion)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The search path doesn't wait for a chat to be deleted", .timeLimit(.minutes(1)))
    func searchPathDoesNotWaitForChatDeletion() {
        manager.startPath(.search, query: "best pizza")
        manager.state = .ongoing

        #expect(!manager.isWaitingForDuckAIChatDeletion)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Completing onboarding stops waiting for the chat to be deleted", .timeLimit(.minutes(1)))
    func completingOnboardingStopsWaitingForChatDeletion() {
        manager.startPath(.duckAI, query: "Plan a day in London")
        manager.state = .onboardingCompleted

        #expect(!manager.isWaitingForDuckAIChatDeletion)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Ending or restarting onboarding unlocks the UI", .timeLimit(.minutes(1)),
          arguments: [ContextualOnboardingState.onboardingCompleted, .notStarted])
    func endingOnboardingUnlocks(newState: ContextualOnboardingState) async {
        manager.startPath(.duckAI, query: "Plan a day in London")

        manager.state = newState

        #expect(manager.uiLock == .unlocked)
        await lockUpdatesDelivered()
        #expect(uiLocker.calls == [.locked(except: [.fire]), .unlocked])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Fire used before the Duck.ai path starts doesn't unlock it", .timeLimit(.minutes(1)))
    func fireBeforeDuckAIPathStillLocks() async {
        manager.fireButtonUsed()

        manager.startPath(.duckAI, query: "Plan a day in London")

        #expect(manager.uiLock == .locked(except: [.fire]))
        await lockUpdatesDelivered()
        #expect(uiLocker.calls == [.locked(except: [.fire])])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A relaunch during the Duck.ai path locks the UI again", .timeLimit(.minutes(1)))
    func relaunchRelocks() async {
        manager.startPath(.duckAI, query: "Plan a day in London")
        manager.state = .ongoing

        let relaunchLocker = CapturingUILocker()
        _ = relaunchedManager(uiLocker: relaunchLocker)
        await lockUpdatesDelivered()

        #expect(relaunchLocker.calls == [.locked(except: [.fire])])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A relaunch after Fire, or on the search path, sends no lock", .timeLimit(.minutes(1)),
          arguments: [true, false])
    func relaunchWithoutLock(duckAIPathAfterFire: Bool) async {
        if duckAIPathAfterFire {
            manager.startPath(.duckAI, query: "Plan a day in London")
            manager.state = .ongoing
            manager.fireButtonUsed()
        } else {
            manager.startPath(.search, query: "best pizza")
            manager.state = .ongoing
        }

        let relaunchLocker = CapturingUILocker()
        _ = relaunchedManager(uiLocker: relaunchLocker)
        await lockUpdatesDelivered()

        #expect(relaunchLocker.calls.isEmpty)
    }

    /// The manager sends locks on the main queue; this waits until the ones already sent arrive.
    private func lockUpdatesDelivered() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    private func relaunchedManager(uiLocker: CapturingUILocker) -> ContextualDialogsManager {
        .withSearchPath(trackerMessageProvider: MockTrackerMessageProvider(),
                        subscriptionManager: SubscriptionManagerMock.notUpsellEligible(),
                        stateStorage: stateStorage,
                        searchPathStorage: searchPathStorage,
                        settings: store.throwingKeyedStoring(),
                        uiLocker: uiLocker)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Starting the Duck.ai path saves it and asks for no search dialogs", .timeLimit(.minutes(1)))
    func startDuckAIPath() async throws {
        manager.startPath(.duckAI, query: "Plan a day in London")

        #expect(try store.object(forKey: "contextual-onboarding_path-kind") as? String == "duckAI")
        let newTab = await Tab(content: .newtab)
        #expect(manager.dialogTypeForTab(newTab) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Restarting onboarding forgets the chosen path", .timeLimit(.minutes(1)))
    func restartClearsThePath() throws {
        manager.startPath(.search, query: "best pizza")
        manager.state = .ongoing

        manager.state = .notStarted

        #expect(try store.object(forKey: "contextual-onboarding_path-kind") == nil)
        #expect(stateStorage.contextualDialogsSeen.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Restarting onboarding clears the state the path saves itself", .timeLimit(.minutes(1)))
    func restartResetsThePath() {
        manager.startPath(.search, query: "best pizza")
        searchPathStorage.blockedTrackerSeen = true

        manager.state = .notStarted

        #expect(!searchPathStorage.blockedTrackerSeen)
    }

    // MARK: - Duck.ai prompt

    private var savedPrompt: String? {
        get throws { try store.object(forKey: "contextual-onboarding_duck-ai-prompt") as? String }
    }

    private var savedModelID: String? {
        get throws { try store.object(forKey: "contextual-onboarding_duck-ai-model") as? String }
    }

    @available(iOS 16, macOS 13, *)
    @Test("Only the Duck.ai path saves the prompt", .timeLimit(.minutes(1)))
    func onlyDuckAIPathSavesThePrompt() throws {
        manager.startPath(.search, query: "best pizza")
        #expect(try savedPrompt == nil)

        manager.startPath(.duckAI, query: "Plan a day in London")
        #expect(try savedPrompt == "Plan a day in London")
    }

    @available(iOS 16, macOS 13, *)
    @Test("The Duck.ai path saves the picked model with the prompt", .timeLimit(.minutes(1)))
    func duckAIPathSavesTheModel() throws {
        manager.startPath(.duckAI, query: "Plan a day in London", modelID: "claude-sonnet")
        #expect(try savedModelID == "claude-sonnet")
        #expect(manager.duckAIModelID == "claude-sonnet")

        manager.startPath(.duckAI, query: "Plan a day in London")
        #expect(try savedModelID == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Fire clears the saved prompt", .timeLimit(.minutes(1)))
    func fireClearsThePrompt() throws {
        manager.startPath(.duckAI, query: "Plan a day in London", modelID: "claude-sonnet")

        manager.fireButtonUsed()

        #expect(try savedPrompt == nil)
        #expect(try savedModelID == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Completing onboarding clears the saved prompt", .timeLimit(.minutes(1)))
    func completionClearsThePrompt() throws {
        manager.startPath(.duckAI, query: "Plan a day in London", modelID: "claude-sonnet")

        manager.turnOffFeature()

        #expect(try savedPrompt == nil)
        #expect(try savedModelID == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Restarting onboarding clears the saved prompt", .timeLimit(.minutes(1)))
    func restartClearsThePrompt() throws {
        manager.startPath(.duckAI, query: "Plan a day in London", modelID: "claude-sonnet")

        manager.state = .notStarted

        #expect(try savedPrompt == nil)
        #expect(try savedModelID == nil)
    }

    // MARK: - Reopened Duck.ai chat

    @available(iOS 16, macOS 13, *)
    @Test("A restarted Duck.ai chat shows That's Duck.ai again instead of the ending", .timeLimit(.minutes(1)))
    func restartedChatShowsThatsDuckAIAgain() async throws {
        manager.startPath(.duckAI, query: "Plan a day in London")
        let duckAITab = await Tab(content: .aiChat(try #require(URL(string: "https://duck.ai/chat"))))
        #expect(manager.dialogTypeForTab(duckAITab) == .thatsDuckAI)

        manager.restartDuckAIChat()

        let reopenedTab = await Tab(content: .aiChat(try #require(URL(string: "https://duck.ai/chat"))))
        #expect(manager.dialogTypeForTab(reopenedTab) == .thatsDuckAI)
        #expect(manager.uiLock == .locked(except: [.fire]))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Falling back from Duck.ai starts the search path at Try a search, unlocked", .timeLimit(.minutes(1)))
    func fallBackStartsTheSearchPath() async throws {
        manager.startPath(.duckAI, query: "Plan a day in London", modelID: "claude-sonnet")

        manager.fallBackToSearchPath()

        #expect(try store.object(forKey: "contextual-onboarding_path-kind") as? String == "search")
        #expect(try savedPrompt == nil)
        #expect(try savedModelID == nil)
        #expect(!manager.isWaitingForDuckAIChatDeletion)
        #expect(manager.uiLock == .unlocked)
        let newTab = await Tab(content: .newtab)
        #expect(manager.dialogTypeForTab(newTab) == .tryASearch)
    }
}

final class CapturingUILocker: ContextualOnboardingUILocking {
    private(set) var calls: [UserInteractionLock] = []

    func setUILock(_ lock: UserInteractionLock) {
        calls.append(lock)
    }
}
