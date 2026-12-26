//
//  TabSwitcherDelegate.swift
//  DuckDuckGo
//
//  Copyright © 2017 DuckDuckGo. All rights reserved.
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


protocol TabSwitcherDelegate: AnyObject {

    func tabSwitcherDidRequestNewTab(tabSwitcher: TabSwitcherViewController)
    func tabSwitcherDidRequestNewFireTab(tabSwitcher: TabSwitcherViewController, source: FireModeSwitchSource)
    func tabSwitcherDidRequestNewNormalTab(tabSwitcher: TabSwitcherViewController)

    /// Lets the delegate capture the screen for its new-tab transition. Returns true when one began,
    /// so the tab switcher steps out of the way without its own dismissal animation.
    func tabSwitcherBeginsNewTabTransition(_ tabSwitcher: TabSwitcherViewController) -> Bool

    /// Called when the tab switcher is dismissed. Carries the final browsing mode
    /// and selected tab index so MainViewController can apply the transition atomically.
    func tabSwitcher(_ tabSwitcher: TabSwitcherViewController, didFinishWithSelectedTab tab: Tab?)
    
    func tabSwitcher(_ tabSwitcher: TabSwitcherViewController, editBookmarkForUrl url: URL)

    func tabSwitcherDidRequestForgetAll(tabSwitcher: TabSwitcherViewController, fireRequest: FireRequest)
    
    func tabSwitcherDidRequestCloseAll(tabSwitcher: TabSwitcherViewController)

    func tabSwitcherDidReorderTabs(tabSwitcher: TabSwitcherViewController)
    
    func tabSwitcherDidBulkCloseTabs(tabSwitcher: TabSwitcherViewController)

    func tabSwitcher(_ tabSwitcher: TabSwitcherViewController, willCloseTabs tabs: [Tab])

    /// Called when the tab switcher requests to open a new tab in AI Chat mode
    func tabSwitcherDidRequestAIChatTab(tabSwitcher: TabSwitcherViewController)

    var tabSwitcherSupportsAIChatDrafts: Bool { get }
    func tabSwitcher(_ tabSwitcher: TabSwitcherViewController, didRequestAIChatWith tabs: [Tab], source: AIChatEntryPointSource)

    func tabSwitcherDidRequestNewChatFromLongPressMenu(tabSwitcher: TabSwitcherViewController)

    /// Opens an existing chat in a new tab.
    func tabSwitcher(_ tabSwitcher: TabSwitcherViewController, didRequestAIChat chatID: String)

    func tabSwitcherDidRequestAIChatHistory(_ tabSwitcher: TabSwitcherViewController)

    /// Opens Data Clearing settings from the Fire Button's confirmation sheet.
    func tabSwitcherDidRequestDataClearingSettings(_ tabSwitcher: TabSwitcherViewController)

    /// Whether the Fire sheet can tell the user their Duck.ai chats are kept.
    func tabSwitcherHasDuckAIChats(_ tabSwitcher: TabSwitcherViewController) -> Bool

    /// The overlay has finished dismissing and the selected browser surface is exposed.
    func tabSwitcherDidDismiss(_ tabSwitcher: TabSwitcherViewController)
}

extension TabSwitcherDelegate {
    func tabSwitcherDidDismiss(_ tabSwitcher: TabSwitcherViewController) { }
}
