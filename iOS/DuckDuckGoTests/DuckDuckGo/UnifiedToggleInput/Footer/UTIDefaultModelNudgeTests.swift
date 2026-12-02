//
//  UTIDefaultModelNudgeTests.swift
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
import Foundation
import Testing
@testable import DuckDuckGo

@MainActor
@Suite("Default model nudge in the input footer")
final class UTIDefaultModelNudgeTests {

    private static let defaultModel = "gpt-4o-mini"
    private static let otherModel = "claude-haiku-4-5"
    private static let thirdModel = "llama-4-scout"

    private let suiteName = "UTIDefaultModelNudgeTests.\(UUID().uuidString)"
    private let defaults: UserDefaults
    private let store: DuckAiDefaultModelNudgeStore

    private var isFeatureOn = true
    private var isFireMode = false
    private var surface: UnifiedToggleInputPixelSurface = .duckAI
    private var defaultOrigin: AIChatNewChatSelection.Origin = .server
    private var selectedModelId: String? = defaultModel
    private var isNewChat = true
    private var hasLivePage = true

    private var scheduled: [DispatchWorkItem] = []
    private var openedSettings = 0
    private var source: UTIFooterDefaultModelNudgeSource!
    private var controller: UTIFooterController!

    init() {
        defaults = UserDefaults(suiteName: suiteName)!
        store = DuckAiDefaultModelNudgeStore(keyValueStore: defaults)
        source = UTIFooterDefaultModelNudgeSource(store: store, context: { [unowned self] in
            UTIDefaultModelNudgeContext(isFeatureOn: isFeatureOn,
                                        isFireMode: isFireMode,
                                        surface: surface,
                                        newChatDefault: AIChatNewChatSelection(modelId: Self.defaultModel,
                                                                               reasoningEffort: nil,
                                                                               origin: defaultOrigin),
                                        selectedModelId: selectedModelId,
                                        isNewChat: isNewChat,
                                        hasLivePage: hasLivePage)
        }, schedule: { [unowned self] _, work in scheduled.append(work) })
        controller = UTIFooterController(viewModel: nil, defaultModelNudge: source,
                                         createImagePixelFiring: MockCreateImagePixelFiring(), animator: { $0() })
        controller.onOpenDefaultModelSettings = { [unowned self] in openedSettings += 1 }
    }

    deinit {
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    // MARK: - Helpers

    private var isNudgeShown: Bool {
        controller.currentMessages.contains { $0.id == .defaultModelNudge }
    }

    private func pick(_ modelId: String) {
        let previous = selectedModelId
        selectedModelId = modelId
        controller.userSwitchedModel(from: previous, to: modelId)
        reportVisible()
    }

    private func reportVisible() {
        controller.footerVisibilityChanged(visible: controller.currentMessages.map(\.id))
    }

    /// Runs the "seen for a second" timer, as the main queue would.
    private func elapseSeenDelay() {
        let pending = scheduled
        scheduled = []
        pending.filter { !$0.isCancelled }.forEach { $0.perform() }
    }

    private func submitPrompt() {
        controller.recordPromptSubmitted()
        isNewChat = false
        controller.refreshDefaultModelNudge()
    }

    private func startNewChat(on modelId: String) {
        selectedModelId = modelId
        isNewChat = true
        controller.refreshDefaultModelNudge()
        reportVisible()
    }

    // MARK: - Counting

    @available(iOS 16, macOS 13, *)
    @Test("Shows on the second pick of a non-default model, not the first", .timeLimit(.minutes(1)))
    func showsOnSecondNonDefaultPick() {
        pick(Self.otherModel)
        #expect(!isNudgeShown)

        pick(Self.thirdModel)
        #expect(isNudgeShown)
        #expect(controller.currentMessage?.title == "You can change your default model for all new chats in Settings.")
        #expect(controller.currentMessage?.link?.text == "Settings")
        #expect(controller.currentMessage?.isDismissible == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Picking the default model does not count", .timeLimit(.minutes(1)))
    func defaultPicksDoNotCount() {
        pick(Self.otherModel)
        pick(Self.defaultModel)
        pick(Self.defaultModel)

        #expect(store.state.nonDefaultPicks == 1)
        #expect(!isNudgeShown)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Never counted or shown on the address bar, in Fire mode, with a user default, or with the flag off",
          .timeLimit(.minutes(1)),
          arguments: ["addressBar", "fire", "userDefault", "userDefaultUnavailable", "flagOff"])
    func ineligibleInputsNeitherCountNorShow(_ condition: String) {
        switch condition {
        case "addressBar": surface = .addressBar
        case "fire": isFireMode = true
        case "userDefault": defaultOrigin = .user
        case "userDefaultUnavailable": defaultOrigin = .userDefaultUnavailable
        default: isFeatureOn = false
        }

        pick(Self.otherModel)
        pick(Self.thirdModel)

        #expect(store.state.nonDefaultPicks == 0)
        #expect(!isNudgeShown)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Shows on the contextual sheet too", .timeLimit(.minutes(1)))
    func showsOnContextualSheet() {
        surface = .contextualChat
        pick(Self.otherModel)
        pick(Self.thirdModel)

        #expect(isNudgeShown)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A due nudge hides once the input leaves eligibility, such as on the address bar", .timeLimit(.minutes(1)))
    func dueNudgeHidesWhenIneligible() {
        pick(Self.otherModel)
        pick(Self.thirdModel)
        #expect(isNudgeShown)

        surface = .addressBar
        controller.refreshDefaultModelNudge()

        #expect(!isNudgeShown)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Without a Duck.ai page to open settings in, picks neither count nor show it", .timeLimit(.minutes(1)))
    func noLivePageNeitherCountsNorShows() {
        surface = .contextualChat
        hasLivePage = false

        pick(Self.otherModel)
        pick(Self.thirdModel)

        #expect(store.state.nonDefaultPicks == 0)
        #expect(!isNudgeShown)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A due nudge hides while the page is gone and shows again once one binds", .timeLimit(.minutes(1)))
    func dueNudgeFollowsLivePage() {
        pick(Self.otherModel)
        pick(Self.thirdModel)
        #expect(isNudgeShown)

        hasLivePage = false
        controller.refreshDefaultModelNudge()
        reportVisible()
        #expect(!isNudgeShown)
        elapseSeenDelay()
        #expect(!store.state.shown)

        hasLivePage = true
        controller.refreshDefaultModelNudge()
        #expect(isNudgeShown)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A Settings tap that lands after the page went away neither retires it nor opens anything",
          .timeLimit(.minutes(1)))
    func settingsTapWithoutLivePageDoesNothing() {
        pick(Self.otherModel)
        pick(Self.thirdModel)

        hasLivePage = false
        controller.openDefaultModelSettings()

        #expect(!store.state.shown)
        #expect(openedSettings == 0)
    }

    // MARK: - Seen, submit, retire

    @available(iOS 16, macOS 13, *)
    @Test("Marked shown only after it stays visible for the seen delay", .timeLimit(.minutes(1)))
    func markedShownAfterSeenDelay() {
        pick(Self.otherModel)
        pick(Self.thirdModel)
        #expect(!store.state.shown)

        elapseSeenDelay()

        #expect(store.state.shown)
        #expect(isNudgeShown, "stays up for the rest of this prompt")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Gone for good after the next prompt once it has been seen", .timeLimit(.minutes(1)))
    func goneAfterSubmitOnceSeen() {
        pick(Self.otherModel)
        pick(Self.thirdModel)
        elapseSeenDelay()

        submitPrompt()
        #expect(!isNudgeShown)

        startNewChat(on: Self.otherModel)
        pick(Self.thirdModel)
        #expect(!isNudgeShown)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Once seen, it stays in its chat but does not follow the input to another chat",
          .timeLimit(.minutes(1)))
    func seenNudgeStaysInItsChat() {
        pick(Self.otherModel)
        pick(Self.thirdModel)
        elapseSeenDelay()
        #expect(isNudgeShown)

        controller.defaultModelNudgeLeftChat()
        startNewChat(on: Self.otherModel)

        #expect(!isNudgeShown)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A flash shorter than the seen delay does not use it up", .timeLimit(.minutes(1)))
    func flashDoesNotCountAsShown() {
        pick(Self.otherModel)
        pick(Self.thirdModel)

        submitPrompt()
        elapseSeenDelay()
        #expect(!store.state.shown)
        #expect(!isNudgeShown)

        startNewChat(on: Self.otherModel)
        #expect(isNudgeShown)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Closing it marks it shown and hides it", .timeLimit(.minutes(1)))
    func closeRetires() {
        pick(Self.otherModel)
        pick(Self.thirdModel)

        controller.dismiss(.defaultModelNudge)

        #expect(store.state.shown)
        #expect(!isNudgeShown)
        #expect(openedSettings == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The Settings link marks it shown, hides it and asks to open settings once", .timeLimit(.minutes(1)))
    func settingsLinkRetiresAndOpens() {
        pick(Self.otherModel)
        pick(Self.thirdModel)

        controller.openDefaultModelSettings()

        #expect(store.state.shown)
        #expect(!isNudgeShown)
        #expect(openedSettings == 1)

        controller.openDefaultModelSettings()
        #expect(openedSettings == 1, "a hidden nudge has no link to tap")
    }

    @available(iOS 16, macOS 13, *)
    @Test("The required attachment privacy notice outranks it", .timeLimit(.minutes(1)))
    func attachmentPrivacyOutranks() {
        let items = [UTIFooterItem(id: .defaultModelNudge, message: UTIFooterMessageMapper().defaultModelNudgeMessage()),
                     UTIFooterItem(id: .attachmentPrivacy, message: UTIFooterMessageMapper().attachmentPrivacyMessage())]

        #expect(UTIFooterItem.visible(from: items, isEditing: false).map(\.id) == [.attachmentPrivacy])
    }
}
