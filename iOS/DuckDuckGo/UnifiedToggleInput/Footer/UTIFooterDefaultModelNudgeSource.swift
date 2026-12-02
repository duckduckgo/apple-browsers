//
//  UTIFooterDefaultModelNudgeSource.swift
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

/// The input's state as the default model nudge sees it, read fresh on every refresh.
struct UTIDefaultModelNudgeContext: Equatable {
    let isFeatureOn: Bool
    let isFireMode: Bool
    let surface: UnifiedToggleInputPixelSurface
    /// What new chats start on; `nil` while new chats don't start on a default.
    let newChatDefault: AIChatNewChatSelection?
    let selectedModelId: String?
    /// No prompt sent in this chat yet. The nudge is about new chats, so it only shows before the first one.
    let isNewChat: Bool
    /// A Duck.ai page is bound to the input and can open its settings. The contextual sheet binds its
    /// page only once the first prompt is sent, so until then it has nowhere to open them.
    let hasLivePage: Bool

    /// Settings open inside the Duck.ai page, which the address bar has none of. A user who already
    /// set a default has nothing to learn from the nudge, and Fire mode keeps no history to nudge from.
    var isEligible: Bool {
        guard isFeatureOn, !isFireMode, surface != .addressBar, hasLivePage, let newChatDefault else { return false }
        return newChatDefault.origin != .user && newChatDefault.origin != .userDefaultUnavailable
    }

    func isNonDefault(_ modelId: String?) -> Bool {
        guard let modelId, let newChatDefault else { return false }
        return modelId != newChatDefault.modelId
    }
}

/// Points users who keep picking a model other than the default to the default model setting.
/// The per-device store decides when it is due; this source keeps it up for the prompt in which it
/// was seen, since being seen is what marks it shown for good.
@MainActor
final class UTIFooterDefaultModelNudgeSource {
    typealias Scheduler = (_ delay: TimeInterval, _ work: DispatchWorkItem) -> Void

    /// A nudge that flashes into the slot, such as when a send clears the attachment notice a moment
    /// before the prompt counts, has not been read, so it only counts as shown after this long.
    static let seenDelay: TimeInterval = 1

    private let store: DuckAiDefaultModelNudgeStore
    private let context: () -> UTIDefaultModelNudgeContext?
    private let schedule: Scheduler
    private var pendingSeen: DispatchWorkItem?
    /// The store already says shown, but the nudge stays until this prompt is sent or the input
    /// moves to another chat. The input is shared across tabs, so only the chat it was seen in keeps it.
    private var isSeenThisPrompt = false

    init(store: DuckAiDefaultModelNudgeStore = DuckAiDefaultModelNudgeStore(),
         context: @escaping () -> UTIDefaultModelNudgeContext?,
         schedule: @escaping Scheduler = { DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1) }) {
        self.store = store
        self.context = context
        self.schedule = schedule
    }

    var isPresented: Bool {
        guard let context = context(), context.isEligible, context.isNewChat,
              context.isNonDefault(context.selectedModelId) else { return false }
        return isSeenThisPrompt || store.state.isDue
    }

    func recordPick(of modelId: String) {
        guard let context = context(), context.isEligible, context.isNonDefault(modelId) else { return }
        store.recordNonDefaultPick()
    }

    func displayBegan() {
        guard pendingSeen == nil, !isSeenThisPrompt, isPresented else { return }
        let work = DispatchWorkItem { [weak self] in self?.markSeen() }
        pendingSeen = work
        schedule(Self.seenDelay, work)
    }

    func displayEnded() {
        pendingSeen?.cancel()
        pendingSeen = nil
    }

    func recordPromptSubmitted() {
        leaveChat()
    }

    /// Another tab, page or new chat: the nudge seen in the previous one does not follow.
    func leaveChat() {
        displayEnded()
        isSeenThisPrompt = false
    }

    /// The close button and the Settings link both retire it for good.
    func retire() {
        leaveChat()
        store.markShown()
    }

    private func markSeen() {
        pendingSeen = nil
        isSeenThisPrompt = true
        store.markShown()
    }
}
