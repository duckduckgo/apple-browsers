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

/// Where the nudge's Settings link opens Duck.ai settings.
enum UTIDefaultModelNudgeSettingsRoute: Equatable {
    /// Inside the Duck.ai page bound to the input, at the default model picker.
    case boundPage
    /// A new Duck.ai tab on its settings, leaving the contextual sheet. The sheet binds its page only once
    /// the first prompt is sent, and the settings URL can't ask for the default model picker.
    case newTab
}

/// The input's state as the default model nudge sees it, read fresh on every refresh.
struct UTIDefaultModelNudgeContext: Equatable {
    let isFeatureOn: Bool
    let isFireMode: Bool
    /// Footer links don't open anything on iPad yet, so the nudge stays on iPhone.
    let isPad: Bool
    let surface: UnifiedToggleInputPixelSurface
    /// What new chats start on; `nil` while new chats don't start on a default.
    let newChatDefault: AIChatNewChatSelection?
    let selectedModelId: String?
    /// No prompt sent in this chat yet. Only new chats count toward the streak or start a nudge.
    let isNewChat: Bool
    /// `nil` while the input has nowhere to open Duck.ai settings from.
    let settingsRoute: UTIDefaultModelNudgeSettingsRoute?

    /// The address bar is left out: its user isn't in a Duck.ai chat. A user who already set a default
    /// has nothing to learn from the nudge, and Fire mode keeps no history to nudge from.
    var isEligible: Bool {
        guard isFeatureOn, !isFireMode, !isPad, surface != .addressBar, settingsRoute != nil,
              let newChatDefault else { return false }
        return newChatDefault.origin != .user && newChatDefault.origin != .userDefaultUnavailable
    }

    /// The selected model when it differs from what new chats start on; `nil` on the default.
    var nonDefaultModelId: String? {
        guard let selectedModelId, selectedModelId != newChatDefault?.modelId else { return nil }
        return selectedModelId
    }
}

/// Points users who keep starting new chats on the same model other than the default to the default
/// model setting, as web and Android do. The per-device store counts the streak and decides when the
/// nudge is due; this source keeps a nudge that reached the screen in the chat it appeared in.
@MainActor
final class UTIFooterDefaultModelNudgeSource {

    /// What the nudge has done in the chat on this input, until the input moves to another chat.
    private enum NudgeChat {
        /// Sent without the nudge. The chat is counted and no longer new, even before the input learns the
        /// prompt landed, so the send that makes the nudge due can't bring it up in the chat it just counted.
        case counted
        /// Showed the nudge, which stays up, sends included. A chat that showed it never counts.
        case open
        case closed
    }

    private let store: DuckAiDefaultModelNudgeStore
    private let context: () -> UTIDefaultModelNudgeContext?
    private var nudgeChat: NudgeChat?

    init(store: DuckAiDefaultModelNudgeStore = DuckAiDefaultModelNudgeStore(),
         context: @escaping () -> UTIDefaultModelNudgeContext?) {
        self.store = store
        self.context = context
    }

    var settingsRoute: UTIDefaultModelNudgeSettingsRoute? {
        context()?.settingsRoute
    }

    var isPresented: Bool {
        guard let context = context(), context.isEligible else { return false }
        switch nudgeChat {
        case .open: return true
        case .counted, .closed: return false
        case nil: return context.isNewChat && store.state.isDue(for: context.nonDefaultModelId)
        }
    }

    /// The footer put the nudge on screen, not merely found it due behind a higher message.
    func recordDisplay() {
        guard nudgeChat == nil, isPresented else { return }
        nudgeChat = .open
        store.recordNudgeShown()
    }

    /// Call before the send marks the chat as started, so a first prompt still reads as a new chat.
    func recordPromptSubmitted() {
        guard nudgeChat == nil, let context = context(), context.isEligible, context.isNewChat,
              context.selectedModelId != nil else { return }
        nudgeChat = .counted
        store.recordSentChat(nonDefaultModelId: context.nonDefaultModelId)
    }

    /// Another tab, page or new chat: the nudge in the previous one does not follow.
    func leaveChat() {
        nudgeChat = nil
    }

    func dismiss() {
        nudgeChat = .closed
        store.recordDismissal()
    }

    func recordSettingsOpened() {
        nudgeChat = .closed
        store.recordSettingsOpened()
    }
}
