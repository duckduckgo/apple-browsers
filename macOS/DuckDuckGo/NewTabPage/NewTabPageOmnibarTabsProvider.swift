//
//  NewTabPageOmnibarTabsProvider.swift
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

import AIChat
import AppKit
import FeatureFlags_macOS
import NewTabPage
import PrivacyConfig
import WebKit

/// Backs the NTP omnibar's attach-tabs picker. Sources tabs across windows (excluding Fire Windows)
/// via the shared `AIChatTabPickerSource` and extracts page content via
/// `AIChatUserScriptHandler.extractPageContext`, matching the Duck.ai sidebar and address-bar pickers.
final class NewTabPageOmnibarTabsProvider: NewTabPageOmnibarTabsProviding {

    private let windowControllersManager: WindowControllersManagerProtocol
    private let featureFlagger: FeatureFlagger

    init(windowControllersManager: WindowControllersManagerProtocol, featureFlagger: FeatureFlagger) {
        self.windowControllersManager = windowControllersManager
        self.featureFlagger = featureFlagger
    }

    @MainActor
    func openTabs(requestingWebView: WKWebView?) async -> [NewTabPageDataModel.OmnibarTabMetadata] {
        guard let origin = AIChatTabPickerSource.originTabCollectionViewModel(for: requestingWebView, in: windowControllersManager) else {
            return []
        }
        let currentTabId = origin.selectedTabViewModel?.tab.uuid

        let faviconManager = NSApp.delegateTyped.faviconManager
        return AIChatTabPickerSource.attachableTabs(forOrigin: origin, in: windowControllersManager).compactMap { tab in
            guard case .url(let url, _, _) = tab.content else { return nil }
            guard tab.uuid != currentTabId else { return nil }

            let favicon: NewTabPageDataModel.OmnibarTabFavicon?
            if let image = faviconManager.getCachedFavicon(for: url, sizeCategory: .small)?.image,
               let base64 = image.base64PNGDataURL {
                favicon = NewTabPageDataModel.OmnibarTabFavicon(src: base64, maxAvailableSize: Int(Favicon.SizeCategory.small.rawValue))
            } else {
                favicon = nil
            }

            return NewTabPageDataModel.OmnibarTabMetadata(
                tabId: tab.uuid,
                title: Self.displayTitle(tab.title, url: url),
                url: url.absoluteString,
                favicon: favicon
            )
        }
    }

    /// A PDF tab's title is empty, not nil, and a `file://` URL has no host. Same fallback as the address bar's tab picker.
    static func displayTitle(_ title: String?, url: URL) -> String {
        guard let title, !title.isEmpty else { return url.host ?? url.absoluteString }
        return title
    }

    @MainActor
    func tabContent(tabId: String, requestingWebView: WKWebView?) async -> NewTabPageDataModel.OmnibarGetTabContentResponse {
        // Wakes the tab if it's suspended so its content can be extracted instead of being dropped.
        guard let origin = AIChatTabPickerSource.originTabCollectionViewModel(for: requestingWebView, in: windowControllersManager) else {
            return NewTabPageDataModel.OmnibarGetTabContentResponse(pageContext: nil)
        }
        let read = await AIChatUserScriptHandler.readPageContext(forTabId: tabId, origin: origin, in: windowControllersManager)
        return Self.response(for: read, tabId: tabId, reportsErrors: featureFlagger.isFeatureOn(.aiChatPageContextErrors))
    }

    /// With errors off the reply stays as before: a PDF over the limit replies nothing, an empty read its empty context.
    static func response(for read: AIChatPageContextRead, tabId: String, reportsErrors: Bool) -> NewTabPageDataModel.OmnibarGetTabContentResponse {
        // A too-large document has no bytes, so the page gets the error or nothing, never an empty PDF.
        if case .tooLarge = read {
            return NewTabPageDataModel.OmnibarGetTabContentResponse(pageContext: nil, error: reportsErrors ? .fileTooLarge : nil)
        }
        // An empty read isn't an attached page: the page would draw a chip for it.
        guard let pageContext = read.pageContext, !reportsErrors || pageContext.hasAttachedPage else {
            return NewTabPageDataModel.OmnibarGetTabContentResponse(pageContext: nil)
        }
        return NewTabPageDataModel.OmnibarGetTabContentResponse(pageContext: NewTabPageDataModel.OmnibarPageContext(
            tabId: tabId,
            title: pageContext.title,
            url: pageContext.url,
            favicon: pageContext.favicon.first.map { NewTabPageDataModel.OmnibarTabFavicon(src: $0.href) },
            content: pageContext.content,
            truncated: pageContext.truncated,
            fullContentLength: pageContext.fullContentLength,
            mimeType: pageContext.mimeType,
            data: pageContext.data
        ))
    }
}
