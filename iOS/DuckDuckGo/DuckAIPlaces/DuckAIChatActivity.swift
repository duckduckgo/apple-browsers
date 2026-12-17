//
//  DuckAIChatActivity.swift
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
import Combine
import Foundation
import WebKit

/// Which chats are still replying, and which finished a reply nobody has seen yet, for the chats list.
@MainActor
final class DuckAIChatActivity: ObservableObject {

    enum Status: Equatable {
        case working
        case unseen
    }

    static let shared = DuckAIChatActivity()

    /// How long a reply keeps going after you leave its chat mid-reply; stands in for a reply finishing in the background.
    static let backgroundReplyDuration: TimeInterval = 5

    @Published private(set) var statuses: [String: Status] = [:]
    /// Whether the user is looking at this chat right now; set by the main view controller.
    var isViewing: (String) -> Bool = { _ in false }

    private var chatByWebView: [ObjectIdentifier: String] = [:]
    /// A new chat starts replying before it has an ID; its status waits here until the ID appears.
    private var replyingBeforeChatID: Set<ObjectIdentifier> = []
    private var finishTimers: [String: Timer] = [:]

    /// The page in `webView` reported its reply state.
    func pageReported(isGenerating: Bool, in webView: WKWebView?) {
        guard DuckAIPlacesPrototype.isOn, let webView else { return }
        let key = ObjectIdentifier(webView)
        let chatID = webView.url?.duckAIChatID
        DuckAIPlacesPrototype.logger.debug("[ActivityDbg] report generating=\(isGenerating, privacy: .public) chat=\(chatID ?? "nil", privacy: .public) prev=\(self.chatByWebView[ObjectIdentifier(webView)] ?? "nil", privacy: .public)")
        if let previous = chatByWebView[key], previous != chatID, statuses[previous] == .working {
            finishInBackground(previous)
        }
        chatByWebView[key] = chatID
        guard let chatID else {
            if isGenerating { replyingBeforeChatID.insert(key) } else { replyingBeforeChatID.remove(key) }
            return
        }
        replyingBeforeChatID.remove(key)
        if isGenerating {
            set(.working, for: chatID)
        } else if statuses[chatID] == .working {
            set(isViewing(chatID) ? nil : .unseen, for: chatID)
        }
    }

    /// The page's URL changed; a new chat that was already replying now has an ID to show it under.
    func pageURLChanged(in webView: WKWebView?) {
        DuckAIPlacesPrototype.logger.debug("[ActivityDbg] url changed chat=\(webView?.url?.duckAIChatID ?? "nil", privacy: .public)")
        guard let webView, let chatID = webView.url?.duckAIChatID,
              replyingBeforeChatID.remove(ObjectIdentifier(webView)) != nil else { return }
        chatByWebView[ObjectIdentifier(webView)] = chatID
        set(.working, for: chatID)
    }

    /// Opening a chat clears its dot.
    func markSeen(_ chatID: String?) {
        guard let chatID, statuses[chatID] == .unseen else { return }
        set(nil, for: chatID)
    }

    private func finishInBackground(_ chatID: String) {
        finishTimers[chatID]?.invalidate()
        finishTimers[chatID] = Timer.scheduledTimer(withTimeInterval: Self.backgroundReplyDuration, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.statuses[chatID] == .working else { return }
                self.set(self.isViewing(chatID) ? nil : .unseen, for: chatID)
            }
        }
    }

    private func set(_ status: Status?, for chatID: String) {
        guard statuses[chatID] != status else { return }
        if status != .working { finishTimers.removeValue(forKey: chatID)?.invalidate() }
        statuses[chatID] = status
    }
}

extension AIChatStatusValue {
    var isGeneratingReply: Bool {
        switch self {
        case .startStreamNewPrompt, .startStreamRestartStream, .loading, .streaming: return true
        case .error, .ready, .blocked, .unknown: return false
        }
    }
}
