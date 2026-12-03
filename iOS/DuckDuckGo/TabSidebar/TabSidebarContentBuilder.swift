//
//  TabSidebarContentBuilder.swift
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

import Foundation
import SwiftUI
import UIComponents

/// Maps the current tabs to what the sidebar draws. Titles match the iPad tabs bar; iOS has no pinned tabs.
struct TabSidebarContentBuilder {

    /// Where a tab's icon comes from: a site's favicon, or the Duck.ai icon.
    enum FaviconSource: Hashable {
        case domain(String?)
        case duckAI
    }

    let isFireModeEnabled: Bool
    /// Cached favicons; nil until loaded, and the sidebar shows its placeholder meanwhile.
    let favicon: (FaviconSource) -> Image?

    func content(tabs: [Tab], currentIndex: Int?) -> TabSidebarContent {
        let items = tabs.map { tab in
            TabSidebarItem(id: tab.uid, title: title(for: tab), favicon: favicon(Self.faviconSource(for: tab)))
        }
        let selectedID = currentIndex.flatMap { tabs.indices.contains($0) ? tabs[$0].uid : nil }
        return TabSidebarContent(tabs: items, selectedID: selectedID)
    }

    func title(for tab: Tab) -> String {
        if tab.link == nil {
            guard isFireModeEnabled else { return UserText.homeTabTitle }
            return tab.fireTab ? UserText.fireTabTitle : UserText.newTabTitle
        }
        if tab.isAITab {
            let aiChatTitle = UserText.omnibarFullAIChatModeDisplayTitle
            return tab.aiChatConversationTitle.map { "\(aiChatTitle) - \($0)" } ?? aiChatTitle
        }
        return tab.link?.displayTitle ?? tab.link?.url.host?.droppingWwwPrefix() ?? ""
    }

    static func faviconSource(for tab: Tab) -> FaviconSource {
        if tab.link == nil {
            return .domain(URL.ddg.host)
        }
        return tab.isAITab ? .duckAI : .domain(tab.link?.url.host)
    }
}
