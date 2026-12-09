//
//  MainViewController+DuckAIShare.swift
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
import Core
import FeatureFlags_iOS
import os.log
import UIKit

/// Content shared from Ask Duck.ai in the share sheet: the link lands here, and the new Duck.ai tab's input takes
/// the files and text through its one-shot `DuckAINewChatInputRequest`.
extension MainViewController {

    func openAIChat(sharedContentID: UUID, source: AIChatEntryPointSource) {
        let store = DuckAISharedContentStore.appConfigurationGroup()
        guard featureFlagger.isFeatureOn(.aiChatShareSheet) else {
            openAIChatWithSharedText(sharedContentID: sharedContentID, store: store, source: source)
            return
        }
        let instrumentation = DuckAISharePixelReporter()
        guard let store, let content = try? store.load(contentID: sharedContentID) else {
            instrumentation.attachFailed(.contentUnavailable)
            store?.remove(contentID: sharedContentID)
            openAIChat(fromDeepLink: true, source: source)
            return
        }
        instrumentation.shareReceived(content)
        openAIChat(sharedContent: content, store: store, source: source, instrumentation: instrumentation)
    }

    private func openAIChat(sharedContent content: DuckAISharedContent,
                            store: DuckAISharedContentStore,
                            source: AIChatEntryPointSource,
                            instrumentation: DuckAIShareInstrumentation) {
        // Opens Duck.ai even when it's turned off in Settings: that only hides its entry points, and picking Ask
        // Duck.ai is as deliberate as the widget, which opens it too.
        guard unifiedToggleInputFeature.isFullTabChatInputAvailable else {
            // iPad without the full-tab chat input: nothing takes the files, so only the text goes through.
            store.remove(contentID: content.id)
            if !content.files.isEmpty || content.unsupportedItemCount > 0 {
                instrumentation.attachFailed(.notAttached)
            }
            openAIChat(withTextOf: content, source: source)
            return
        }
        openNewDuckAITab(with: content, store: store, source: source)
    }

    /// With the share sheet turned off remotely, a shared link or text still reaches Duck.ai as the prompt, and the
    /// input says the files were left out. Nothing is reported.
    private func openAIChatWithSharedText(sharedContentID: UUID, store: DuckAISharedContentStore?, source: AIChatEntryPointSource) {
        guard let store, let content = try? store.load(contentID: sharedContentID) else {
            store?.remove(contentID: sharedContentID)
            openAIChat(fromDeepLink: true, source: source)
            return
        }
        guard unifiedToggleInputFeature.isFullTabChatInputAvailable else {
            store.remove(contentID: sharedContentID)
            openAIChat(withTextOf: content, source: source)
            return
        }
        let textOnly = DuckAISharedContent(id: content.id, createdAt: content.createdAt, files: [], text: content.text,
                                           omittedFileCount: content.files.count + content.leftOutItemCount)
        openNewDuckAITab(with: textOnly, store: store, source: source)
    }

    /// Opens a new Duck.ai chat with the share's text as its prompt, unsent, and says when its files were left out.
    private func openAIChat(withTextOf content: DuckAISharedContent, source: AIChatEntryPointSource) {
        openAIChat(source: source, content.text, autoSend: false, forcesNewTab: true, fromDeepLink: true)
        if !content.files.isEmpty || content.leftOutItemCount > 0 {
            ActionMessageView.present(message: UserText.duckAIShareFilesNotAttached)
        }
    }

    private func openNewDuckAITab(with content: DuckAISharedContent, store: DuckAISharedContentStore, source: AIChatEntryPointSource) {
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
            // The new tab's input was bound while the tab was added, before this request existed.
            guard let self, let tabController = self.currentTab, tabController.tabModel === tab,
                  let coordinator = self.unifiedToggleInputCoordinator else { return }
            self.applyNewChatInputRequest(of: tabController, to: coordinator)
            // The tab was refreshed before the request existed, so it may have collapsed the input (from a Duck.ai
            // chat, or a deep link). Every share opens with the input expanded and focused.
            self.applyAITabRefreshBehavior(.showCollapsed(expandAfterRefresh: true), coordinator: coordinator)
        }
    }

    /// Reads the files off the main thread, then hands them to the input, which attaches them once the model list is
    /// ready. The share stays on disk until then, so it isn't gone before it has landed (the 24h expiry and the Fire
    /// button clear one the app never finishes). Called when the tab's new chat input is bound, cold launch included.
    func attachSharedContent(_ content: DuckAISharedContent, to coordinator: UnifiedToggleInputCoordinator, tabUID: TabUID,
                             instrumentation: DuckAIShareInstrumentation? = nil) {
        let instrumentation = instrumentation ?? (featureFlagger.isFeatureOn(.aiChatShareSheet)
                                                  ? DuckAISharePixelReporter() : DuckAISharePixelReporter(pixelFiring: nil))
        guard let store = DuckAISharedContentStore.appConfigurationGroup() else {
            instrumentation.attachFailed(.contentUnavailable)
            return
        }
        Task { @MainActor [weak coordinator] in
            let input = await Task.detached(priority: .userInitiated) {
                DuckAISharedInput.load(content, from: store)
            }.value
            if input.unreadableFileCount > 0 {
                instrumentation.attachFailed(.fileUnreadable)
            }
            let removeShare = { Task.detached(priority: .utility) { store.remove(contentID: content.id) } }
            guard let coordinator else {
                _ = removeShare()
                return
            }
            coordinator.attachSharedInput(input, toTab: tabUID, instrumentation: instrumentation) { _ = removeShare() }
        }
    }
}
