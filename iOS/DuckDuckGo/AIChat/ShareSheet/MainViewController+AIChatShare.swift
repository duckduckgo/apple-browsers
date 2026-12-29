//
//  MainViewController+AIChatShare.swift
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
import BrowserPrivacy
import FeatureFlags_iOS
import os.log
import PixelKit
import UIKit

/// Opens content shared to Ask Duck.ai in a new Duck.ai tab.
extension MainViewController {

    func openAIChat(sharedContentID: UUID, source: AIChatEntryPointSource) {
        let store = aiChatSharedContentStores.store(containing: sharedContentID)
        let isEnabled = featureFlagger.isFeatureOn(.aiChatShareSheet)
        let instrumentation = AIChatSharePixelReporter(pixelFiring: isEnabled ? PixelKit.shared : nil)
        guard let store, let content = try? store.load(contentID: sharedContentID), !content.isExpired() else {
            instrumentation.attachFailed(.contentUnavailable)
            store?.remove(contentID: sharedContentID)
            openAIChat(fromDeepLink: true, source: source)
            return
        }
        if content.isSearchRedirect, !isEnabled || !aiChatSettings.isAIChatEnabled {
            store.remove(contentID: content.id)
            if let text = content.text {
                loadQueryInNewTab(text, reuseExisting: .any, forceSearchQuery: true, entrance: .fromOutsideTheApp)
            }
            return
        }
        instrumentation.shareReceived(content)
        guard unifiedToggleInputFeature.isFullTabChatInputAvailable else {
            store.remove(contentID: content.id)
            if !content.files.isEmpty || content.failedFileCount > 0 {
                instrumentation.attachFailed(.notAttached)
            }
            openAIChat(source: source, content.text, autoSend: false, forcesNewTab: true, fromDeepLink: true)
            return
        }
        let landing = isEnabled ? content : AIChatSharedContent(id: content.id, createdAt: content.createdAt, files: [], text: content.text)
        openNewAIChatTab(with: landing, store: store, source: source)
    }

    private func openNewAIChatTab(with content: AIChatSharedContent, store: AIChatSharedContentStore, source: AIChatEntryPointSource) {
        guard tabManager.current(createIfNeeded: true) != nil, let currentTab else {
            store.remove(contentID: content.id)
            return
        }
        newTabPageSessionInstrumentation.visitEnded(terminalAction: .loadDuckai)
        let url = currentTab.aiChatContentHandler.buildQueryURL(query: nil, autoSend: false, flowType: .default, tools: nil)
        let reportedSource = fireAIChatEntryPointPixel(source: source, opensNewTab: true, hasPrompt: content.text != nil)
        loadUrlInNewTab(url, inheritedAttribution: nil, entrance: .fromOutsideTheApp) { [weak self] tab in
            tab.duckAIEntrySource = reportedSource
            tab.newChatInputRequest = DuckAINewChatInputRequest(sharedContent: content)
            guard let self, let tabController = self.currentTab, tabController.tabModel === tab,
                  let coordinator = self.unifiedToggleInputCoordinator else { return }
            self.applyNewChatInputRequest(of: tabController, to: coordinator)
            self.applyAITabRefreshBehavior(.showCollapsed(expandAfterRefresh: true), coordinator: coordinator)
        }
    }

    func attachSharedContent(_ content: AIChatSharedContent, to coordinator: UnifiedToggleInputCoordinator, tabUID: TabUID) {
        let instrumentation = AIChatSharePixelReporter(pixelFiring: featureFlagger.isFeatureOn(.aiChatShareSheet) ? PixelKit.shared : nil)
        guard let store = aiChatSharedContentStores.store(containing: content.id) else {
            instrumentation.attachFailed(.contentUnavailable)
            return
        }
        Task { @MainActor [weak coordinator] in
            let input = await Task.detached(priority: .userInitiated) {
                AIChatSharedInput.load(content, from: store)
            }.value
            guard store.contains(contentID: content.id) else { return }
            if input.unreadableFileCount > 0 {
                instrumentation.attachFailed(.fileUnreadable)
            }
            let removeShare = { Task.detached(priority: .utility) { store.remove(contentID: content.id) } }
            guard let coordinator else {
                _ = removeShare()
                return
            }
            coordinator.attachSharedInput(input, toTab: tabUID, instrumentation: instrumentation,
                                          isStillShared: { store.contains(contentID: content.id) }) { _ = removeShare() }
        }
    }
}
