//
//  AIChatContextualWebViewController.swift
//  DuckDuckGo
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
import BrowserServicesKit
import Combine
import Common
import FoundationExtensions
import Core
import os.log
import PixelKit
import PrivacyConfig
import UIKit
import UserScript
import WebKit

// MARK: - Delegate Protocol

protocol AIChatContextualWebViewControllerDelegate: AnyObject {
    func contextualWebViewController(_ viewController: AIChatContextualWebViewController, didRequestToLoad url: URL)
    func contextualWebViewController(_ viewController: AIChatContextualWebViewController, didUpdateContextualChatURL url: URL?)
    func contextualWebViewController(_ viewController: AIChatContextualWebViewController, didRequestOpenDownloadWithFileName fileName: String)
    func contextualWebViewController(_ viewController: AIChatContextualWebViewController, didPersistChatWithID chatID: String)
}

final class AIChatContextualWebViewController: UIViewController {

    private struct PendingRichPrompt {
        let prompt: String
        let attachments: AIChatPromptAttachments
        let modelId: String?
        let tools: [AIChatRAGTool]?
        let pageContext: AIChatPageContextData?
        let reasoningEffort: AIChatReasoningEffort?
        let tabAttachmentRequest: MultiTabAttachmentRequest?
        let termsAccepted: Bool
        let suggestionId: String?
    }

    // MARK: - Properties

    weak var browserToolsOwner: Tab?
    var browserToolsService: AIChatBrowserToolsService?
    var browserToolsPermissionPresenter: (any AIChatNativePermissionPresenting)?

    var browserToolScopeFactory: (@MainActor () -> BrowserToolScope?)?
    private weak var browserToolsScript: AIChatUserScript?
    weak var delegate: AIChatContextualWebViewControllerDelegate?

    private let aiChatSettings: AIChatSettingsProvider
    private let privacyConfigurationManager: PrivacyConfigurationManaging
    private let contentBlockingAssetsPublisher: AnyPublisher<ContentBlockingUpdating.NewContent, Never>
    private let featureDiscovery: FeatureDiscovery
    private let featureFlagger: FeatureFlagger
    private let unifiedToggleInputFeature: UnifiedToggleInputFeatureProviding
    private let isFireTab: Bool
    private let duckAiFireModeStorageHandler: DuckAiNativeStorageHandling?
    private let usageContextProvider: UsageContextProviding
    private var downloadHandler: DownloadHandling
    private let pixelHandler: AIChatContextualModePixelFiring
    private let debugSettings: AIChatDebugSettingsHandling
    private let userAgentManager: UserAgentManaging
    private let utiHostInstaller: ((AIChatContextualWebViewController) -> AIChatContextualUTIHost?)?
    private var utiHost: AIChatContextualUTIHost?
    private var promptFlowReporter: ContextualDuckAIPromptFlowReporting?
    private var chatPersistenceCancellable: AnyCancellable?
    private var webViewBottomConstraint: NSLayoutConstraint?
    private weak var floatingInputView: UIView?
    private var floatingInputObscuredHeight: CGFloat = 0

    private(set) var aiChatContentHandler: AIChatContentHandling
    private(set) weak var aiChatUserScript: AIChatUserScript?

    /// Passthrough delegate for the content handler. Set this to receive navigation callbacks.
    var aiChatContentHandlingDelegate: AIChatContentHandlingDelegate? {
        get { aiChatContentHandler.delegate }
        set { aiChatContentHandler.delegate = newValue }
    }

    private var pendingPrompt: String?
    /// Page context bundled with a pending prompt submission (consumed together in `submitPromptNow`).
    private var pendingPageContext: AIChatPageContextData?
    private var pendingTermsAccepted = false
    private var pendingSuggestionId: String?
    private var pendingRichPrompt: PendingRichPrompt?
    /// Set only while `submitting(suggestionId:)` runs. A prompt that's queued keeps the id it was submitted with.
    private var suggestionIdForSubmission: String?
    /// Selections as they were when a queued prompt was submitted, so editing chips while the frontend
    /// loads cannot change what that prompt carries.
    private var pendingSelections: [AIChatSelectionContextData]?
    private var selectionsProvider: (() -> [AIChatSelectionContextData])?
    /// Standalone page context for the "Attach Page Content" chip, buffered when WebView isn't ready yet.
    private var pendingChipContext: AIChatPageContextData?
    private var hasPendingChipContext = false
    /// Set to true when WKWebView finishes loading HTML (`didFinish` navigation). Does not guarantee the frontend JS app is ready.
    private var isPageReady = false
    private var isContentHandlerReady = false
    /// The Duck.ai initialization handshake is signaled by `getAIChatPageContext`.
    private let frontendReadinessGate = AIChatFrontendReadinessGate()
    /// The frontend counts too: the page finishes navigating before the chat app starts listening, and
    /// anything dispatched into that gap is dropped. Early prompts queue until `markFrontendAsReady()`.
    private var canDeliverPrompt: Bool {
        isPageReady && isContentHandlerReady && frontendReadinessGate.isReady
    }
    private var urlObservation: NSKeyValueObservation?
    private var lastContextualChatURL: URL?

    /// URL to load on viewDidLoad instead of the default AI chat URL (for cold restore).
    var initialURL: URL?

    /// Places prototype: reads the chat's title and the opening of its last answer from the page.
    func readPlacesChatPreview(_ completion: @escaping (_ title: String?, _ snippet: String?) -> Void) {
        let script = """
        (() => {
          const texts = Array.from(document.querySelectorAll('main p, main li'))
            .map(e => e.innerText.trim())
            .filter(t => t.length > 12 && !t.endsWith('?') && !t.startsWith('Page content from'));
          return [document.title, texts.slice(-6).slice(0, 2).join(' · ')];
        })()
        """
        webView.evaluateJavaScript(script) { result, _ in
            let values = result as? [String]
            completion(values?.first, values?.last)
        }
    }

    // MARK: - UI Components

    private lazy var webView: WebView = {
        let webView = WebView(frame: .zero, configuration: createWebViewConfiguration())
        webView.isOpaque = false
        webView.backgroundColor = .systemBackground
        webView.customUserAgent = userAgentManager.userAgent(isDesktop: false, url: aiChatSettings.aiChatURL)
        webView.navigationDelegate = self
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.setInputAccessoryViewHidden(true)
        if #available(iOS 16.4, *) {
            #if DEBUG
            webView.isInspectable = true
            #else
            webView.isInspectable = AppUserDefaults().inspectableWebViewEnabled
            #endif
        }
        return webView
    }()

    private lazy var loadingView: UIActivityIndicatorView = {
        let view = UIActivityIndicatorView(style: .large)
        view.color = .label
        view.translatesAutoresizingMaskIntoConstraints = false
        view.hidesWhenStopped = true
        return view
    }()

    // MARK: - Initialization

    /// Initialize the web view controller.
    /// - Parameters:
    ///   - aiChatSettings: AI chat settings provider
    ///   - privacyConfigurationManager: Privacy configuration manager
    ///   - contentBlockingAssetsPublisher: Content blocking assets publisher
    ///   - featureDiscovery: Feature discovery
    ///   - featureFlagger: Feature flagger
    ///   - isFireTab: Whether the web view should operate in fire (ephemeral) mode
    ///   - downloadHandler: Download handler for managing file downloads
    ///   - getPageContext: Closure to get page context (used by ContentHandler for JS getAIChatPageContext requests)
    ///   - pixelHandler: Pixel handler for contextual mode analytics
    init(aiChatSettings: AIChatSettingsProvider,
         privacyConfigurationManager: PrivacyConfigurationManaging,
         contentBlockingAssetsPublisher: AnyPublisher<ContentBlockingUpdating.NewContent, Never>,
         featureDiscovery: FeatureDiscovery,
         featureFlagger: FeatureFlagger,
         unifiedToggleInputFeature: UnifiedToggleInputFeatureProviding = UnifiedToggleInputFeature(),
         isFireTab: Bool = false,
         duckAiFireModeStorageHandler: DuckAiNativeStorageHandling? = nil,
         usageContextProvider: UsageContextProviding,
         downloadHandler: DownloadHandling,
         getPageContext: PageContextAsyncProvider?,
         pixelHandler: AIChatContextualModePixelFiring,
         debugSettings: AIChatDebugSettingsHandling = AIChatDebugSettings(),
         userAgentManager: UserAgentManaging = DefaultUserAgentManager.shared,
         onboardingActivationRecorder: SubscriptionOnboardingActivationRecording,
         onboardingExperimentMetricStore: SubscriptionOnboardingExperimentMetricStoring,
         utiHostInstaller: ((AIChatContextualWebViewController) -> AIChatContextualUTIHost?)? = nil) {
        self.aiChatSettings = aiChatSettings
        self.privacyConfigurationManager = privacyConfigurationManager
        self.contentBlockingAssetsPublisher = contentBlockingAssetsPublisher
        self.featureDiscovery = featureDiscovery
        self.featureFlagger = featureFlagger
        self.unifiedToggleInputFeature = unifiedToggleInputFeature
        self.isFireTab = isFireTab
        self.duckAiFireModeStorageHandler = duckAiFireModeStorageHandler
        self.usageContextProvider = usageContextProvider
        self.downloadHandler = downloadHandler
        self.pixelHandler = pixelHandler
        self.debugSettings = debugSettings
        self.userAgentManager = userAgentManager
        self.utiHostInstaller = utiHostInstaller

        let productSurfaceTelemetry = PixelProductSurfaceTelemetry(featureFlagger: featureFlagger, pixelFiring: PixelKit.shared)
        self.aiChatContentHandler = AIChatContentHandler(
            aiChatSettings: aiChatSettings,
            pixelMetricHandler: AIChatPixelMetricHandler(promptContextProvider: ContextualChatPromptPixelContext(),
                                                         usageContextProvider: usageContextProvider),
            featureDiscovery: featureDiscovery,
            productSurfaceTelemetry: productSurfaceTelemetry,
            onboardingActivationRecorder: onboardingActivationRecorder,
            onboardingExperimentMetricStore: onboardingExperimentMetricStore,
            unifiedToggleInputFeature: unifiedToggleInputFeature,
            debugSettings: debugSettings,
            getPageContext: getPageContext
        )

        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        Logger.aiChat.debug("[ContextualWebVC] viewDidLoad - initialURL: \(self.initialURL?.shortDescription ?? "nil")")
        setupUI()
        if shouldInstallUTIHost, let utiHostInstaller {
            utiHost = utiHostInstaller(self)
        }
        promptFlowReporter = utiHost ?? makeStandalonePromptFlowReporter()
        aiChatContentHandler.fireAIChatTelemetry()
        setupURLObservation()
        setupDownloadHandler()
        if let url = initialURL {
            Logger.aiChat.debug("[ContextualWebVC] Loading initialURL: \(url.shortDescription)")
            loadChatURL(url)
        } else {
            Logger.aiChat.debug("[ContextualWebVC] No initialURL, loading default AI chat")
            loadAIChat()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateFloatingInputInset()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if (parent as? AIChatContextualSheetViewController)?.isChangingSurface == true,
           browserToolsPermissionPresenter?.preservesPermissionOnSurfaceChange == true {
            return
        }
        if browserToolsPermissionPresenter?.isPresentingPermission != true || parent?.isBeingDismissed == true || isMovingFromParent {
            browserToolsWillLeaveScreen()
        }
    }

    deinit {
        let browserToolsScript = browserToolsScript
        let request = pendingRichPrompt?.tabAttachmentRequest
        let contentHandler = aiChatContentHandler
        Task { @MainActor in
            browserToolsScript?.detachBrowserTools()
            request?.cancel()
            contentHandler.cancelPendingTabContextSubmission()
        }
        urlObservation?.invalidate()
    }

    // MARK: - Public Methods

    /// Tags the prompts submitted inside `submit` with the suggestion chip they came from.
    /// A prompt that's queued until the page is ready keeps the id and is delivered with it.
    func submitting(suggestionId: String, _ submit: () -> Void) {
        suggestionIdForSubmission = suggestionId
        defer { suggestionIdForSubmission = nil }
        deliver(suggestionId: suggestionId, submit)
    }

    /// The user script reads the id during the call that sends the prompt, so a prompt that goes out
    /// later has to be sent inside the same kind of scope.
    private func deliver(suggestionId: String?, _ send: () -> Void) {
        guard let suggestionId, let aiChatUserScript else {
            send()
            return
        }
        aiChatUserScript.submitting(suggestionId: suggestionId, send)
    }

    /// Queues prompt if web view not ready yet; otherwise submits immediately.
    /// `suggestionId` is for a caller that can't submit inside `submitting(suggestionId:)`.
    func submitPrompt(_ prompt: String, pageContext: AIChatPageContextData? = nil, termsAccepted: Bool = false, suggestionId: String? = nil) {
        Logger.aiChat.debug("[ContextualWebVC] submitPrompt called - isPageReady: \(self.isPageReady), isContentHandlerReady: \(self.isContentHandlerReady)")
        let suggestionId = suggestionId ?? suggestionIdForSubmission
        if pageContext != nil {
            utiHost?.notifyPromptDelivered()
        }
        if canDeliverPrompt {
            Logger.aiChat.debug("[ContextualWebVC] Submitting prompt immediately")
            let didSendBridgeMessage = aiChatContentHandler.canDispatchBridgeMessages
            deliver(suggestionId: suggestionId) {
                aiChatContentHandler.submitPrompt(prompt, pageContext: pageContext, termsAccepted: termsAccepted)
            }
            utiHost?.promptDeliveryUpdated(wasQueued: false, didSendBridgeMessage: didSendBridgeMessage)
        } else {
            Logger.aiChat.debug("[ContextualWebVC] Queuing prompt as pending")
            utiHost?.promptDeliveryUpdated(wasQueued: true, didSendBridgeMessage: nil)
            pendingPrompt = prompt
            pendingPageContext = pageContext
            pendingTermsAccepted = termsAccepted
            pendingSuggestionId = suggestionId
            pendingSelections = selectionsProvider?()
        }
    }

    func submitPrompt(_ prompt: String,
                      attachments: AIChatPromptAttachments,
                      modelId: String?,
                      tools: [AIChatRAGTool]?,
                      pageContext: AIChatPageContextData? = nil,
                      reasoningEffort: AIChatReasoningEffort?,
                      tabAttachmentRequest: MultiTabAttachmentRequest? = nil,
                      termsAccepted: Bool = false) {
        Logger.aiChat.debug("[ContextualWebVC] submit rich prompt called - isPageReady: \(self.isPageReady), isContentHandlerReady: \(self.isContentHandlerReady)")
        let suggestionId = suggestionIdForSubmission
        if canDeliverPrompt {
            deliver(suggestionId: suggestionId) {
                aiChatContentHandler.submitPrompt(prompt, attachments: attachments, modelId: modelId, tools: tools,
                                                 pageContext: pageContext, reasoningEffort: reasoningEffort,
                                                 tabAttachmentRequest: tabAttachmentRequest, termsAccepted: termsAccepted,
                                                 onPromptDispatched: { [weak self] in
                    self?.utiHost?.promptDeliveryUpdated(wasQueued: false, didSendBridgeMessage: true)
                })
            }
        } else {
            utiHost?.promptDeliveryUpdated(wasQueued: true, didSendBridgeMessage: nil)
            pendingRichPrompt?.tabAttachmentRequest?.cancel()
            pendingRichPrompt = PendingRichPrompt(prompt: prompt,
                                                  attachments: attachments,
                                                  modelId: modelId,
                                                  tools: tools,
                                                  pageContext: pageContext,
                                                  reasoningEffort: reasoningEffort,
                                                  tabAttachmentRequest: tabAttachmentRequest,
                                                  termsAccepted: termsAccepted,
                                                  suggestionId: suggestionId)
            pendingSelections = selectionsProvider?()
            pendingPrompt = nil
            pendingPageContext = nil
            pendingTermsAccepted = false
            pendingSuggestionId = nil
        }
    }

    func waitUntilFrontendReady(timeout: TimeInterval) async -> Bool {
        await frontendReadinessGate.waitUntilReady(timeout: timeout)
    }

    /// Called by the delegate chain when the Frontend requests content, indicating it has initialized.
    func markFrontendAsReady() {
        frontendReadinessGate.markReady()
        submitPendingIfReady()
    }

    func cancelPendingTabAttachmentPrompt() {
        if let request = pendingRichPrompt?.tabAttachmentRequest {
            request.cancel()
            pendingRichPrompt = nil
            pendingSelections = nil
        }
        aiChatContentHandler.cancelPendingTabContextSubmission()
    }

    func startNewChat() {
        cancelPendingTabAttachmentPrompt()
        Task { @MainActor in
            await aiChatContentHandler.submitStartChatAction()
        }
    }

    func pushPageContext(_ context: AIChatPageContextData?) {
        if isPageReady && isContentHandlerReady {
            hasPendingChipContext = false
            pendingChipContext = nil
            aiChatContentHandler.submitPageContext(context)
        } else {
            hasPendingChipContext = true
            pendingChipContext = context
        }
    }

    func setAttachedSelectionsProvider(_ provider: (() -> [AIChatSelectionContextData])?) {
        selectionsProvider = provider
        aiChatContentHandler.setAttachedSelectionsProvider { [weak self] in
            guard let self else { return [] }
            return self.pendingSelections ?? self.selectionsProvider?() ?? []
        }
    }

    func setAttachedSelectionsConsumedHandler(_ handler: (([String]) -> Void)?) {
        aiChatContentHandler.setAttachedSelectionsConsumedHandler(handler)
    }

    func reload() {
        cancelPendingTabAttachmentPrompt()
        isPageReady = false
        isContentHandlerReady = false
        frontendReadinessGate.reset()
        webView.reload()
    }

    /// Re-anchors the web view's bottom edge so it doesn't render under any subview installed below it (e.g. native UTI).
    func anchorWebViewBottom(to anchor: NSLayoutYAxisAnchor) {
        webViewBottomConstraint?.isActive = false
        let newConstraint = webView.bottomAnchor.constraint(equalTo: anchor)
        newConstraint.isActive = true
        webViewBottomConstraint = newConstraint
    }

    func setFloatingInputView(_ inputView: UIView) {
        if floatingInputView === inputView {
            updateFloatingInputInset()
            return
        }
        floatingInputView = inputView
        if #available(iOS 26, *) {
            let color = UIColor(singleUseColor: .duckAIWebViewBackground)
            view.backgroundColor = color
            webView.backgroundColor = color
            webView.scrollView.backgroundColor = color
            webView.underPageBackgroundColor = color
            webView.isOpaque = false
            webView.scrollView.bottomEdgeEffect.isHidden = true
        }
        view.setNeedsLayout()
    }

    private func updateFloatingInputInset() {
        guard #available(iOS 26, *), let floatingInputView else { return }
        let top = floatingInputView.convert(.zero, to: view).y
        let height = max(0, view.bounds.maxY - top)
        guard height != floatingInputObscuredHeight else { return }
        floatingInputObscuredHeight = height
        let insets = UIEdgeInsets(top: 0, left: 0, bottom: height, right: 0)
        if webView.responds(to: #selector(setter: WKWebView.obscuredContentInsets)) {
            webView.obscuredContentInsets = insets
        }
        DuckAIChatScrollInsetStyler.apply(insets, to: webView)
    }

    func loadChatURL(_ url: URL) {
        cancelPendingTabAttachmentPrompt()
        let urlToLoad = chatURLForLoading(url)
        Logger.aiChat.debug("[ContextualWebVC] loadChatURL - resetting page ready flag and loading: \(urlToLoad.shortDescription)")
        isPageReady = false
        frontendReadinessGate.reset()
        pendingPrompt = nil
        pendingPageContext = nil
        pendingTermsAccepted = false
        pendingSuggestionId = nil
        pendingRichPrompt = nil
        pendingSelections = nil
        hasPendingChipContext = false
        pendingChipContext = nil
        loadingView.startAnimating()
        webView.load(URLRequest(url: urlToLoad))
    }

    func loadDefaultChatURL() {
        loadChatURL(defaultChatURL)
    }

    func chatURLForLoading(_ url: URL) -> URL {
        AIChatURLParameters.updatingNativeInputURL(
            from: url,
            isNativeInputAvailable: unifiedToggleInputFeature.isAvailable,
            isSupportedURL: url.isDuckAIURL || debugSettings.matchesCustomURL(url)
        )
    }

    // MARK: - Private Methods

    private func setupUI() {
        view.backgroundColor = .systemBackground

        view.addSubview(webView)
        view.addSubview(loadingView)

        let webViewBottom = webView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        webViewBottomConstraint = webViewBottom

        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webViewBottom,

            loadingView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            loadingView.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    private func createWebViewConfiguration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration.persistent(fireMode: isFireTab)
        let userContentController = UserContentController(
            assetsPublisher: contentBlockingAssetsPublisher,
            privacyConfigurationManager: privacyConfigurationManager
        )
        userContentController.delegate = self
        configuration.userContentController = userContentController
        return configuration
    }

    private func loadAIChat() {
        loadChatURL(defaultChatURL)
    }

    private var shouldInstallUTIHost: Bool {
        unifiedToggleInputFeature.isAvailable && utiHostInstaller != nil
    }

    private var defaultChatURL: URL {
        aiChatSettings.aiChatURL.addingOrReplacing(URLQueryItem(name: "placement", value: "sidebar"))
    }

    private func setupDownloadHandler() {
        downloadHandler.onDownloadComplete = { [weak self] result in
            guard let self = self else { return }

            switch result {
            case .success(let filename):
                self.view.showDownloadCompletionToast(for: filename) { [weak self] in
                    guard let self = self else { return }
                    self.delegate?.contextualWebViewController(self, didRequestOpenDownloadWithFileName: filename)
                }

            case .failure:
                self.view.showDownloadFailedToast()
            }
        }
    }

    /// Handles edge case where user submits or pushes context before preloaded web view is fully ready.
    private func submitPendingIfReady() {
        Logger.aiChat.debug("[ContextualWebVC] submitPendingIfReady - pendingPrompt: \(self.pendingPrompt != nil), pendingRichPrompt: \(self.pendingRichPrompt != nil), hasPendingChipContext: \(self.hasPendingChipContext), isPageReady: \(self.isPageReady), isContentHandlerReady: \(self.isContentHandlerReady), isFrontendReady: \(self.frontendReadinessGate.isReady)")
        guard canDeliverPrompt else { return }

        if let richPrompt = pendingRichPrompt {
            pendingRichPrompt = nil
            submitPromptNow(richPrompt)
            pendingSelections = nil
        } else if let prompt = pendingPrompt {
            let pageContext = pendingPageContext
            let termsAccepted = pendingTermsAccepted
            let suggestionId = pendingSuggestionId
            pendingPrompt = nil
            pendingPageContext = nil
            pendingTermsAccepted = false
            pendingSuggestionId = nil
            submitPromptNow(prompt, pageContext: pageContext, termsAccepted: termsAccepted, suggestionId: suggestionId)
            pendingSelections = nil
        }

        if hasPendingChipContext {
            let context = pendingChipContext
            hasPendingChipContext = false
            pendingChipContext = nil
            aiChatContentHandler.submitPageContext(context)
        }
    }

    private func submitPromptNow(_ prompt: String, pageContext: AIChatPageContextData?, termsAccepted: Bool, suggestionId: String?) {
        Logger.aiChat.debug("[ContextualWebVC] Submitting pending prompt now")
        let didSendBridgeMessage = aiChatContentHandler.canDispatchBridgeMessages
        deliver(suggestionId: suggestionId) {
            aiChatContentHandler.submitPrompt(prompt, pageContext: pageContext, termsAccepted: termsAccepted)
        }
        utiHost?.promptDeliveryUpdated(wasQueued: nil, didSendBridgeMessage: didSendBridgeMessage)
    }

    private func submitPromptNow(_ richPrompt: PendingRichPrompt) {
        Logger.aiChat.debug("[ContextualWebVC] Submitting pending rich prompt now")
        deliver(suggestionId: richPrompt.suggestionId) {
            aiChatContentHandler.submitPrompt(richPrompt.prompt,
                                             attachments: richPrompt.attachments,
                                             modelId: richPrompt.modelId,
                                             tools: richPrompt.tools,
                                             pageContext: richPrompt.pageContext,
                                             reasoningEffort: richPrompt.reasoningEffort,
                                             tabAttachmentRequest: richPrompt.tabAttachmentRequest,
                                             termsAccepted: richPrompt.termsAccepted,
                                             onPromptDispatched: { [weak self] in
                self?.utiHost?.promptDeliveryUpdated(wasQueued: nil, didSendBridgeMessage: true)
            })
        }
    }

    // MARK: - URL Observation

    private func setupURLObservation() {
        urlObservation = webView.observe(\.url, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.handleURLChange()
            }
        }
    }

    private func handleURLChange() {
        let url = webView.url
        let contextualChatURL = url.flatMap { $0.duckAIChatID != nil ? $0 : nil }

        guard contextualChatURL != lastContextualChatURL else { return }

        lastContextualChatURL = contextualChatURL

        delegate?.contextualWebViewController(self, didUpdateContextualChatURL: contextualChatURL)
    }
}

// MARK: - UserContentControllerDelegate

extension AIChatContextualWebViewController: UserContentControllerDelegate {
    func userContentController(_ userContentController: UserContentController,
                               didInstallContentRuleLists contentRuleLists: [String: WKContentRuleList],
                               userScripts: UserScriptsProvider,
                               updateEvent: ContentBlockerRulesManager.UpdateEvent) {
        guard let userScripts = userScripts as? UserScripts else {
            assertionFailure("Unexpected UserScripts type")
            return
        }

        userScripts.aiChatUserScript.setFireModeProvider { [weak self] in self?.isFireTab ?? false }
        userScripts.duckAiNativeStorageUserScript?.fireModeStorageProvider = { [weak self] in
            guard let self else { return .notFireMode }
            return .resolve(isFireMode: self.isFireTab,
                            handler: self.duckAiFireModeStorageHandler)
        }
        if let chatUpdatesPublisher = userScripts.duckAiNativeStorageUserScript?.chatUpdatesPublisher {
            utiHost?.observeChatUpdates(chatUpdatesPublisher)
            chatPersistenceCancellable = chatUpdatesPublisher
                .receive(on: DispatchQueue.main)
                .sink { [weak self] chatID in
                    guard let self else { return }
                    self.delegate?.contextualWebViewController(self, didPersistChatWithID: chatID)
                }
        }

        configureContentHandler(with: userScripts.aiChatUserScript)
    }

    func configureContentHandler(with userScript: AIChatUserScript) {
        aiChatUserScript = userScript
        aiChatContentHandler.setup(with: userScript, webView: webView, displayMode: .contextual)
        browserToolsScript = nil
        if let browserToolsService, let browserToolsOwner, let browserToolScopeFactory {
            browserToolsScript = userScript
            userScript.bindBrowserTools(to: browserToolsService, owner: browserToolsOwner,
                                       presenter: browserToolsPermissionPresenter, makeScope: browserToolScopeFactory)
        }
        userScript.setContextualModePixelHandler(pixelHandler)
        utiHost?.bindToUserScript(userScript)
        isContentHandlerReady = true
        submitPendingIfReady()
    }
}

// MARK: - Browser Tools

extension AIChatContextualWebViewController {
    func browserToolsWillLeaveScreen() {
        if let browserToolsScript { browserToolsService?.sourceWillDisappear(browserToolsScript) }
    }

    func detachBrowserTools() {
        browserToolScopeFactory = nil
        browserToolsOwner = nil
        browserToolsService = nil
        browserToolsScript?.detachBrowserTools()
        browserToolsScript = nil
    }
}

// MARK: - WKNavigationDelegate

extension AIChatContextualWebViewController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        browserToolsScript?.browserToolsDocumentDidCommit()
        aiChatUserScript?.isAIChatPromoVisible = nil
        aiChatUserScript?.aiChatStatusOnPage = nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else { return .allow }

        if url.scheme == "blob" || url.isDuckAIURL || debugSettings.matchesCustomURL(url) || navigationAction.targetFrame?.isMainFrame == false {
            return .allow
        }

        delegate?.contextualWebViewController(self, didRequestToLoad: url)
        return .cancel
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        guard let url = navigationResponse.response.url else {
            return .allow
        }
        return url.scheme == "blob" ? .download : .allow
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = downloadHandler
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loadingView.startAnimating()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Logger.aiChat.debug("[ContextualWebVC] didFinish navigation - URL: \(webView.url?.shortDescription ?? "nil")")
        loadingView.stopAnimating()
        isPageReady = true
        if #available(iOS 26, *), floatingInputView != nil {
            DuckAIChatScrollInsetStyler.apply(
                UIEdgeInsets(top: 0, left: 0, bottom: floatingInputObscuredHeight, right: 0),
                to: webView
            )
        }
        submitPendingIfReady()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleNavigationFailure(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleNavigationFailure(error)
    }

    private func handleNavigationFailure(_ error: Error) {
        loadingView.stopAnimating()
        let nsError = error as NSError
        guard nsError.code != NSURLErrorCancelled || nsError.domain != NSURLErrorDomain else { return }

        promptFlowReporter?.pageLoadFailed(error: error)
    }
}

// MARK: - Duck.ai Wide Event

extension AIChatContextualWebViewController {

    func notifySheetDismissed() {
        promptFlowReporter?.sheetDismissed()
    }

    func notifyInitialNativePromptSubmitted(hasPageContext: Bool) {
        promptFlowReporter?.initialNativePromptSubmitted(hasPageContext: hasPageContext)
    }

    func notifyFrontendPromptSubmissionAcknowledged() {
        promptFlowReporter?.frontendSubmissionAcknowledged()
    }

    func notifyChatStatusChanged(_ status: AIChatStatusValue) {
        promptFlowReporter?.chatStatusChanged(status)
    }

    private func makeStandalonePromptFlowReporter() -> ContextualDuckAIPromptFlowReporting {
        let instrumentation = DefaultDuckAIWideEventInstrumentation(wideEvent: AppDependencyProvider.shared.wideEvent,
                                                                    usageContextProvider: usageContextProvider)
        return ContextualDuckAIPromptFlowReporter(instrumentation: instrumentation, isFireMode: isFireTab)
    }
}
