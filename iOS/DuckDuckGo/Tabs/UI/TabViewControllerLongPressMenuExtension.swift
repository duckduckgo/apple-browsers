//
//  TabViewControllerLongPressMenuExtension.swift
//  DuckDuckGo
//
//  Copyright © 2018 DuckDuckGo. All rights reserved.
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

import AppExtensionTelemetry
import UIKit
import AppEnvironment
import AppStatistics
import AppTelemetry
import BrowserPrivacy
import SafariServices
import WebKit
import History
import AIChat
import Common
import FoundationExtensions
import Combine
import DesignResourcesKitIcons
import PixelKit

extension TabViewController {

    private enum LinkMenuAskDuckAIAction {
        case pageLink(UIAction)
        case linkedImage(UIAction)
    }

    static func makeLongPressAskDuckAIAction(_ action: @escaping () -> Void) -> UIAction {
        UIAction(title: UserText.actionAskAIChat, image: DesignSystemImages.Glyphs.Size16.aiChat) { _ in action() }
    }

    private func buildLinkPreviewMenu(for url: URL, withProvided providedElements: [UIMenuElement],
                                      askDuckAIAction: LinkMenuAskDuckAIAction?) -> UIMenu {
        let isFireTab = tabModel.fireTab
        let browsingModeParam = [PixelParameters.browsingMode: tabModel.pixelParamValue]
        PixelKit.fire(Pixel.Event.linkLongPressMenuShown, options: .parameters(browsingModeParam))

        var sections = [UIMenuElement]()
        var tabActions = [UIMenuElement]()

        let newTabTitle = isFireTab ? UserText.actionNewFireTabForUrl : UserText.actionNewTabForUrl
        let newTabAction = UIAction(title: newTabTitle,
                                   image: DesignSystemImages.Glyphs.Size16.add) { [weak self] _ in
            self?.onNewTabAction(url: url)
        }
        newTabAction.accessibilityIdentifier = "Browser.LinkMenu.OpenInNewTab"
        tabActions.append(newTabAction)

        tabActions.append(UIAction(title: UserText.actionNewBackgroundTabForUrl,
                                   image: DesignSystemImages.Glyphs.Size16.openIn) { [weak self] _ in
            self?.onBackgroundTabAction(url: url)
        })

        if case .pageLink(let action)? = askDuckAIAction {
            tabActions.append(action)
        }
        sections.append(UIMenu(title: "", options: .displayInline, children: tabActions))

        let fireModeCapability = FireModeCapability.create()
        if !isFireTab && fireModeCapability.isFireModeEnabled {
            let fireTabAction = UIAction(title: UserText.actionNewFireTabForUrl,
                                         image: DesignSystemImages.Glyphs.Size16.fireWindow) { [weak self] _ in
                self?.onFireTabAction(url: url)
            }
            sections.append(UIMenu(title: "", options: .displayInline, children: [fireTabAction]))
        }

        var utilityActions = [
            UIAction(title: UserText.actionCopy,
                     image: DesignSystemImages.Glyphs.Size16.copy) { [weak self] _ in
                self?.onCopyAction(forUrl: url)
            },
            UIAction(title: UserText.actionShare,
                     image: DesignSystemImages.Glyphs.Size16.shareApple) { [weak self] _ in
                guard let webView = self?.webView else { return }
                let shareSheetOrigin = CGPoint(x: webView.bounds.midX, y: 0)
                self?.onShareAction(forUrl: url, atPoint: shareSheetOrigin)
            }
        ]
        if case .linkedImage(let action)? = askDuckAIAction {
            utilityActions.insert(action, at: 1)
            imageLongPressMenu?.reportLinkedImageMenuShown(for: action)
        }
        sections.append(UIMenu(title: "", options: .displayInline, children: utilityActions))

        return UIMenu(title: url.host?.droppingWwwPrefix() ?? "", children: sections + providedElements)
    }

    func onNewTabAction(url: URL) {
        delegate?.tab(self, didRequestNewTabForFollowedLink: url, inheritingAttribution: adClickAttributionLogic.state)
    }

    private func onFireTabAction(url: URL) {
        delegate?.tab(self,
                      didRequestNewFireTabForUrl: url,
                      inheritingAttribution: adClickAttributionLogic.state)
    }

    private func onBackgroundTabAction(url: URL) {
        delegate?.tab(self, didRequestNewBackgroundTabForUrl: url, inheritingAttribution: adClickAttributionLogic.state)
    }
    
    private func onOpenAction(forUrl url: URL) {
        if let webView = webView {
            webView.load(URLRequest.userInitiated(url))
        }
    }
    
    private func onShareAction(forUrl url: URL, atPoint point: CGPoint?) {
        guard let webView = webView else { return }
        presentShareSheet(withItems: [url], fromView: webView, atPoint: point)
    }
}

extension TabViewController {

    func webView(_ webView: WKWebView, contextMenuConfigurationForElement elementInfo: WKContextMenuElementInfo,
                 completionHandler: @escaping (UIContextMenuConfiguration?) -> Void) {

        guard let url = elementInfo.linkURL else {
            completionHandler(nil)
            return
        }

        guard webView === self.webView, isLongPressAskDuckAIAvailable, let source = makeMultiTabAttachmentPage(),
              let state = source.state(), let pageURL = state.url else {
            completionHandler(makeLinkMenuConfiguration(for: url))
            return
        }

        Task { @MainActor in
            let imageAction = await imageLongPressMenu?.linkedImageAction(for: url, pageURL: pageURL)
            let preview = LongPressLinkPreview(source: source, identity: state.identity, url: pageURL,
                                               menuElementIdentifier: ObjectIdentifier(elementInfo), pixelFiring: pixelFiring)
            guard preview.isSourceCurrent else {
                completionHandler(nil)
                return
            }
            let supportsPage = imageAction == nil && isLongPressAskDuckAIAvailable && Self.isPageLink(url, from: pageURL)
            completionHandler(makeLinkMenuConfiguration(for: url, imageAction: imageAction, linkPreview: supportsPage ? preview : nil))
        }
    }

    private func makeLinkMenuConfiguration(for url: URL, imageAction: UIAction? = nil,
                                           linkPreview: LongPressLinkPreview? = nil) -> UIContextMenuConfiguration {
        longPressLinkPreview = linkPreview
        let showsPreview = appSettings.longPressPreviews
        return UIContextMenuConfiguration(identifier: nil, previewProvider: { [weak self] in
            guard let self, showsPreview else { return nil }
            let main = linkPreview == nil ? nil : self.parent as? MainViewController
            let errorPageHandler = main?.tabManager.makeSpecialErrorPageNavigationHandler() ?? self.specialErrorPageNavigationHandler
            let controller = self.buildLinkPage(for: url, isLinkAttachmentPreview: main != nil, errorPageHandler: errorPageHandler)
            linkPreview?.controller = controller
            return controller
        }, actionProvider: { [weak self] _ in
            guard let self else { return nil }
            let askDuckAIAction = imageAction.map(LinkMenuAskDuckAIAction.linkedImage) ?? linkPreview.map { preview in
                let action = preview.makeAskDuckAIAction { [weak self] in
                    self?.openChatWithLink(preview, backgroundURL: showsPreview ? nil : url)
                }
                return .pageLink(action)
            }
            // We don't use provided elements as they are not built with correct URL in case of AMP links.
            return self.buildLinkPreviewMenu(for: url, withProvided: [], askDuckAIAction: askDuckAIAction)
        })
    }

    func webView(_ webView: WKWebView, contextMenuWillPresentForElement elementInfo: WKContextMenuElementInfo) {
        guard webView === self.webView else { return }
        longPressLinkPreview?.menuWillPresent(for: ObjectIdentifier(elementInfo))
    }

    func webView(_ webView: WKWebView, contextMenuDidEndForElement elementInfo: WKContextMenuElementInfo) {
        guard webView === self.webView else { return }
        longPressLinkPreview?.menuEnded = true
        longPressLinkPreview = nil
    }

    private static func isPageLink(_ url: URL, from sourceURL: URL) -> Bool {
        guard url.isHttp || url.isHttps else { return false }
        guard url.fragment != nil else { return true }
        var source = URLComponents(url: sourceURL, resolvingAgainstBaseURL: false)
        var target = URLComponents(url: url, resolvingAgainstBaseURL: false)
        source?.fragment = nil
        target?.fragment = nil
        return target != source
    }

    private func openChatWithLink(_ preview: LongPressLinkPreview, backgroundURL: URL?) {
        guard isTabCurrentlyPresented(), preview.isSourceCurrent, isLongPressAskDuckAIAvailable,
              let main = parent as? MainViewController, !main.fireExecutor.burnInProgress, !main.clearInProgress else { return }
        let backgroundPage: TabViewController?
        if let backgroundURL {
            backgroundPage = buildLinkPage(for: backgroundURL, inBackground: true,
                                           errorPageHandler: main.tabManager.makeSpecialErrorPageNavigationHandler())
        } else {
            backgroundPage = nil
        }
        let controller = preview.controller ?? backgroundPage
        let page = controller?.makeMultiTabAttachmentPage()
        let selected = page?.state()
        main.tabManager.longPressLinkAttachmentManager.start(from: tabModel, page: controller) { [weak self, weak main] in
            defer {
                if !Task.isCancelled {
                    backgroundPage?.webView.stopLoading()
                }
            }
            guard self?.isTabCurrentlyPresented() == true, preview.isSourceCurrent else { return }
            let context: AIChatPageContextData?
            if let controller, let page, let selected {
                context = await controller.collectLongPressLinkPage(page, selected: selected)
            } else {
                context = nil
            }
            do {
                for _ in 0..<20 where !preview.menuEnded {
                    try await Task.sleep(nanoseconds: 50_000_000)
                }
            } catch {
                return
            }
            guard !Task.isCancelled, let self, let main, self.parent === main, !main.clearInProgress,
                  self.isTabCurrentlyPresented(), preview.isSourceCurrent, self.isLongPressAskDuckAIAvailable else { return }
            main.openChatWithLongPressLink(from: self, pageContext: context)
        }
    }

    private func collectLongPressLinkPage(_ page: MultiTabAttachmentPage,
                                          selected: MultiTabAttachmentPage.State) async -> AIChatPageContextData? {
        // Follow redirects while the preview is loading. Keep a preview that was already loaded when selected.
        let selectedNavigation = selected.isLoaded && !selected.isLoading ? selected.identity : nil
        func matchesSelection(_ state: MultiTabAttachmentPage.State) -> Bool {
            state.identity.webView == selected.identity.webView && !state.hasTerminatedProcess
                && (selectedNavigation == nil || state.identity == selectedNavigation)
        }

        guard let state = page.state(), matchesSelection(state) else { return nil }
        if !state.isLoaded || state.isLoading {
            let ready = page.changes.compactMap { page.state() }
                .filter { !matchesSelection($0) || ($0.isLoaded && !$0.isLoading) }.eraseToAnyPublisher()
            _ = await MultiTabAttachmentWaiter.firstValue(from: ready, timeout: 5)
        }
        guard !Task.isCancelled, let state = page.state(), matchesSelection(state), state.isLoaded, !state.isLoading, state.isAttachable,
              !hasLinkAttachmentError, let url = state.url else { return nil }
        let result = await page.collect(url) {
            page.state()?.identity == state.identity && !self.hasLinkAttachmentError
        }
        guard case .collected(let context) = result else { return nil }
        return context.withTabId(tabModel.uid)
    }

    func webView(_ webView: WKWebView, contextMenuForElement elementInfo: WKContextMenuElementInfo,
                 willCommitWithAnimator animator: UIContextMenuInteractionCommitAnimating) {
        guard let url = elementInfo.linkURL else { return }
        load(url: url)
    }

    private func buildLinkPage(for url: URL, inBackground: Bool = false, isLinkAttachmentPreview: Bool = false,
                               errorPageHandler: SpecialErrorPageManaging) -> TabViewController {
        let tab = Tab(link: Link(title: nil, url: url), fireTab: self.tabModel.fireTab)
        let tabController = TabViewController.loadFromStoryboard(
            model: tab,
            privacyConfigurationManager: privacyConfigurationManager,
            bookmarksDatabase: bookmarksDatabase,
            historyManager: historyManager,
            syncService: syncService,
            userScriptsDependencies: userScriptsDependencies,
            contentBlockingAssetsPublisher: contentBlockingAssetsPublisher,
            subscriptionDataReporter: subscriptionDataReporter,
            contextualOnboardingPresenter: contextualOnboardingPresenter,
            contextualOnboardingLogic: contextualOnboardingLogic,
            onboardingPixelReporter: onboardingPixelReporter,
            featureFlagger: featureFlagger,
            isFloatingUIFeatureEnabledForCurrentLaunch: isFloatingUIFeatureEnabledForCurrentLaunch,
            contentScopeExperimentManager: contentScopeExperimentsManager,
            textZoomCoordinator: textZoomCoordinator,
            autoconsentManagement: autoconsentManagement,
            websiteDataManager: websiteDataManager,
            fireproofing: fireproofing,
            favicons: favicons,
            tabInteractionStateSource: inBackground ? nil : tabInteractionStateSource,
            specialErrorPageNavigationHandler: errorPageHandler,
            featureDiscovery: featureDiscovery,
            keyValueStore: keyValueStore,
            daxDialogsManager: daxDialogsManager,
            aiChatSettings: aiChatSettings,
            productSurfaceTelemetry: productSurfaceTelemetry,
            privacyStats: privacyStats,
            voiceSearchHelper: voiceSearchHelper,
            darkReaderFeatureSettings: darkReaderFeatureSettings,
            autoplaySettings: autoplaySettings,
            usageContextProvider: usageContextProvider,
            adBlockingAvailability: adBlockingAvailability,
            eventHub: eventHub,
            webExtensionManagerProvider: webExtensionManagerProvider,
            sitePermissionsEnabled: isSitePermissionsEnabled)

        tabController.isLinkPreview = true
        tabController.isLinkAttachmentPreview = isLinkAttachmentPreview
        tabController.isBackgroundLinkAttachment = inBackground
        let configuration = WKWebViewConfiguration.nonPersistent()
        configuration.websiteDataStore = webView.configuration.websiteDataStore
        if inBackground {
            configuration.mediaTypesRequiringUserActionForPlayback = .all
        }
        tabModel.recordLinkPreviewDomain(for: url)
        tabController.attachWebView(configuration: configuration, andLoadRequest: URLRequest.userInitiated(url), consumeCookies: false)
        tabController.linkPreviewNavigationCancellable = tabController.webView.publisher(for: \.url)
            .sink { [weak parentTab = tabModel] url in
                parentTab?.recordLinkPreviewDomain(for: url)
            }
        tabController.loadViewIfNeeded()
        return tabController
    }

}

@MainActor
final class LongPressLinkPreview {
    weak var controller: TabViewController?
    var menuEnded = false

    private let sourceState: () -> MultiTabAttachmentPage.State?
    private let identity: MultiTabAttachmentPage.Identity
    private let url: URL
    private let menuElementIdentifier: ObjectIdentifier
    private let pixelFiring: (any PixelKitFiring)?
    private var didReportMenuPresentation = false

    init(source: MultiTabAttachmentPage, identity: MultiTabAttachmentPage.Identity, url: URL,
         menuElementIdentifier: ObjectIdentifier, pixelFiring: (any PixelKitFiring)?) {
        self.sourceState = source.state
        self.identity = identity
        self.url = url
        self.menuElementIdentifier = menuElementIdentifier
        self.pixelFiring = pixelFiring
    }

    func menuWillPresent(for elementIdentifier: ObjectIdentifier) {
        guard elementIdentifier == menuElementIdentifier, !didReportMenuPresentation else { return }
        didReportMenuPresentation = true
        pixelFiring?.fire(LinkLongPressAskDuckAIPixel.shown, frequency: .standard)
    }

    func makeAskDuckAIAction(_ action: @escaping () -> Void) -> UIAction {
        TabViewController.makeLongPressAskDuckAIAction { [pixelFiring] in
            pixelFiring?.fire(LinkLongPressAskDuckAIPixel.clicked, frequency: .standard)
            action()
        }
    }

    var isSourceCurrent: Bool {
        guard let state = sourceState(), !state.hasTerminatedProcess else { return false }
        return state.identity == identity && state.url == url
    }
}

private enum LinkLongPressAskDuckAIPixel: String, PixelKit.Event {
    case shown = "link_long_press_ask_duck_ai_shown"
    case clicked = "link_long_press_ask_duck_ai_clicked"

    var name: String { rawValue }
    var parameters: [String: String]? { nil }
    var standardParameters: [PixelKitStandardParameter]? { nil }
}
