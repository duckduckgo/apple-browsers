//
//  AIChatTranslator.swift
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

import Foundation

import AIChat
import BrowserServicesKit
import Common
import PixelKit
import PrivacyConfig
import WebKit

/// This struct represents an object that's consumed by `AIChatTranslating` protocol and used to perform text translation.
struct AIChatTextTranslationRequest: Equatable {
    /// The text to be translated
    let text: String

    /// The URL of the website where the text for translation was selected
    let websiteURL: URL?

    /// The title of the website where the text for translation was selected
    let websiteTitle: String?

    /// The eTLD of the website's URL where the text for translation was selected
    let websiteTLD: String?

    /// Source language of the selected text based on element or document `lang` attribute
    let sourceLanguage: String?

    /// The source of the translate action
    let source: AIChatSelectionActionSource
}

extension AIChatTextTranslationRequest {

    /// Builds a request for `text` selected in `webView`, reading the site's eTLD and the selection's language.
    @MainActor
    static func make(text: String, in webView: WKWebView?, tld: TLD, source: AIChatSelectionActionSource) async -> AIChatTextTranslationRequest {
        let sourceLanguage: String? = await webView?.currentSelectionLanguage

        return AIChatTextTranslationRequest(text: text,
                                            websiteURL: webView?.url,
                                            websiteTitle: webView?.title,
                                            websiteTLD: websiteTLD(for: webView?.url, tld: tld),
                                            sourceLanguage: sourceLanguage,
                                            source: source)
    }

    static func websiteTLD(for url: URL?, tld: TLD) -> String? {
        tld.eTLD(forStringURL: url?.absoluteString ?? "").map { "." + $0 }
    }
}

/// This protocol describes APIs for translation in AI Chat.
@MainActor
protocol AIChatTranslating {

    /// Handle text translation into the user's language.
    func translate(_ request: AIChatTextTranslationRequest)

    /// Handle text translation into `targetLanguage`, a BCP 47 tag the user picked.
    func translate(_ request: AIChatTextTranslationRequest, into targetLanguage: String)

    /// Translate and summarize the current page into the user's language.
    func translateCurrentPage() async
}

final class AIChatTranslator: AIChatTranslating {

    private let aiChatMenuConfig: AIChatMenuVisibilityConfigurable
    private let aiChatCoordinator: AIChatCoordinating
    private let aiChatTabOpener: AIChatTabOpening
    private let pixelFiring: PixelFiring?
    private let currentPageContextProvider: () -> PageContextProtocol?
    private let currentTabProvider: @MainActor () -> Tab?
    private let pageContentExtractor: @MainActor (Tab) async -> AIChatPageContextData?
    private let featureFlagger: FeatureFlagger
    private let translatePrompt: (_ targetLanguage: String) -> String
    private let aiChatConversationSourceHandler: AIChatConversationSourceHandler

    init(
        aiChatMenuConfig: AIChatMenuVisibilityConfigurable,
        aiChatCoordinator: AIChatCoordinating,
        aiChatTabOpener: AIChatTabOpening,
        pixelFiring: PixelFiring?,
        currentPageContextProvider: @escaping () -> PageContextProtocol?,
        currentTabProvider: @escaping @MainActor () -> Tab?,
        pageContentExtractor: @escaping @MainActor (Tab) async -> AIChatPageContextData?,
        featureFlagger: FeatureFlagger,
        translatePrompt: @escaping (_ targetLanguage: String) -> String,
        aiChatConversationSourceHandler: AIChatConversationSourceHandler = Application.appDelegate.aiChatConversationSourceHandler
    ) {
        self.aiChatMenuConfig = aiChatMenuConfig
        self.aiChatCoordinator = aiChatCoordinator
        self.aiChatTabOpener = aiChatTabOpener
        self.pixelFiring = pixelFiring
        self.currentPageContextProvider = currentPageContextProvider
        self.currentTabProvider = currentTabProvider
        self.pageContentExtractor = pageContentExtractor
        self.featureFlagger = featureFlagger
        self.translatePrompt = translatePrompt
        self.aiChatConversationSourceHandler = aiChatConversationSourceHandler
    }

    /// This function performs text translation for the provided `request`.
    ///
    /// Depending on AI Chat sidebar feature availability and on the sidebar settings,
    /// translation will happen either in a tab sidebar or in a new tab.
    @MainActor
    func translate(_ request: AIChatTextTranslationRequest) {
        translate(request, into: Self.userLanguage())
    }

    @MainActor
    func translate(_ request: AIChatTextTranslationRequest, into targetLanguage: String) {
        guard aiChatMenuConfig.shouldDisplayTranslationMenuItem else {
            return
        }

        // As on Windows, the flag decides the payload here, so every entry point switches together.
        let prompt = featureFlagger.isFeatureOn(.aiChatSidebarSkills)
            ? AIChatNativePrompt.selectionQueryPrompt(translatePrompt(targetLanguage), text: request.text, url: request.websiteURL,
                                                      pageContext: currentPageContextProvider())
            : AIChatNativePrompt.translationPrompt(request.text,
                                                   url: request.websiteURL,
                                                   title: request.websiteTitle,
                                                   sourceTLD: request.websiteTLD,
                                                   sourceLanguage: request.sourceLanguage,
                                                   targetLanguage: targetLanguage)
        pixelFiring?.fire(AIChatPixel.aiChatTranslateText(source: .init(request.source)), frequency: .dailyAndStandard)
        revealTranslation(prompt)
    }

    /// Opens Duck.ai for the current tab with the page attached and auto-submits a request to
    /// translate and summarize it into the user's language.
    @MainActor
    func translateCurrentPage() async {
        guard aiChatMenuConfig.shouldDisplayTranslationMenuItem,
              let tab = currentTabProvider(),
              case .url(let url, _, _) = tab.content,
              let pageContext = currentPageContextProvider(),
              pageContext.isPageAttachable(at: url) else {
            return
        }
        // Reading the page is async: drop it if the user moved to another tab or page meanwhile,
        // since the prompt goes to whichever tab is current. The page read is checked too, as the
        // web view can still hold the previous document.
        guard let page = await pageContentExtractor(tab), page.hasAttachedPage,
              currentTabProvider() === tab, tab.url == url,
              let pageURL = URL(string: page.url), pageContext.isPageAttachable(at: pageURL) else {
            return
        }

        let prompt = AIChatNativePrompt.queryPrompt(Self.pageTranslationQuery(targetLanguage: Self.userLanguage()),
                                                    autoSubmit: true,
                                                    pageContext: .single(page))
        pixelFiring?.fire(AIChatPixel.aiChatTranslateText(source: .translateOffer), frequency: .dailyAndStandard)
        revealTranslation(prompt, source: .translateOffer)
    }

    /// Sent to the model rather than shown in the UI, so it stays in English.
    static func pageTranslationQuery(targetLanguage: String) -> String {
        // Unlike Locale.Language, this exists before macOS 13 and keeps only the parts the identifier spells out, so no script is inferred.
        let components = Locale.components(fromIdentifier: targetLanguage.replacingOccurrences(of: "-", with: "_"))
        let withoutRegion = [components[NSLocale.Key.languageCode.rawValue], components[NSLocale.Key.scriptCode.rawValue]]
            .compactMap { $0 }
            .joined(separator: "-")
        let languageName = Locale(identifier: "en").localizedString(forIdentifier: withoutRegion) ?? targetLanguage
        return "Translate this page into \(languageName) and summarize it."
    }

    @MainActor
    private func revealTranslation(_ prompt: AIChatNativePrompt, source: AIChatSidebarOpenSource = .translation) {
        if !aiChatCoordinator.isChatPresentedForCurrentTab() {
            pixelFiring?.fire(
                AIChatPixel.aiChatSidebarOpened(
                    source: source,
                    shouldAutomaticallySendPageContext: aiChatMenuConfig.shouldAutomaticallySendPageContextTelemetryValue,
                    minutesSinceSidebarHidden: aiChatCoordinator.sidebarHiddenAtForCurrentTab()?.minutesSinceNow()
                ),
                frequency: .dailyAndStandard
            )
            aiChatConversationSourceHandler.setData(.contextualTranslate)
        }
        // The prompt carries its own context (selection or page), so the input must not also auto-attach the page.
        currentPageContextProvider()?.suppressAutoPageContextForSelectionAction()
        aiChatCoordinator.revealChat(for: prompt)
    }

    /// The user's language as a BCP 47 tag: the one Duck.ai translates into unless the user picks another.
    static func userLanguage() -> String {
        Locale.preferredLanguages.first ?? Locale.current.identifier.replacingOccurrences(of: "_", with: "-")
    }
}
