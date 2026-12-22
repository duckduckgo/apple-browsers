//
//  BrowserToolScope.swift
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

typealias BrowserToolScopeProvider = @MainActor (BrowserToolCallContext) -> BrowserToolScope?

@MainActor
final class BrowserToolScope {
    let ownerTabID: String
    let isBurner: Bool
    let token = UUID().uuidString
    let source: MultiTabAttachmentSource
    let selectedTabID: () -> String?
    let selectTab: (Tab) -> Bool
    let openTab: (@MainActor (URL) -> String?)?
    let resolveTabsToClose: (@MainActor ([String]) -> Result<CloseTabsBrowserTool.PreparedBatch, BrowserToolFailure>)?
    private weak var owner: Tab?
    private var isRevoked = false
    let revocations = PassthroughSubject<Void, Never>()

    init(owner: Tab, source: MultiTabAttachmentSource, selectedTabID: @escaping () -> String?,
         selectTab: @escaping (Tab) -> Bool = { _ in false },
         openTab: (@MainActor (URL) -> String?)? = nil,
         resolveTabsToClose: (@MainActor ([String]) -> Result<CloseTabsBrowserTool.PreparedBatch, BrowserToolFailure>)? = nil) {
        self.owner = owner
        self.ownerTabID = owner.uid
        self.isBurner = owner.mode == .fire
        self.source = source
        self.selectedTabID = selectedTabID
        self.selectTab = selectTab
        self.openTab = openTab
        self.resolveTabsToClose = resolveTabsToClose
    }

    var isValid: Bool {
        guard !isRevoked, !isBurner, source.mode == .normal, let owner, owner.mode == .normal else { return false }
        return source.tabsProvider().contains { $0 === owner }
    }

    func accepts(_ context: BrowserToolCallContext) -> Bool {
        isValid && !context.isBurner && context.ownerTabID == ownerTabID && context.ownerWindowToken == token
    }

    func contains(_ tab: Tab) -> Bool {
        isValid && tab.mode == .normal && source.tabsProvider().contains { $0 === tab }
    }

    func canRead(_ tab: Tab) -> Bool {
        unreadableReason(tab) == nil
    }

    /// Nil when the tools may read the tab.
    func unreadableReason(_ tab: Tab) -> BrowserToolUnavailableReason? {
        guard contains(tab) else { return .other }
        guard let url = tab.link?.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            return tab.isAITab ? .duckAITab : .nonWebTab
        }
        guard !AIChatTabMetadata.shouldExcludeFromTabPicker(url) else { return url.isDuckAIURL ? .duckAITab : .excludedPage }
        return nil
    }

    func revoke() {
        guard !isRevoked else { return }
        isRevoked = true
        revocations.send(())
    }
}
