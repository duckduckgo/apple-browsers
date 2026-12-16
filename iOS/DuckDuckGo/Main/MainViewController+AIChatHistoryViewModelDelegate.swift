//
//  MainViewController+AIChatHistoryViewModelDelegate.swift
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

import Combine
import UIKit
import AIChat
import Common

extension MainViewController: AIChatHistoryViewModelDelegate {

    func viewModelDidRequestOpenNewChat() {
        duckAIInputFocus.forget()
        if let tab = currentTab, tab.isAITab {
            if featureFlagger.isFeatureOn(.aiChatTabHandoffImprovements) {
                openNewChatFromHistoryInNewTab(from: tab)
            } else {
                startNewChatFromHistoryInPlace(in: tab)
            }
        } else {
            dismiss(animated: true) { [weak self] in
                self?.openAIChat(source: .chatHistoryNewChat)
            }
        }
    }

    /// What X does: the sheet closes over the chat, and its input focus comes back.
    func viewModelDidRequestReturnToCurrentChat() {
        dismiss(animated: true)
    }

    var isCurrentTabBlankDuckAIChat: Bool {
        guard let tab = currentTab, tab.isAITab else { return false }
        let url = tab.url ?? tab.link?.url
        let coordinator = unifiedToggleInputCoordinator
        let hasSubmittedPrompt = coordinator?.currentTabUID == tab.tabModel.uid && coordinator?.hasSubmittedPrompt == true
        return url?.duckAIChatID == nil && url?.duckAISharedChatID == nil && !hasSubmittedPrompt
    }

    private func openNewChatFromHistoryInNewTab(from tab: TabViewController) {
        recordDuckAISessionNewChatCreatedOnCurrentTab()
        newTabTransitions.openClosingPresentedScreen { [weak self] in
            self?.openNewChatFromDuckAIPage(tab, source: .chatHistoryNewChat)
        }
    }

    private func startNewChatFromHistoryInPlace(in tab: TabViewController) {
        beginNewChatFromHistory(in: tab)
        dismiss(animated: true) { [weak self] in
            self?.unifiedToggleInputCoordinator?.showExpanded(inputMode: .aiChat)
        }
    }

    /// Starts a fresh chat in the Duck.ai tab the chats list was opened over.
    func beginNewChatFromHistory(in tab: TabViewController) {
        fireAIChatEntryPointPixel(source: .chatHistoryNewChat, opensNewTab: false, hasPrompt: false)
        stampDuckAIEntrySourceOnCurrentTab(.chatHistoryNewChat)
        recordDuckAISessionNewChatCreatedOnCurrentTab()
        unifiedToggleInputCoordinator?.startNewChat()
        tab.submitStartChatAction()
    }

    func viewModelDidRequestOpenChat(chatId: String) {
        duckAIInputFocus.forget()
        guard let tab = currentTab, tab.isAITab else {
            pendingChatOpenInPage?.cancel()
            let url = aiChatSettings.aiChatURL.withChatID(chatId)
            dismiss(animated: true) { [weak self] in
                self?.onChatHistorySelected(url: url)
            }
            return
        }
        // Asked before the dismissal so the chat can swap in under the closing list.
        openChatFromHistoryInPage(chatId: chatId, in: tab)
        dismiss(animated: true)
    }

    /// Duck.ai opens the chat in place; the URL load is the fallback when the page can't.
    /// - Parameter onFallback: Gets the page's answer, `nil` for none in time, just before the fallback load.
    func openChatFromHistoryInPage(chatId: String,
                                   in tab: TabViewController,
                                   onFallback: @escaping (AIChatOpenChatOutcome?) -> Void = { _ in }) {
        pendingChatOpenInPage?.cancel()
        recordChatHistorySelection()
        let url = aiChatSettings.aiChatURL.withChatID(chatId)
        let chatIdBeforeOpen = tab.url?.duckAIChatID
        pendingChatOpenInPage = Task { @MainActor [weak self, weak tab] in
            let outcome = await tab?.openChatInPage(chatId: chatId)
            guard !Task.isCancelled, let self, let tab, tab === self.currentTab else { return }
            guard outcome == .opened else {
                // A late answer may have opened the chat, or the user may have gone elsewhere; either way the load would undo it.
                guard tab.isAITab, tab.url?.duckAIChatID == chatIdBeforeOpen else { return }
                onFallback(outcome)
                self.loadChatFromHistory(url)
                return
            }
            // No page load follows to take the stamp.
            tab.tabModel.duckAIEntrySource = .chatHistoryOpenChat
            tab.tabModel.discardDuckAIEntrySourceAwaitingPageLoad()
            tab.duckAIPageDidOpenChatInPlace(chatId: chatId, entrySource: .chatHistoryOpenChat)
            if chatIdBeforeOpen != chatId {
                self.unifiedToggleInputCoordinator?.handleChatChange(tabUID: tab.tabModel.uid)
            }
        }
    }

    func viewModelDidRequestChatProtection() {
        duckAIInputFocus.forget()
        dismiss(animated: true) { [weak self] in
            guard let self else { return }
            if let tab = self.currentTab, tab.isAITab {
                tab.submitOpenChatProtectionAction()
            } else {
                let url = AIChatURLParameters.chatProtectionURL(from: self.aiChatSettings.aiChatURL)
                self.loadUrlRespectingAIBoundary(url)
            }
        }
    }

    func viewModelDidRequestDuckAISettings() {
        duckAIInputFocus.forget()
        dismiss(animated: true) { [weak self] in
            guard let self else { return }
            if let tab = self.currentTab, tab.isAITab {
                tab.submitOpenSettingsAction()
            } else {
                self.segueToSettingsAIChat()
            }
        }
    }

    func viewModelDidDeleteAllChatsOverDuckAI() {
        duckAIInputFocus.forget()
        if let tab = currentTab, tab.isAITab {
            tab.submitStartChatAction()
            unifiedToggleInputCoordinator?.startNewChat()
            focusInputAndConfirmDeletionAfterLoad(in: tab)
            loadUrl(tab.aiChatContentHandler.buildQueryURL(query: nil, autoSend: false, flowType: .default, tools: nil))
        }
        dismiss(animated: true)
    }

    func viewModelDidDeleteSelectedChatsOverDuckAI(chatIds: Set<String>) {
        guard let tab = currentTab, tab.isAITab,
              let chatId = tab.webView.url?.getParameter(named: "chatID"),
              chatIds.contains(chatId) else { return }
        duckAIInputFocus.forget()
        unifiedToggleInputCoordinator?.startNewChat()
        tab.submitStartChatAction()
    }

    /// Focus and a toast during the reload would leave with the old page, so both wait for the new one.
    private func focusInputAndConfirmDeletionAfterLoad(in tab: TabViewController) {
        var cancellable: AnyCancellable?
        cancellable = tab.didFinishURLPublisher
            .dropFirst()
            .first()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                cancellable = nil
                guard let self, self.currentTab === tab else { return }
                // The keyboard draws over the app's windows, so it comes up only once the toast is gone.
                ActionMessageView.present(
                    message: UserText.aiChatHistoryAllChatsDeletedMessage,
                    presentationLocation: .withBottomBar(andAddressBarBottom: self.appSettings.currentAddressBarPosition.isBottom),
                    duration: 0.5,
                    onDidDismiss: { [weak self] in
                        guard let self, self.currentTab === tab else { return }
                        self.unifiedToggleInputCoordinator?.showExpanded(inputMode: .aiChat)
                    }
                )
            }
        _ = cancellable
    }

    func viewModelDidRequestDataClearingSettings() {
        duckAIInputFocus.forget()
        dismiss(animated: true) { [weak self] in
            self?.segueToSettingsDataClearing()
        }
    }

    func viewModelDidExportChat(filename: String) {
        presentChatDownloadFinishedToast(DownloadActionMessageViewHelper.makeDownloadFinishedMessage(forFilename: filename))
    }

    func viewModelDidExportChats(count: Int) {
        presentChatDownloadFinishedToast(NSAttributedString(string: UserText.aiChatHistoryDownloadCompleteMessage(count: count)))
    }

    func viewModelWillClose() {
        duckAIInputFocus.restore()
    }

    func viewModelDidFailExport() {
        ActionMessageView.present(
            message: UserText.aiChatHistoryDownloadFailedMessage,
            presentationLocation: .withBottomBar(andAddressBarBottom: appSettings.currentAddressBarPosition.isBottom)
        )
    }

    private func presentChatDownloadFinishedToast(_ message: NSAttributedString) {
        ActionMessageView.present(
            message: message,
            numberOfLines: 2,
            actionTitle: UserText.actionGenericShow,
            presentationLocation: .withBottomBar(andAddressBarBottom: appSettings.currentAddressBarPosition.isBottom),
            onAction: { [weak self] in
                guard let self else { return }
                self.duckAIInputFocus.forget()
                // The iPad sidebar isn't presented, so there's no sheet to close first.
                guard self.presentedViewController != nil else {
                    self.segueToDownloads()
                    return
                }
                self.dismiss(animated: true) { self.segueToDownloads() }
            }
        )
    }
}
