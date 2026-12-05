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
import UIKit

/// Content shared from Ask Duck.ai in the share sheet: the link lands here, and the new Duck.ai tab's input takes
/// the files and text through its one-shot `DuckAINewChatInputRequest`.
extension MainViewController {

    func openAIChat(sharedContentID: UUID, source: AIChatEntryPointSource) {
        let store = DuckAISharedContentStore.appConfigurationGroup()
        guard featureFlagger.isFeatureOn(.aiChatShareSheet) else {
            store?.remove(contentID: sharedContentID)
            openAIChat(fromDeepLink: true, source: source)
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
        switch DuckAIShareRoute.route(isDuckAIEnabled: aiChatSettings.isAIChatEnabled,
                                      hasNativeChatInput: unifiedToggleInputFeature.isFullTabChatInputAvailable,
                                      addressBarTakesFiles: viewCoordinator.omniBar.canTakeSharedFiles) {
        case .askToTurnOnDuckAI:
            presentTurnOnDuckAIAlert(for: content, store: store, source: source, instrumentation: instrumentation)
        case .textOnly:
            store.remove(contentID: content.id)
            if !content.files.isEmpty {
                instrumentation.attachFailed(.notAttached)
            }
            openAIChat(source: source, content.text, autoSend: false, forcesNewTab: true, fromDeepLink: true)
        case .attach:
            openNewDuckAITab(with: content, store: store, source: source)
        case .attachInAddressBar:
            openAddressBarDuckAI(with: content, store: store, instrumentation: instrumentation)
        }
    }

    private func presentTurnOnDuckAIAlert(for content: DuckAISharedContent,
                                          store: DuckAISharedContentStore,
                                          source: AIChatEntryPointSource,
                                          instrumentation: DuckAIShareInstrumentation) {
        let alert = UIAlertController(title: UserText.duckAIShareDisabledAlertTitle, message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: UserText.duckAIShareDisabledAlertNotNow, style: .cancel) { _ in
            store.remove(contentID: content.id)
        })
        alert.addAction(UIAlertAction(title: UserText.duckAIShareDisabledAlertTurnOn, style: .default) { [weak self] _ in
            instrumentation.duckAIDisabledPromptTurnedOn()
            guard let self else { return }
            self.aiChatSettings.enableAIChat(enable: true)
            // Without this a setting that won't turn on would ask again forever.
            guard self.aiChatSettings.isAIChatEnabled else {
                store.remove(contentID: content.id)
                return
            }
            self.openAIChat(sharedContent: content, store: store, source: source, instrumentation: instrumentation)
        })
        present(alert, animated: true)
        instrumentation.duckAIDisabledPromptShown()
    }

    private func openNewDuckAITab(with content: DuckAISharedContent, store: DuckAISharedContentStore, source: AIChatEntryPointSource) {
        guard tabManager.current(createIfNeeded: true) != nil, let currentTab else {
            store.remove(contentID: content.id)
            return
        }
        newTabPageSessionInstrumentation.visitEnded(terminalAction: .loadDuckai)
        let url = currentTab.aiChatContentHandler.buildQueryURL(query: nil, autoSend: false, flowType: .default, tools: nil)
        let reportedSource = fireAIChatEntryPointPixel(source: source, opensNewTab: true, hasPrompt: content.text != nil)
        loadUrlInNewTab(url, inheritedAttribution: nil, entrance: .fromOutsideTheApp) { tab in
            tab.duckAIEntrySource = reportedSource
            tab.newChatInputRequest = DuckAINewChatInputRequest(sharedContent: content)
        }
    }

    /// Opens a new tab with the address bar in Duck.ai mode and the files and text waiting in it. Sending opens the chat.
    private func openAddressBarDuckAI(with content: DuckAISharedContent,
                                      store: DuckAISharedContentStore,
                                      instrumentation: DuckAIShareInstrumentation) {
        // No entry point fires yet: sending from the address bar fires its own, as on any iPad prompt.
        newTab()
        Task { @MainActor [weak self] in
            let input = await Task.detached(priority: .userInitiated) {
                let input = DuckAISharedInput.load(content, from: store)
                store.remove(contentID: content.id)
                return input
            }.value
            if input.unreadableFileCount > 0 {
                instrumentation.attachFailed(.fileUnreadable)
            }
            self?.viewCoordinator.omniBar.beginAIChat(with: input) { allFilesAttached in
                if !allFilesAttached {
                    instrumentation.attachFailed(.notAttached)
                }
            }
        }
    }

    /// Reads the files off the main thread, removes the share from disk, then hands it to the input, which attaches
    /// it once the model list is ready. Called when the tab's new chat input is bound, cold launch included.
    func attachSharedContent(_ content: DuckAISharedContent, to coordinator: UnifiedToggleInputCoordinator, tabUID: TabUID,
                             instrumentation: DuckAIShareInstrumentation = DuckAISharePixelReporter()) {
        guard let store = DuckAISharedContentStore.appConfigurationGroup() else {
            instrumentation.attachFailed(.contentUnavailable)
            return
        }
        Task { @MainActor [weak coordinator] in
            let input = await Task.detached(priority: .userInitiated) {
                let input = DuckAISharedInput.load(content, from: store)
                store.remove(contentID: content.id)
                return input
            }.value
            if input.unreadableFileCount > 0 {
                instrumentation.attachFailed(.fileUnreadable)
            }
            coordinator?.attachSharedInput(input, toTab: tabUID, instrumentation: instrumentation)
        }
    }
}
