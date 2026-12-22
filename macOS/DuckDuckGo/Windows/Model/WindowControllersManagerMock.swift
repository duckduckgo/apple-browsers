//
//  WindowControllersManagerMock.swift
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

#if DEBUG
import AIChat
import AppKit
import Combine
import Foundation
import WebKit

typealias MockWindowControllerManager = WindowControllersManagerMock
final class WindowControllersManagerMock: WindowControllersManagerProtocol, AIChatTabManaging {
    var stateChanged: AnyPublisher<Void, Never> = Empty().eraseToAnyPublisher()
    var tabsChanged: AnyPublisher<Void, Never> = Empty().eraseToAnyPublisher()

    var mainWindowControllers: [MainWindowController] = []

    var pinnedTabsManagerProvider: PinnedTabsManagerProviding

    var didChangeKeyWindowController = PassthroughSubject<MainWindowController?, Never>()
    var didRegisterWindowController = PassthroughSubject<(MainWindowController), Never>()
    var didUnregisterWindowController = PassthroughSubject<(MainWindowController), Never>()

    func register(_ windowController: MainWindowController) {}
    func unregister(_ windowController: MainWindowController) {}

    var customAllTabCollectionViewModels: [TabCollectionViewModel]?
    var allTabCollectionViewModels: [TabCollectionViewModel] {
        if let customAllTabCollectionViewModels {
            return customAllTabCollectionViewModels
        } else {
            // The default implementation
            return mainWindowControllers.map {
                $0.mainViewController.tabCollectionViewModel
            }
        }
    }
    func tab(for webView: WKWebView?) -> Tab? {
        guard let webView else { return nil }
        for viewModel in allTabCollectionViewModels {
            for case .loaded(let tab) in viewModel.tabCollection.tabs where tab.webView === webView {
                return tab
            }
        }
        return nil
    }

    var selectedWindowIndex: Int
    var selectedTab: Tab? {
        // Matches the real WindowControllersManager: no window means nil, not a crash.
        guard allTabCollectionViewModels.indices.contains(selectedWindowIndex) else { return nil }
        return allTabCollectionViewModels[selectedWindowIndex].selectedTab
    }

    struct ShowArgs: Equatable {
        let url: URL?, source: Tab.TabContent.URLSource, newTab: Bool, selected: Bool?
    }
    var showCalled: ShowArgs?
    func show(url: URL?, tabId: String?, source: Tab.TabContent.URLSource, newTab: Bool, selected: Bool?) {
        showCalled = .init(url: url, source: source, newTab: newTab, selected: selected)
    }
    var showBookmarksTabCalled = false
    func showBookmarksTab() {
        showBookmarksTabCalled = true
    }

    struct OpenWindowCall: Equatable {
        let contents: [TabContent]?
        let burnerMode: BurnerMode
        let droppingPoint: NSPoint?
        let contentSize: NSSize?
        let showWindow: Bool
        let popUp: Bool
        let lazyLoadTabs: Bool
        let isMiniaturized: Bool
        let isMaximized: Bool
        let isFullscreen: Bool
    }
    var openWindowCalls: [OpenWindowCall] = []
    var onOpenNewWindow: ((OpenWindowCall) -> Void)?
    @discardableResult
    func openNewWindow(with tabCollectionViewModel: TabCollectionViewModel?, burnerMode: BurnerMode, droppingPoint: NSPoint?, contentSize: NSSize?, showWindow: Bool, popUp: Bool, lazyLoadTabs: Bool, isMiniaturized: Bool, isMaximized: Bool, isFullscreen: Bool) -> NSWindow? {
        let call = OpenWindowCall(
            contents: tabCollectionViewModel?.tabCollection.tabs.map(\.content),
            burnerMode: burnerMode,
            droppingPoint: droppingPoint,
            contentSize: contentSize,
            showWindow: showWindow,
            popUp: popUp,
            lazyLoadTabs: lazyLoadTabs,
            isMiniaturized: isMiniaturized,
            isMaximized: isMaximized,
            isFullscreen: isFullscreen
        )
        openWindowCalls.append(call)
        onOpenNewWindow?(call)
        return nil
    }

    func open(_ url: URL, source: Tab.TabContent.URLSource, target window: NSWindow?, with event: NSEvent?) {
        openCalls.append(.init(url, source, window, event))
    }
    func showTab(with content: Tab.TabContent) {
        showTabCalls.append(content)
    }

    func showTab(with content: Tab.TabContent, in windowController: MainWindowController) {
        targetedShowTabCalls.append((content, windowController))
    }

    func openTab(_ tab: Tab, afterParentTab parentTab: Tab, selected: Bool) {
        openTabCalls.append(OpenTabCall(tab: tab, parentTab: parentTab, selected: selected))
    }

    // MARK: - AIChatTabManaging

    /// What every open method below returns; `nil` stands for an open that didn't happen.
    var aiChatEntryPointTargetToReturn: AIChatEntryPointTarget? = .newTab

    struct OpenAIChatCall: Equatable {
        let url: URL
        let behavior: LinkOpenBehavior
        let hasPrompt: Bool
    }
    var openAIChatCalls: [OpenAIChatCall] = []

    @MainActor
    func openAIChat(_ url: URL, with behavior: LinkOpenBehavior, hasPrompt: Bool) -> AIChatEntryPointTarget? {
        openAIChatCalls.append(OpenAIChatCall(url: url, behavior: behavior, hasPrompt: hasPrompt))
        return aiChatEntryPointTargetToReturn
    }

    struct OpenAIChatInNewTabOfCall {
        let url: URL
        let windowController: MainWindowController
        let hasPrompt: Bool
    }
    var openAIChatInNewTabOfCalls: [OpenAIChatInNewTabOfCall] = []

    func openAIChat(_ url: URL, inNewTabOf windowController: MainWindowController, hasPrompt: Bool) -> AIChatEntryPointTarget? {
        openAIChatInNewTabOfCalls.append(OpenAIChatInNewTabOfCall(url: url, windowController: windowController, hasPrompt: hasPrompt))
        return aiChatEntryPointTargetToReturn
    }

    struct OpenAIChatInNewWindowCall {
        let url: URL
        let droppingPoint: NSPoint
        let hasPrompt: Bool
    }
    var openAIChatInNewWindowCalls: [OpenAIChatInNewWindowCall] = []

    func openAIChat(_ url: URL, inNewWindowAt droppingPoint: NSPoint, hasPrompt: Bool) -> AIChatEntryPointTarget? {
        openAIChatInNewWindowCalls.append(OpenAIChatInNewWindowCall(url: url, droppingPoint: droppingPoint, hasPrompt: hasPrompt))
        return aiChatEntryPointTargetToReturn
    }

    struct InsertAIChatTabCall: Equatable {
        let url: URL
        let payload: AIChatPayload?
        let restorationData: AIChatRestorationData?

        static func == (lhs: InsertAIChatTabCall, rhs: InsertAIChatTabCall) -> Bool {
            return lhs.url == rhs.url &&
            (lhs.payload as? NSDictionary) == (rhs.payload as? NSDictionary) &&
            lhs.restorationData?.id == rhs.restorationData?.id
        }
    }
    var insertAIChatTabCalls: [InsertAIChatTabCall] = []

    @MainActor
    func insertAIChatTab(with url: URL, payload: AIChatPayload) -> AIChatEntryPointTarget? {
        insertAIChatTabCalls.append(InsertAIChatTabCall(url: url, payload: payload, restorationData: nil))
        return aiChatEntryPointTargetToReturn
    }

    @MainActor
    func insertAIChatTab(with url: URL, restorationData: AIChatRestorationData) -> AIChatEntryPointTarget? {
        insertAIChatTabCalls.append(InsertAIChatTabCall(url: url, payload: nil, restorationData: restorationData))
        return aiChatEntryPointTargetToReturn
    }

    var insertAIChatTabRequestingOpenSettingsCalls: [URL] = []

    @MainActor
    func insertAIChatTabRequestingOpenSettings(with url: URL) -> AIChatEntryPointTarget? {
        insertAIChatTabRequestingOpenSettingsCalls.append(url)
        return aiChatEntryPointTargetToReturn
    }

    var openAIChatInRegularWindowCalls: [URL] = []

    @MainActor
    func openAIChatInRegularWindow(with url: URL) -> AIChatEntryPointTarget? {
        openAIChatInRegularWindowCalls.append(url)
        return aiChatEntryPointTargetToReturn
    }

    var showAIChatSettingsInRegularWindowCalls: [AIChatOpenSettingsParams] = []

    @MainActor
    func showAIChatSettingsInRegularWindow(with url: URL, params: AIChatOpenSettingsParams) -> AIChatEntryPointTarget? {
        showAIChatSettingsInRegularWindowCalls.append(params)
        return aiChatEntryPointTargetToReturn
    }

    /// Stubs `focusActiveVoiceSessionTab(inSourceCollection:)` for tests. When `true`, the tab
    /// opener short-circuits to "switch to existing tab" and skips opening a new one.
    var focusActiveVoiceSessionTabResult: Bool = false
    var focusActiveVoiceSessionTabCallCount: Int = 0
    var lastFocusActiveVoiceSessionSourceCollection: TabCollectionViewModel?

    @MainActor
    func focusActiveVoiceSessionTab(inSourceCollection sourceCollection: TabCollectionViewModel?) -> Bool {
        focusActiveVoiceSessionTabCallCount += 1
        lastFocusActiveVoiceSessionSourceCollection = sourceCollection
        return focusActiveVoiceSessionTabResult
    }

    var showTabCalls: [Tab.TabContent] = []
    private(set) var targetedShowTabCalls: [(content: Tab.TabContent, windowController: MainWindowController)] = []
    struct OpenTabCall: Equatable {
        let tab: Tab
        let parentTab: Tab
        let selected: Bool
    }
    var openTabCalls: [OpenTabCall] = []

    struct Open: Equatable {
        let url: URL
        let source: Tab.TabContent.URLSource
        let target: NSWindow?
        let event: NSEvent?

        init(_ url: URL, _ source: Tab.TabContent.URLSource, _ target: NSWindow? = nil, _ event: NSEvent? = nil) {
            self.url = url
            self.source = source
            self.target = target
            self.event = event
        }

        static func == (lhs: Open, rhs: Open) -> Bool {
            return lhs.url == rhs.url && lhs.source == rhs.source && lhs.target === rhs.target && lhs.event === rhs.event
        }
    }
    var openCalls: [Open] = []

    init(pinnedTabsManagerProvider: PinnedTabsManagerProviding = PinnedTabsManagerProvidingMock(), tabCollectionViewModels: [TabCollectionViewModel]? = nil, selectedWindow: Int = 0) {
        self.pinnedTabsManagerProvider = pinnedTabsManagerProvider
        self.customAllTabCollectionViewModels = tabCollectionViewModels
        self.selectedWindowIndex = selectedWindow
    }

}
#endif
