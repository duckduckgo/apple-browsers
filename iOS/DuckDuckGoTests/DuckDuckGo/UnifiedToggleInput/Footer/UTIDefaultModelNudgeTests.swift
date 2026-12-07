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
    private var isPad = false
    private var surface: UnifiedToggleInputPixelSurface = .duckAI
    private var defaultOrigin: AIChatNewChatSelection.Origin = .server
    private var selectedModelId: String? = defaultModel
    private var isNewChat = true
    private var settingsRoute: UTIDefaultModelNudgeSettingsRoute? = .boundPage

    private var openedSettings: [UTIDefaultModelNudgeSettingsRoute] = []
    private var source: UTIFooterDefaultModelNudgeSource!
    private var controller: UTIFooterController!

    init() {
        defaults = UserDefaults(suiteName: suiteName)!
        store = DuckAiDefaultModelNudgeStore(keyValueStore: defaults)
        source = UTIFooterDefaultModelNudgeSource(store: store, context: { [unowned self] in
            UTIDefaultModelNudgeContext(isFeatureOn: isFeatureOn,
                                        isFireMode: isFireMode,
                                        isPad: isPad,
                                        surface: surface,
                                        newChatDefault: AIChatNewChatSelection(modelId: Self.defaultModel,
                                                                               reasoningEffort: nil,
                                                                               origin: defaultOrigin),
                                        selectedModelId: selectedModelId,
                                        isNewChat: isNewChat,
                                        settingsRoute: settingsRoute)
        })
        controller = UTIFooterController(viewModel: nil, defaultModelNudge: source,
                                         createImagePixelFiring: MockCreateImagePixelFiring(), animator: { $0() })
        controller.onOpenDefaultModelSettings = { [unowned self] in openedSettings.append($0) }
    }

    deinit {
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    // MARK: - Helpers

    private var isNudgeShown: Bool {
        controller.currentMessages.contains { $0.id == .defaultModelNudge }
    }

    /// The footer reports what it put on screen, as the view does after each layout.
    private func reportVisible() {
        controller.footerVisibilityChanged(visible: controller.currentMessages.map(\.id))
    }

    private func pick(_ modelId: String) {
        let previous = selectedModelId
        selectedModelId = modelId
        controller.userSwitchedModel(from: previous, to: modelId)
        reportVisible()
    }

    /// As the coordinator does: the footer hears the prompt, and lays out, before the chat counts as started.
    private func send() {
        controller.recordPromptSubmitted()
        reportVisible()
        isNewChat = false
        controller.refreshDefaultModelNudge()
        reportVisible()
    }

    private func leaveChat() {
        controller.defaultModelNudgeLeftChat()
        reportVisible()
    }

    /// New Chat keeps the model already selected unless `modelId` says what it starts on.
    private func startNewChat(on modelId: String? = nil) {
        controller.defaultModelNudgeLeftChat()
        isNewChat = true
        if let modelId { selectedModelId = modelId }
        controller.refreshDefaultModelNudge()
        reportVisible()
    }

    /// A whole new chat started on `modelId` and sent.
    private func sendNewChat(on modelId: String) {
        startNewChat(on: modelId)
        send()
    }

    /// Chat 1 on the other model, then chat 2 picks it again, which brings the first nudge up.
    private func showFirstNudge() {
        sendNewChat(on: Self.otherModel)
        startNewChat()
        pick(Self.otherModel)
    }

    // MARK: - Streak

    @available(iOS 16, macOS 13, *)
    @Test("First nudge: picking the same non-default model in the second new chat", .timeLimit(.minutes(1)))
    func firstNudgeOnSecondChat() {
        startNewChat()
        pick(Self.otherModel)
        #expect(!isNudgeShown, "nothing sent on it yet")
        send()
        #expect(!isNudgeShown)

        startNewChat()
        #expect(isNudgeShown, "the new chat starts on the model the last one used")
        #expect(controller.currentMessage?.title == "You can change your default model for all new chats in Settings.")
        #expect(controller.currentMessage?.link?.text == "Settings")
        #expect(controller.currentMessage?.isDismissible == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("After a nudge, it comes back once two more new chats were sent on that model", .timeLimit(.minutes(1)))
    func recurringNudgeAfterTwoMoreChats() {
        showFirstNudge()
        #expect(isNudgeShown)
        controller.dismiss(.defaultModelNudge)

        sendNewChat(on: Self.otherModel)
        startNewChat()
        #expect(!isNudgeShown, "one chat since the nudge is not enough")
        pick(Self.otherModel)
        send()

        startNewChat()
        #expect(isNudgeShown)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Sending on another model starts the streak over", .timeLimit(.minutes(1)))
    func modelChangeRestartsStreak() {
        sendNewChat(on: Self.otherModel)
        sendNewChat(on: Self.thirdModel)

        startNewChat(on: Self.otherModel)
        #expect(!isNudgeShown)

        pick(Self.thirdModel)
        #expect(isNudgeShown)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Sending on the default model ends the streak", .timeLimit(.minutes(1)))
    func defaultModelEndsStreak() {
        sendNewChat(on: Self.otherModel)
        sendNewChat(on: Self.defaultModel)

        startNewChat()
        pick(Self.otherModel)

        #expect(!isNudgeShown)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Picks without sending don't count", .timeLimit(.minutes(1)))
    func picksWithoutSendDoNotCount() {
        pick(Self.otherModel)
        pick(Self.thirdModel)
        pick(Self.otherModel)
        startNewChat()
        pick(Self.otherModel)

        #expect(!isNudgeShown)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A chat that showed the nudge doesn't count toward the next one", .timeLimit(.minutes(1)))
    func nudgedChatDoesNotCount() {
        showFirstNudge()
        send()
        leaveChat()

        sendNewChat(on: Self.otherModel)
        startNewChat()

        #expect(!isNudgeShown, "only one counted chat since the nudge")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A due nudge kept off screen leaves the streak running", .timeLimit(.minutes(1)))
    func dueButNotDisplayedKeepsStreak() {
        sendNewChat(on: Self.otherModel)
        controller.setSuppressed(true)
        startNewChat()
        send()
        controller.setSuppressed(false)

        startNewChat()

        #expect(isNudgeShown)
    }

    // MARK: - In its chat

    @available(iOS 16, macOS 13, *)
    @Test("Stays in its chat after the send, and goes when the input leaves the chat", .timeLimit(.minutes(1)))
    func staysInItsChatUntilLeaving() {
        showFirstNudge()

        send()
        #expect(isNudgeShown)
        send()
        #expect(isNudgeShown)

        leaveChat()
        #expect(!isNudgeShown)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Does not follow the input to another tab or a new chat", .timeLimit(.minutes(1)))
    func doesNotFollowToAnotherChat() {
        showFirstNudge()

        leaveChat()
        isNewChat = true
        controller.refreshDefaultModelNudge()
        #expect(!isNudgeShown, "another tab on a new chat")

        startNewChat()
        #expect(!isNudgeShown)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Hides when the input leaves eligibility, such as losing its page", .timeLimit(.minutes(1)))
    func hidesWhenIneligible() {
        showFirstNudge()

        settingsRoute = nil
        controller.refreshDefaultModelNudge()

        #expect(!isNudgeShown)
    }

    // MARK: - Close and Settings

    @available(iOS 16, macOS 13, *)
    @Test("Closing hides it; closing a second nudge retires it", .timeLimit(.minutes(1)))
    func twoClosesRetire() {
        showFirstNudge()
        controller.dismiss(.defaultModelNudge)
        #expect(!isNudgeShown)
        #expect(openedSettings.isEmpty)

        sendNewChat(on: Self.otherModel)
        sendNewChat(on: Self.otherModel)
        startNewChat()
        #expect(isNudgeShown)
        controller.dismiss(.defaultModelNudge)

        for _ in 0..<3 { sendNewChat(on: Self.otherModel) }
        startNewChat()
        #expect(!isNudgeShown)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Settings hides it for good and asks to open settings once", .timeLimit(.minutes(1)))
    func settingsRetiresAndOpensOnce() {
        showFirstNudge()

        controller.openDefaultModelSettings()
        #expect(!isNudgeShown)
        #expect(openedSettings == [.boundPage])

        controller.openDefaultModelSettings()
        #expect(openedSettings == [.boundPage], "a hidden nudge has no link to tap")

        for _ in 0..<3 { sendNewChat(on: Self.otherModel) }
        startNewChat()
        #expect(!isNudgeShown)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A Settings tap that lands after the page went away neither retires it nor opens anything",
          .timeLimit(.minutes(1)))
    func settingsTapWithoutLivePageDoesNothing() {
        showFirstNudge()

        settingsRoute = nil
        controller.openDefaultModelSettings()
        #expect(openedSettings.isEmpty)

        settingsRoute = .boundPage
        controller.refreshDefaultModelNudge()
        #expect(isNudgeShown)
    }

    // MARK: - Contextual sheet

    /// The sheet before its first prompt: no page bound, so settings open in a new Duck.ai tab.
    private func useContextualSheet() {
        surface = .contextualChat
        settingsRoute = .newTab
    }

    @available(iOS 16, macOS 13, *)
    @Test("On the contextual sheet, chats sent count and the nudge shows in the next new chat", .timeLimit(.minutes(1)))
    func contextualSheetCountsAndShows() {
        useContextualSheet()

        startNewChat()
        pick(Self.otherModel)
        #expect(!isNudgeShown, "nothing sent on it yet")
        send()
        #expect(!isNudgeShown, "the chat just counted is no longer new")

        startNewChat()
        #expect(isNudgeShown)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Settings on the contextual sheet asks for a new tab once and retires the nudge", .timeLimit(.minutes(1)))
    func contextualSheetSettingsOpensNewTab() {
        useContextualSheet()
        showFirstNudge()

        controller.openDefaultModelSettings()
        #expect(!isNudgeShown)
        #expect(openedSettings == [.newTab])

        for _ in 0..<3 { sendNewChat(on: Self.otherModel) }
        startNewChat()
        #expect(!isNudgeShown)
    }

    // MARK: - Eligibility

    @available(iOS 16, macOS 13, *)
    @Test("Never counted or shown on the address bar, in Fire mode, on iPad, with nowhere to open settings, with a user default, or with the flag off",
          .timeLimit(.minutes(1)),
          arguments: ["addressBar", "fire", "iPad", "noSettingsRoute", "userDefault", "userDefaultUnavailable", "flagOff"])
    func ineligibleInputsNeitherCountNorShow(_ condition: String) {
        switch condition {
        case "addressBar": surface = .addressBar
        case "fire": isFireMode = true
        case "iPad": isPad = true
        case "noSettingsRoute": settingsRoute = nil
        case "userDefault": defaultOrigin = .user
        case "userDefaultUnavailable": defaultOrigin = .userDefaultUnavailable
        default: isFeatureOn = false
        }

        sendNewChat(on: Self.otherModel)
        sendNewChat(on: Self.otherModel)
        startNewChat()
        #expect(!isNudgeShown)

        surface = .duckAI
        isFireMode = false
        isPad = false
        settingsRoute = .boundPage
        defaultOrigin = .server
        isFeatureOn = true
        controller.refreshDefaultModelNudge()
        #expect(!isNudgeShown, "none of those chats counted")
    }

    @available(iOS 16, macOS 13, *)
    @Test("The required attachment privacy notice outranks it", .timeLimit(.minutes(1)))
    func attachmentPrivacyOutranks() {
        let items = [UTIFooterItem(id: .defaultModelNudge, message: UTIFooterMessageMapper().defaultModelNudgeMessage()),
                     UTIFooterItem(id: .attachmentPrivacy, message: UTIFooterMessageMapper().attachmentPrivacyMessage())]

        #expect(UTIFooterItem.visible(from: items, isEditing: false).map(\.id) == [.attachmentPrivacy])
    }
}
