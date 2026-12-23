//
//  TabViewController+SitePermissions.swift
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
import AVFoundation
import BrowserServicesKit
import Combine
import Common
import AppStatistics
import Foundation
import MetricBuilder
import PrivacyConfig
import SitePermissions
import SwiftUI
import WebKit

private final class SitePermissionsManagementPresentationDelegate: NSObject, UIAdaptivePresentationControllerDelegate {

    private let onDismiss: () -> Void

    init(onDismiss: @escaping () -> Void) {
        self.onDismiss = onDismiss
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        onDismiss()
    }
}

private final class SitePermissionDialogHostingController: UIHostingController<SitePermissionDialogView> {

    let pixelType: SitePermissionsEvent.PermissionType
    let frame: SitePermissionsEvent.DialogFrame
    private enum Lifecycle {
        case presented
        case disappearing
        case removed
    }

    private var lifecycle: Lifecycle = .presented
    private var accumulatedVisibleDuration: TimeInterval?
    private var visibleIntervalStartedAt: TimeInterval?
    private var isApplicationActive = UIApplication.shared.applicationState == .active
    private let uptime: () -> TimeInterval
    private let isVisible: () -> Bool
    private var pendingImpression: (() -> Void)?
    private var applicationActivityCancellable: AnyCancellable?

    init(rootView: SitePermissionDialogView,
         pixelType: SitePermissionsEvent.PermissionType,
         frame: SitePermissionsEvent.DialogFrame,
         uptime: @escaping () -> TimeInterval,
         isVisible: @escaping () -> Bool,
         onImpression: @escaping () -> Void) {
        self.pixelType = pixelType
        self.frame = frame
        self.uptime = uptime
        self.isVisible = isVisible
        self.pendingImpression = onImpression
        super.init(rootView: rootView)

        applicationActivityCancellable = NotificationCenter.default
            .publisher(for: UIApplication.willResignActiveNotification)
            .merge(with: NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification))
            .sink { [weak self] notification in
                self?.isApplicationActive = notification.name == UIApplication.didBecomeActiveNotification
                self?.updateVisibility()
            }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard lifecycle != .removed else { return }
        lifecycle = .presented
        updateVisibility()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        updateVisibility()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        guard lifecycle != .removed else { return }
        lifecycle = .disappearing
        updateVisibility()
    }

    override func willMove(toParent parent: UIViewController?) {
        if parent == nil {
            finishVisibilityTracking()
        }
        super.willMove(toParent: parent)
    }

    func updateVisibility() {
        guard lifecycle == .presented, isApplicationActive, isVisible() else {
            stopVisibleInterval()
            return
        }
        guard visibleIntervalStartedAt == nil else { return }
        accumulatedVisibleDuration = accumulatedVisibleDuration ?? 0
        visibleIntervalStartedAt = uptime()
        fireImpression()
    }

    @discardableResult
    func finishVisibilityTracking() -> TimeInterval? {
        stopVisibleInterval()
        lifecycle = .removed
        pendingImpression = nil
        applicationActivityCancellable = nil
        return accumulatedVisibleDuration
    }

    private func stopVisibleInterval() {
        guard let startedAt = visibleIntervalStartedAt else { return }
        accumulatedVisibleDuration = (accumulatedVisibleDuration ?? 0) + uptime() - startedAt
        visibleIntervalStartedAt = nil
    }

    func fireImpression() {
        let impression = pendingImpression
        pendingImpression = nil
        guard let impression else { return }
        impression()
    }
}

// Keeps teardown independent of the controller's lifetime while confining permission state to this file.
@MainActor
final class SitePermissionsState {
    fileprivate(set) var coordinator: SitePermissionsCoordinator?
    fileprivate var mediaCaptureUserScript: MediaCaptureUserScript?
    fileprivate var geolocationProvider: GeolocationProvider?
    fileprivate var geolocationUserScript: GeolocationUserScript?
    fileprivate var isGeolocationActive = false
    fileprivate var isGeolocationBackgrounded = false
    fileprivate var geolocationActivitySubscription: AnyCancellable?
    fileprivate var retiredGeolocationUserScripts = [GeolocationUserScript]()
    fileprivate var storeChangeCancellable: AnyCancellable?
    fileprivate var isCommittedGeolocationPolicyBlocked = false
    fileprivate var isProvisionalGeolocationPolicyBlocked = false
    fileprivate var dialogHostingController: SitePermissionDialogHostingController?
    fileprivate var dialogVisibilityOverride: (() -> Bool)?
    fileprivate var recoveryHostingController: UIViewController?
    fileprivate var managementHostingController: UIHostingController<SitePermissionsSheetView>?
    fileprivate var managementViewModel: SitePermissionsSheetViewModel?
    fileprivate var managementPresentationDelegate: SitePermissionsManagementPresentationDelegate?
    fileprivate var managementCancellables = Set<AnyCancellable>()
    fileprivate var managementDismissalCompletion: (() -> Void)?
    fileprivate var recoveryMessageView: ActionMessageView?
    fileprivate var recoveryCompletion: (() -> Void)?
    fileprivate var recoveryToken: UInt?
    fileprivate var nextRecoveryToken: UInt = 0
    fileprivate var eventHandler: (SitePermissionsEvent) -> Void = { _ in }
    fileprivate var cancelGrantAnimation: () -> Void = {}
    fileprivate struct PendingBridgeRequest {
        let context: SitePermissionRequestContext
        let frame: WKFrameInfo
        let permissionTypes: Set<SitePermissionType>
        let origin: SitePermissionSecurityOrigin
        let webViewID: ObjectIdentifier
        let continuation: CheckedContinuation<MediaCaptureBridgeDecision, Never>
    }
    fileprivate struct MediaCapturePreapproval {
        let requestID: String
        let permissionTypes: Set<SitePermissionType>
        let origin: SitePermissionSecurityOrigin
        // WebKit enforces Permissions Policy before WKUIDelegate. Public WKFrameInfo has no stable
        // cross-callback identity, so bind the remaining same-origin capability to its frame class;
        // same-origin subframes share the top-level principal.
        let isMainFrame: Bool
        let webViewID: ObjectIdentifier
        let webContentProcessGeneration: UInt
        let navigationGeneration: UInt
        let createdAtUptime: TimeInterval
    }
    fileprivate var pendingBridgeRequests = [String: PendingBridgeRequest]()
    fileprivate var handledBridgeRequestIDs = Set<String>()
    fileprivate var mediaCapturePreapprovals = [MediaCapturePreapproval]()
    /// Bounds attacker-controlled outstanding reply continuations without limiting sequential calls on long-lived pages.
    fileprivate let maximumOutstandingBridgeRequests = 256
    fileprivate let preapprovalLifetime: TimeInterval = 5
    fileprivate var committedMainFrameURL: URL?
    fileprivate var committedMediaPolicyBlocks = Set<SitePermissionType>()
    fileprivate var provisionalMediaPolicyBlocks = Set<SitePermissionType>()
    fileprivate var isMainFrameNavigationProvisional = false
    fileprivate var provisionalNavigation: WKNavigation?
    fileprivate var navigationGeneration: UInt = 0
    fileprivate var webContentProcessGeneration: UInt = 0
    fileprivate var isClosed = false

    fileprivate var promptHandlerOverride: SitePermissionsCoordinator.PromptHandler?
    fileprivate var systemSettingsOpenerOverride: (() -> Void)?
    fileprivate var uptimeProvider: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    var contentBlockingWaitTasks = [UUID: Task<Void, Never>]()
    /// Times the current main-frame wait for the rules compilation timeout pixel, with site permissions on or off.
    var contentBlockingWaitTimeoutPixel: AnyCancellable?

    func cancelContentBlockingWaits() {
        contentBlockingWaitTimeoutPixel = nil
        contentBlockingWaitTasks.values.forEach { $0.cancel() }
        contentBlockingWaitTasks.removeAll()
    }

    /// Pass `nil` only when the user answered the dialog; any other removal reports why it closed without a choice.
    fileprivate func dismissDialog(unansweredReason: SitePermissionsEvent.DialogCloseReason?) {
        guard let hostingController = dialogHostingController else { return }
        let visibleDuration = hostingController.finishVisibilityTracking()
        dialogHostingController = nil
        if let unansweredReason, let visibleDuration {
            eventHandler(.permissionDialogClosedWithoutChoice(
                type: hostingController.pixelType,
                reason: unansweredReason,
                visibleFor: .init(seconds: visibleDuration),
                frame: hostingController.frame
            ))
        }
        hostingController.willMove(toParent: nil)
        hostingController.view.removeFromSuperview()
        hostingController.removeFromParent()
    }

    fileprivate func dismissRecovery(recoveryToken: UInt? = nil) {
        let recoveryToken = recoveryToken ?? self.recoveryToken
        guard let recoveryToken, recoveryToken == self.recoveryToken else { return }

        if let messageView = recoveryMessageView {
            recoveryMessageView = nil
            messageView.dismissAndFadeOut()
            return
        }

        if let hostingController = recoveryHostingController {
            hostingController.willMove(toParent: nil)
            hostingController.view.removeFromSuperview()
            hostingController.removeFromParent()
            recoveryHostingController = nil
        }
        finishRecovery(recoveryToken: recoveryToken)
    }

    fileprivate func finishRecovery(recoveryToken: UInt) {
        guard recoveryToken == self.recoveryToken else { return }
        let completion = recoveryCompletion
        recoveryCompletion = nil
        self.recoveryToken = nil
        completion?()
    }

    fileprivate func handleManagementDismissal(_ dismissal: SitePermissionsSheetDismissal) {
        if dismissal == .dirty {
            eventHandler(.permissionCenterDismissedDirty)
        }

        managementCancellables.removeAll()
        guard let hostingController = managementHostingController else {
            clearManagementPresentation()
            return
        }
        if hostingController.presentingViewController != nil {
            hostingController.dismiss(animated: true) { [weak self, weak hostingController] in
                guard let self, let hostingController,
                      self.managementHostingController === hostingController else {
                    return
                }
                self.clearManagementPresentation()
            }
        } else {
            clearManagementPresentation()
        }
    }

    fileprivate func dismissManagement() {
        managementDismissalCompletion = nil
        if let managementViewModel {
            managementViewModel.dismiss()
        } else if let managementHostingController {
            managementHostingController.dismiss(animated: false)
            clearManagementPresentation()
        }
    }

    fileprivate func clearManagementPresentation() {
        managementCancellables.removeAll()
        managementHostingController = nil
        managementViewModel = nil
        managementPresentationDelegate = nil
        let completion = managementDismissalCompletion
        managementDismissalCompletion = nil
        completion?()
    }

    fileprivate func retireGeolocation() {
        geolocationProvider?.close()
        geolocationUserScript?.cancelAllWatches()
        geolocationUserScript?.delegate = nil
        geolocationUserScript?.activationHandler = nil
        discardRetiredGeolocationUserScripts()
        geolocationProvider = nil
        geolocationUserScript = nil
        storeChangeCancellable = nil
    }

    fileprivate func discardRetiredGeolocationUserScripts() {
        retiredGeolocationUserScripts.forEach {
            $0.cancelAllWatches()
            $0.delegate = nil
            $0.activationHandler = nil
        }
        retiredGeolocationUserScripts.removeAll()
    }

    fileprivate func resetRequests(for pageChange: SitePermissionPageChange,
                                   dialogCloseReason: SitePermissionsEvent.DialogCloseReason) {
        cancelGrantAnimation()
        if pageChange == .webContentProcessReplacement {
            cancelContentBlockingWaits()
        }
        dismissDialog(unansweredReason: dialogCloseReason)
        denyPendingBridgeRequests()
        handledBridgeRequestIDs.removeAll()
        mediaCapturePreapprovals.removeAll()
        dismissManagement()
        geolocationProvider?.cancelPageActivity()
        geolocationUserScript?.cancelAllWatches()
        discardRetiredGeolocationUserScripts()
        coordinator?.pageDidChange(pageChange)
        dismissRecovery()
    }

    fileprivate func denyPendingBridgeRequests() {
        let continuations = pendingBridgeRequests.values.map(\.continuation)
        pendingBridgeRequests.removeAll()
        continuations.forEach { $0.resume(returning: .deny) }
    }

    fileprivate func discardPreapprovals() {
        handledBridgeRequestIDs.subtract(mediaCapturePreapprovals.map(\.requestID))
        mediaCapturePreapprovals.removeAll()
    }

    func close() {
        cancelGrantAnimation()
        cancelContentBlockingWaits()
        geolocationActivitySubscription = nil
        isClosed = true
        dismissDialog(unansweredReason: .tabClosed)
        denyPendingBridgeRequests()
        handledBridgeRequestIDs.removeAll()
        mediaCapturePreapprovals.removeAll()
        dismissManagement()
        retireGeolocation()
        coordinator?.close()
        dismissRecovery()
        coordinator = nil
        mediaCaptureUserScript?.delegate = nil
        mediaCaptureUserScript = nil
    }
}

extension TabViewController {

    var sitePermissionsPromptHandlerOverride: SitePermissionsCoordinator.PromptHandler? {
        get { sitePermissionsState.promptHandlerOverride }
        set { sitePermissionsState.promptHandlerOverride = newValue }
    }

    var sitePermissionsSystemSettingsOpenerOverride: (() -> Void)? {
        get { sitePermissionsState.systemSettingsOpenerOverride }
        set { sitePermissionsState.systemSettingsOpenerOverride = newValue }
    }

    var sitePermissionsUptimeProvider: () -> TimeInterval {
        get { sitePermissionsState.uptimeProvider }
        set { sitePermissionsState.uptimeProvider = newValue }
    }

    /// Swipe previews attach the adjacent tab one screen width away, so being in the window isn't enough.
    private var isOnScreenForSitePermissionDialog: Bool {
        guard UIApplication.shared.applicationState == .active,
              let view = viewIfLoaded, let window = view.window else {
            return false
        }
        let frame = view.convert(view.bounds, to: window)
        return window.bounds.contains(CGPoint(x: frame.midX, y: frame.midY))
    }

    var sitePermissionsDialogVisibilityOverride: (() -> Bool)? {
        get { sitePermissionsState.dialogVisibilityOverride }
        set { sitePermissionsState.dialogVisibilityOverride = newValue }
    }

    func updateSitePermissionDialogVisibility() {
        sitePermissionsState.dialogHostingController?.updateVisibility()
    }

    static func shouldWaitForContentBlockingAssets(assetsInstalled: Bool,
                                                   contentBlockingEnabled: Bool,
                                                   sitePermissionsEnabled: Bool,
                                                   geolocationScriptInstalled: Bool,
                                                   isDuckDuckGoSearch: Bool) -> Bool {
        (sitePermissionsEnabled && !geolocationScriptInstalled)
            || (!assetsInstalled && contentBlockingEnabled && !isDuckDuckGoSearch)
    }

    func makeTabContentBlockingAssetsPublisher(
        mediaCaptureUserScript: MediaCaptureUserScript
    ) -> AnyPublisher<ContentBlockingUpdating.NewContent, Never> {
        // Content updates rebuild UserScripts, but geolocation owns frame registrations and watch callbacks.
        let geolocationUserScript = sitePermissionsState.geolocationUserScript
            ?? GeolocationUserScript()
        geolocationUserScript.activationHandler = { [weak self] frame in
            self?.shouldActivateSitePermissionsGeolocation(in: frame) ?? false
        }

        return Self.sitePermissionsContentBlockingAssetsPublisher(
            contentBlockingAssetsPublisher,
            sitePermissionsEnabled: isSitePermissionsEnabled,
            mediaCaptureUserScript: mediaCaptureUserScript,
            geolocationUserScript: geolocationUserScript
        )
    }

    static func sitePermissionsContentBlockingAssetsPublisher(
        _ contentBlockingAssetsPublisher: AnyPublisher<ContentBlockingUpdating.NewContent, Never>,
        sitePermissionsEnabled: Bool,
        mediaCaptureUserScript: MediaCaptureUserScript,
        geolocationUserScript: GeolocationUserScript
    ) -> AnyPublisher<ContentBlockingUpdating.NewContent, Never> {
        return contentBlockingAssetsPublisher
            .map { content in
                content
                    .includingSitePermissionsMediaCapture(mediaCaptureUserScript)
                    .includingSitePermissionsGeolocation(geolocationUserScript, enabled: sitePermissionsEnabled)
            }
            .eraseToAnyPublisher()
    }

    func makeSitePermissionsMediaCaptureUserScript(replacingWebView: Bool) -> MediaCaptureUserScript {
        if replacingWebView {
            sitePermissionsState.mediaCaptureUserScript?.delegate = nil
            sitePermissionsState.mediaCaptureUserScript = nil
        }

        // The content-scope script carries the bridge once content-blocking assets are ready, and navigation
        // waits for them. On iOS 15 the bridge hands every request back to WebKit's own flow.
        let userScript = MediaCaptureUserScript()
        sitePermissionsState.mediaCaptureUserScript = userScript
        userScript.delegate = self
        return userScript
    }

    func sitePermissionsDidAttachWebView(replacingWebView: Bool) {
        sitePermissionsState.webContentProcessGeneration &+= 1
        sitePermissionsState.committedMainFrameURL = nil
        sitePermissionsState.committedMediaPolicyBlocks.removeAll()
        sitePermissionsState.provisionalMediaPolicyBlocks.removeAll()
        sitePermissionsState.isCommittedGeolocationPolicyBlocked = false
        sitePermissionsState.isMainFrameNavigationProvisional = false
        sitePermissionsState.provisionalNavigation = nil
        sitePermissionsState.isProvisionalGeolocationPolicyBlocked = false
        if replacingWebView {
            sitePermissionsState.resetRequests(for: .webContentProcessReplacement, dialogCloseReason: .processTerminated)
        }
        sitePermissionsState.coordinator?.observeMediaCapture(in: webView)
    }

    func sitePermissionsDidCommit(_ webView: WKWebView, navigation: WKNavigation?) {
        if webView === self.webView, isCurrentSitePermissionsProvisionalNavigation(navigation) {
            sitePermissionsState.committedMainFrameURL = webView.url
            sitePermissionsState.committedMediaPolicyBlocks = sitePermissionsState.provisionalMediaPolicyBlocks
            sitePermissionsState.isCommittedGeolocationPolicyBlocked = sitePermissionsState.isProvisionalGeolocationPolicyBlocked
            sitePermissionsState.isMainFrameNavigationProvisional = false
            sitePermissionsState.provisionalNavigation = nil
            sitePermissionsState.isProvisionalGeolocationPolicyBlocked = false
        }
    }

    func sitePermissionsDidStartProvisionalNavigation(_ webView: WKWebView, navigation: WKNavigation?) {
        if webView === self.webView {
            sitePermissionsState.navigationGeneration &+= 1
            sitePermissionsState.isMainFrameNavigationProvisional = true
            sitePermissionsState.provisionalNavigation = navigation
            sitePermissionsState.provisionalMediaPolicyBlocks.removeAll()
            sitePermissionsState.isProvisionalGeolocationPolicyBlocked = false
            sitePermissionsState.resetRequests(for: .navigation,
                                               dialogCloseReason: sitePermissionDialogCloseReason(navigatingTo: webView.url))
        }
    }

    /// WebKit reports the provisional URL here, so an unchanged URL means the page reloaded itself.
    private func sitePermissionDialogCloseReason(navigatingTo url: URL?) -> SitePermissionsEvent.DialogCloseReason {
        let committedURL = sitePermissionsState.committedMainFrameURL
        if let url, url == committedURL {
            return .navigationReload
        }
        let newSite = url.flatMap(SitePermissionKey.init(committedURL:))
        let committedSite = committedURL.flatMap(SitePermissionKey.init(committedURL:))
        return newSite != nil && newSite == committedSite ? .navigationSameSite : .navigationCrossSite
    }

    func sitePermissionsDidFailProvisionalNavigation(_ webView: WKWebView, navigation: WKNavigation?) {
        if webView === self.webView, isCurrentSitePermissionsProvisionalNavigation(navigation) {
            sitePermissionsState.isMainFrameNavigationProvisional = false
            sitePermissionsState.provisionalNavigation = nil
            sitePermissionsState.provisionalMediaPolicyBlocks.removeAll()
            sitePermissionsState.isProvisionalGeolocationPolicyBlocked = false
        }
    }

    func sitePermissionsWebContentProcessDidTerminate(_ webView: WKWebView) {
        if webView === self.webView {
            sitePermissionsState.webContentProcessGeneration &+= 1
            sitePermissionsState.committedMainFrameURL = nil
            sitePermissionsState.committedMediaPolicyBlocks.removeAll()
            sitePermissionsState.provisionalMediaPolicyBlocks.removeAll()
            sitePermissionsState.isCommittedGeolocationPolicyBlocked = false
            sitePermissionsState.isMainFrameNavigationProvisional = false
            sitePermissionsState.provisionalNavigation = nil
            sitePermissionsState.isProvisionalGeolocationPolicyBlocked = false
            sitePermissionsState.resetRequests(for: .webContentProcessReplacement, dialogCloseReason: .processTerminated)
        }
    }

    func prepareSitePermissionsForDataClearing() {
        sitePermissionsState.cancelContentBlockingWaits()
        sitePermissionsState.navigationGeneration &+= 1
        sitePermissionsState.committedMainFrameURL = nil
        sitePermissionsState.isCommittedGeolocationPolicyBlocked = false
        sitePermissionsState.isMainFrameNavigationProvisional = true
        sitePermissionsState.provisionalNavigation = nil
        sitePermissionsState.isProvisionalGeolocationPolicyBlocked = false
        sitePermissionsState.resetRequests(for: .navigation, dialogCloseReason: .dataCleared)
    }

    func closeSitePermissions() {
        cancelWebExtensionNavigationWait(outcome: .tabClosed)
        sitePermissionsState.close()
    }

    func webView(_ webView: WKWebView,
                 requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        if Self.isDuckAIMicrophoneAutoGrantEligible(protocolName: origin.protocol,
                                                    host: origin.host,
                                                    isMainFrame: frame.isMainFrame,
                                                    permissionTypes: sitePermissionTypes(for: type)) {
            let status = AVCaptureDevice.authorizationStatus(for: .audio)
            decisionHandler(status == .authorized ? .grant : .deny)
            return
        }

        guard isSitePermissionsEnabled else {
            decisionHandler(.prompt)
            return
        }

        guard webView === self.webView,
              !isLinkPreview,
              let permissionTypes = sitePermissionTypes(for: type),
              consumeMediaCapturePreapproval(for: permissionTypes,
                                             origin: origin,
                                             frame: frame,
                                             webView: webView) else {
            decisionHandler(.deny)
            return
        }
        showSitePermissionGrantAnimation(for: permissionTypes)
        decisionHandler(.grant)
    }

    /// WebKit asks only for frames without our geolocation shim. With site permissions on, a subframe gets here when a
    /// reduced termination reload keeps the shim out of subframes: deny it instead of WebKit's own prompt.
    @available(iOS 27.0, *)
    func webView(_ webView: WKWebView,
                 requestGeolocationPermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(geolocationPermissionDecision(for: frame))
    }

    /// The SPI for the method above before iOS 27. WebKit calls it only when the public method isn't implemented.
    @objc(_webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:)
    func webView(_ webView: WKWebView,
                 requestGeolocationPermissionForOriginSPI origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(geolocationPermissionDecision(for: frame))
    }

    /// `.prompt` shows WebKit's delegate alert, which differs from its flow without these methods (see `responds(to:)`).
    private func geolocationPermissionDecision(for frame: WKFrameInfo) -> WKPermissionDecision {
        isSitePermissionsEnabled && userScriptScope.limitsSubframes && !frame.isMainFrame ? .deny : .prompt
    }

    /// The geolocation methods exist only while a page with `tabTerminationReducedReload` runs without our scripts in
    /// subframes, where they deny subframe requests. Without them WebKit keeps its own flow: CoreLocation authorization,
    /// then its prompt that remembers the site's answer. With them, `.prompt` gets another alert that remembers nothing.
    override func responds(to aSelector: Selector!) -> Bool {
        if let aSelector, Self.geolocationPermissionSelectors.contains(aSelector), !handlesGeolocationPermissions {
            return false
        }
        return super.responds(to: aSelector)
    }

    private var handlesGeolocationPermissions: Bool {
        isSitePermissionsEnabled && featureFlagger.isFeatureOn(.tabTerminationReducedReload) && userScriptScope.limitsSubframes
    }

    private static let geolocationPermissionSelectors: Set<Selector> = {
        var selectors: Set<Selector> = [NSSelectorFromString("_webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:")]
        if #available(iOS 27.0, *) {
            selectors.insert(#selector(WKUIDelegate.webView(_:requestGeolocationPermissionFor:initiatedByFrame:decisionHandler:)))
        }
        return selectors
    }()

    /// WebKit reads which methods its UI delegate has only when `uiDelegate` is set (`UIDelegate::setDelegate`), so it is
    /// set again whenever the geolocation methods appear or disappear. Setting `nil` first makes it a change for WebKit.
    func reloadGeolocationDelegateMethods() {
        guard let webView, webView.uiDelegate === self else { return }
        webView.uiDelegate = nil
        webView.uiDelegate = self
    }

    private func showSitePermissionGrantAnimation(for permissionTypes: Set<SitePermissionType>) {
        sitePermissionsState.cancelGrantAnimation = { [weak self] in
            guard let self else { return }
            self.delegate?.tabDidCancelSitePermissionAnimation(self)
        }
        delegate?.tab(self, didGrantSitePermissions: permissionTypes)
    }

    var isSitePermissionsManagementAvailable: Bool {
        guard isSitePermissionsEnabled,
              let site = currentSitePermissionKey(),
              let dependencies = sitePermissionsDependenciesProvider() else {
            return false
        }

        // Include Fire-session overrides and page-scoped permissions in the menu's visibility.
        if let coordinator = sitePermissionsState.coordinator {
            return coordinator.managementSnapshot(for: site).showsMenuEntry
        }

        return !dependencies.store.permissions(for: site).isEmpty
    }

    func presentSitePermissionsManagement() {
        presentSitePermissionsManagement(displayedPermissionTypes: [])
    }

    private func presentSitePermissionsManagement(displayedPermissionTypes: Set<SitePermissionType>) {
        guard sitePermissionsState.managementHostingController == nil,
              isSitePermissionsEnabled,
              let site = currentSitePermissionKey(),
              let dependencies = sitePermissionsDependenciesProvider(),
              let coordinator = makeSitePermissionsCoordinatorIfNeeded(dependencies: dependencies) else {
            return
        }

        let snapshot = coordinator.managementSnapshot(for: site)
        guard snapshot.showsMenuEntry || !displayedPermissionTypes.isEmpty else { return }

        let viewModel = SitePermissionsSheetViewModel(
            snapshot: snapshot,
            store: dependencies.store,
            displayedPermissionTypes: displayedPermissionTypes,
            onDecisionChanged: { [weak self, weak coordinator] change in
                guard let self else { return }
                if self.tabModel.fireTab {
                    coordinator?.applyFireModeManagementDecision(change.to, for: change.permissionType, at: site)
                    self.sitePermissionsState.geolocationProvider?.refreshPermissionStatuses()
                }
                self.fireSitePermissionsEvent(
                    .permissionCenterChanged(type: change.permissionType, from: change.from, to: change.to)
                )
            },
            onRemovePermissions: { [weak self, weak coordinator] removal in
                guard let self else { return }
                coordinator?.removeManagementSessionState(for: removal.permissionTypes, at: site)
                if self.tabModel.fireTab, !removal.snapshot.isEmpty {
                    dependencies.revokePermissionsInOtherTabs(site, Set(SitePermissionType.allCases), self.tabModel.uid)
                }
                self.presentSitePermissionsRemovalUndo(
                    site: site,
                    permissionTypes: removal.permissionTypes,
                    restore: { [store = dependencies.store] in
                        store.restore(removal.snapshot)
                    },
                    restoreSessionState: { [weak self, weak coordinator, store = dependencies.store] in
                        guard self?.tabModel.fireTab == true, store.permissions(for: site).isEmpty else { return }
                        coordinator?.restoreFireModeManagementState(for: removal.permissionTypes, at: site)
                        self?.sitePermissionsState.geolocationProvider?.refreshPermissionStatuses()
                    }
                )
                self.fireSitePermissionsEvent(.permissionRemoveSite)
            },
            onOpenSystemSettings: { [weak self] permissionTypes in
                self?.openSitePermissionsSystemSettings(for: permissionTypes)
            },
            onDismiss: { [weak sitePermissionsState] dismissal in
                sitePermissionsState?.handleManagementDismissal(dismissal)
            },
            revokePermissions: { [weak self] permissionTypes in
                self?.revokeSitePermissionsFromManagement(permissionTypes, for: site)
            }
        )
        let hostingController = UIHostingController(rootView: SitePermissionsSheetView(viewModel: viewModel))
        hostingController.view.backgroundColor = UIColor(designSystemColor: .backgroundSheets)
        hostingController.modalTransitionStyle = .coverVertical
        hostingController.modalPresentationStyle = DevicePlatform.isIpad ? .popover : .pageSheet

        sitePermissionsState.managementViewModel = viewModel
        sitePermissionsState.managementHostingController = hostingController
        configureSitePermissionsManagementPresentation(for: hostingController)

        let presentationDelegate = SitePermissionsManagementPresentationDelegate { [weak viewModel] in
            viewModel?.dismiss()
        }
        sitePermissionsState.managementPresentationDelegate = presentationDelegate
        hostingController.presentationController?.delegate = presentationDelegate
        observeSitePermissionsManagement(coordinator: coordinator,
                                         site: site,
                                         viewModel: viewModel,
                                         systemPermissionClient: dependencies.systemPermissionClient)

        present(hostingController, animated: true) { [weak self, weak hostingController] in
            guard let self,
                  let hostingController,
                  self.sitePermissionsState.managementHostingController === hostingController,
                  hostingController.presentingViewController != nil else {
                return
            }
            self.fireSitePermissionsEvent(.permissionCenterOpened)
        }
    }

    private func observeSitePermissionsManagement(coordinator: SitePermissionsCoordinator,
                                                  site: SitePermissionKey,
                                                  viewModel: SitePermissionsSheetViewModel,
                                                  systemPermissionClient: SystemPermissionClient) {
        sitePermissionsState.managementCancellables.removeAll()

        coordinator.$captureStates
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak coordinator, weak viewModel] _ in
                guard let self, let coordinator, let viewModel else { return }
                self.refreshSitePermissionsManagement(coordinator: coordinator, site: site, viewModel: viewModel)
            }
            .store(in: &sitePermissionsState.managementCancellables)

        // Core Location can report a location change from Settings after the app becomes active.
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .map { _ in }
            .merge(with: systemPermissionClient.locationAuthorizationChanges)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak coordinator, weak viewModel] in
                guard let self, let coordinator, let viewModel else { return }
                self.refreshSitePermissionsManagement(coordinator: coordinator, site: site, viewModel: viewModel)
            }
            .store(in: &sitePermissionsState.managementCancellables)
    }

    private func refreshSitePermissionsManagement(coordinator: SitePermissionsCoordinator,
                                                  site: SitePermissionKey,
                                                  viewModel: SitePermissionsSheetViewModel) {
        guard isSitePermissionsEnabled, currentSitePermissionKey() == site else {
            viewModel.dismiss()
            return
        }
        viewModel.refresh(with: coordinator.managementSnapshot(for: site))
    }

    private func configureSitePermissionsManagementPresentation(for hostingController: UIHostingController<SitePermissionsSheetView>) {
        let presentingWidth = view.frame.width

        if let popover = hostingController.popoverPresentationController {
            guard let sourceView = chromeDelegate?.omniBar.barView.menuButton ?? view else { return }
            popover.sourceView = sourceView
            popover.sourceRect = sourceView.bounds

            let height = sitePermissionsManagementContentHeight(for: hostingController, width: 375)
            hostingController.preferredContentSize = CGSize(width: 375, height: height)
            if #available(iOS 16.4, *) {
                hostingController.safeAreaRegions = [.container]
            }
            configureSitePermissionsManagementDetents(
                popover.adaptiveSheetPresentationController,
                hostingController: hostingController,
                presentingWidth: presentingWidth
            )
        }

        if let sheet = hostingController.sheetPresentationController {
            configureSitePermissionsManagementDetents(
                sheet,
                hostingController: hostingController,
                presentingWidth: presentingWidth
            )
        }
    }

    private func configureSitePermissionsManagementDetents(_ sheet: UISheetPresentationController,
                                                           hostingController: UIHostingController<SitePermissionsSheetView>,
                                                           presentingWidth: CGFloat) {
        if #available(iOS 16.0, *) {
            let contentHeight = sitePermissionsManagementContentHeight(for: hostingController, width: presentingWidth)
            sheet.detents = [.custom { context in
                min(contentHeight, context.maximumDetentValue * 0.9)
            }]
            sheet.prefersEdgeAttachedInCompactHeight = true
            sheet.widthFollowsPreferredContentSizeWhenEdgeAttached = true
        } else {
            sheet.detents = [.large()]
        }
        sheet.prefersGrabberVisible = true
        if #unavailable(iOS 26) {
            sheet.preferredCornerRadius = SheetMetrics.cornerRadius
        }
    }

    private func sitePermissionsManagementContentHeight(for hostingController: UIHostingController<SitePermissionsSheetView>,
                                                        width: CGFloat) -> CGFloat {
        guard #available(iOS 16.0, *) else { return 520 }
        let sizingController = UIHostingController(rootView: hostingController.rootView)
        sizingController.disableSafeArea()
        return sizingController.sizeThatFits(in: CGSize(width: width, height: .infinity)).height
    }

    private func presentSitePermissionsRemovalUndo(site: SitePermissionKey,
                                                   permissionTypes: Set<SitePermissionType>,
                                                   restore: @escaping () -> Void,
                                                   restoreSessionState: @escaping () -> Void) {
        let messageView = ActionMessageView.presentTracked(
            message: String(format: UserText.settingsSitePermissionsRemovedSiteFormat, site.host),
            actionTitle: UserText.actionGenericUndo,
            presentationLocation: .withBottomBar(andAddressBarBottom: appSettings.currentAddressBarPosition.isBottom),
            onAction: makeSitePermissionsRemovalUndoAction(site: site,
                                                           permissionTypes: permissionTypes,
                                                           restore: restore,
                                                           restoreSessionState: restoreSessionState)
        )
        messageView?.accessibilityIdentifier = "SitePermissions.Toast"
        messageView?.actionButton.accessibilityIdentifier = "SitePermissions.Toast.Undo"
    }

    func makeSitePermissionsRemovalUndoAction(site: SitePermissionKey,
                                              permissionTypes: Set<SitePermissionType>,
                                              restore: @escaping () -> Void,
                                              restoreSessionState: @escaping () -> Void = {}) -> () -> Void {
        let navigationGeneration = sitePermissionsState.navigationGeneration
        let processGeneration = sitePermissionsState.webContentProcessGeneration
        let isCurrentPage = { [weak self] in
            guard let self else { return false }
            return !self.sitePermissionsState.isClosed
                && self.currentSitePermissionKey() == site
                && self.sitePermissionsState.navigationGeneration == navigationGeneration
                && self.sitePermissionsState.webContentProcessGeneration == processGeneration
        }

        return { [weak self] in
            // Check session conflicts before restoring the durable record it previously overlaid.
            if isCurrentPage() {
                restoreSessionState()
            }
            restore()
            self?.fireSitePermissionsEvent(.permissionRemoveUndo)
            guard let self, isCurrentPage() else { return }

            let reopen = { [weak self] in
                guard let self, isCurrentPage(),
                      self.sitePermissionsState.isGeolocationActive,
                      UIApplication.shared.applicationState == .active,
                      self.viewIfLoaded?.window != nil,
                      self.presentedViewController == nil,
                      self.sitePermissionsState.dialogHostingController == nil,
                      self.sitePermissionsState.recoveryHostingController == nil else {
                    return
                }
                self.presentSitePermissionsManagement(displayedPermissionTypes: permissionTypes)
            }
            if let hostingController = self.sitePermissionsState.managementHostingController {
                guard hostingController.isBeingDismissed else { return }
                self.sitePermissionsState.managementDismissalCompletion = reopen
            } else {
                reopen()
            }
        }
    }

    func revokeSitePermissions(_ permissionTypes: Set<SitePermissionType>,
                               for site: SitePermissionKey,
                               clearingManagementSessionState: Bool = true) {
        if clearingManagementSessionState {
            sitePermissionsState.coordinator?.revokeManagementSessionState(for: permissionTypes, at: site)
        }
        let committedSite = sitePermissionsState.committedMainFrameURL.flatMap(SitePermissionKey.init(committedURL:))
        guard committedSite == site else { return }

        let revokedRequestIDs = sitePermissionsState.mediaCapturePreapprovals.filter {
            !$0.permissionTypes.isDisjoint(with: permissionTypes)
        }.map(\.requestID)
        sitePermissionsState.handledBridgeRequestIDs.subtract(revokedRequestIDs)
        sitePermissionsState.mediaCapturePreapprovals.removeAll { revokedRequestIDs.contains($0.requestID) }
        webView.revokeSitePermissions(permissionTypes)
        if permissionTypes.contains(.location) {
            sitePermissionsState.geolocationProvider?.revokeActivePermission()
        }
    }

    func revokeSitePermissionsFromManagement(_ permissionTypes: Set<SitePermissionType>, for site: SitePermissionKey) {
        revokeSitePermissions(permissionTypes,
                              for: site,
                              clearingManagementSessionState: !tabModel.fireTab)
        guard !tabModel.fireTab, let dependencies = sitePermissionsDependenciesProvider() else { return }
        dependencies.revokePermissionsInOtherTabs(site, permissionTypes, tabModel.uid)
    }

    private func sitePermissionTypes(for captureType: WKMediaCaptureType) -> Set<SitePermissionType>? {
        switch captureType {
        case .camera:
            return [.camera]
        case .microphone:
            return [.microphone]
        case .cameraAndMicrophone:
            return [.camera, .microphone]
        @unknown default:
            return nil
        }
    }

    private func makeSitePermissionsCoordinatorIfNeeded(dependencies: SitePermissionsDependencies) -> SitePermissionsCoordinator? {
        guard !sitePermissionsState.isClosed else { return nil }
        if let coordinator = sitePermissionsState.coordinator {
            return coordinator
        }

        sitePermissionsState.eventHandler = dependencies.eventHandler
        let coordinator = SitePermissionsCoordinator(
            store: dependencies.store,
            systemPermissionClient: dependencies.systemPermissionClient,
            isFireMode: tabModel.fireTab,
            currentContext: { [weak self] tabID, requestingFrameID in
                self?.currentSitePermissionContext(tabID: tabID, requestingFrameID: requestingFrameID)
            },
            currentSite: { [weak self] in
                self?.currentSitePermissionKey()
            },
            recoveryHandler: { [weak self] recovery, completion in
                guard let self else {
                    completion()
                    return
                }
                presentSitePermissionRecovery(recovery, completion: completion)
            },
            cancellationHandler: { [weak sitePermissionsState] in
                sitePermissionsState?.dismissDialog(unansweredReason: .cancelled)
                sitePermissionsState?.dismissRecovery()
            },
            revocationHandler: { [weak self] permissionTypes, site in
                guard let self else { return }
                // Let the current location request finish normally; revoking it here would cancel its response.
                revokeSitePermissions(permissionTypes.subtracting([.location]), for: site, clearingManagementSessionState: false)
                guard !tabModel.fireTab else { return }
                dependencies.revokePermissionsInOtherTabs(site, permissionTypes, tabModel.uid)
            },
            eventHandler: { [weak self] event in
                self?.fireSitePermissionsEvent(event)
            }
        )
        coordinator.observeMediaCapture(in: webView)
        sitePermissionsState.coordinator = coordinator
        return coordinator
    }

    func configureSitePermissionsGeolocation(with userScript: GeolocationUserScript?, notificationCenter: NotificationCenter = .default) {
        // iOS 15 installs no geolocation script and keeps WebKit's own prompt.
        guard let userScript else { return }
        userScript.activationHandler = { [weak self] frame in
            self?.shouldActivateSitePermissionsGeolocation(in: frame) ?? false
        }
        if sitePermissionsState.geolocationUserScript === userScript {
            if let provider = sitePermissionsState.geolocationProvider {
                userScript.delegate = provider
                return
            }
        } else {
            if let currentScript = sitePermissionsState.geolocationUserScript {
                sitePermissionsState.retiredGeolocationUserScripts.append(currentScript)
            }
            sitePermissionsState.geolocationUserScript = userScript
        }
        if let provider = sitePermissionsState.geolocationProvider {
            userScript.delegate = provider
            return
        }
        guard isSitePermissionsEnabled,
              let dependencies = sitePermissionsDependenciesProvider(),
              makeSitePermissionsCoordinatorIfNeeded(dependencies: dependencies) != nil else {
            return
        }

        let provider = GeolocationProvider(
            systemPermissionClient: dependencies.systemPermissionClient,
            contextProvider: { [weak self] frame in
                self?.makeGeolocationSitePermissionContext(for: frame)
            },
            requestPermission: { [weak self] context, isMainFrame, completion in
                guard let self, let coordinator = sitePermissionsState.coordinator else {
                    completion(.deny(systemBlocks: []))
                    return
                }
                coordinator.request(
                    SitePermissionRequest(context: context, permissionTypes: [.location]),
                    promptHandler: sitePermissionsPromptHandler(frame: isMainFrame ? .main : .iframe),
                    completion: completion
                )
            },
            queryPermission: { [weak self] context in
                self?.sitePermissionsState.coordinator?.queryState(for: .location, context: context) ?? .denied
            }
        )
        provider.locationActivityHandler = { [weak self, weak coordinator = sitePermissionsState.coordinator] state in
            guard let coordinator else { return }
            let previousState = coordinator.captureStates[.location]
            coordinator.updateGeolocationCaptureState(state)
            if state == .active, previousState == nil || previousState == .inactive {
                self?.showSitePermissionGrantAnimation(for: [.location])
            }
        }
        sitePermissionsState.storeChangeCancellable = dependencies.store.changesPublisher
            .sink { [weak provider] _ in
                provider?.refreshPermissionStatuses()
            }
        sitePermissionsState.geolocationProvider = provider
        sitePermissionsState.isGeolocationBackgrounded = UIApplication.shared.applicationState == .background
        setSitePermissionsGeolocationActive(sitePermissionsState.isGeolocationActive)
        sitePermissionsState.geolocationActivitySubscription = notificationCenter.publisher(for: UIApplication.didEnterBackgroundNotification)
            .map { _ in true }
            .merge(with: notificationCenter.publisher(for: UIApplication.didBecomeActiveNotification).map { _ in false })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isBackgrounded in
                guard let self else { return }
                self.sitePermissionsState.isGeolocationBackgrounded = isBackgrounded
                self.setSitePermissionsGeolocationActive(self.sitePermissionsState.isGeolocationActive)
            }
        userScript.delegate = provider
    }

    func setSitePermissionsGeolocationActive(_ isActive: Bool) {
        sitePermissionsState.isGeolocationActive = isActive
        let isForeground = isActive && !sitePermissionsState.isGeolocationBackgrounded
        if !isForeground {
            sitePermissionsState.cancelGrantAnimation()
        }
        sitePermissionsState.geolocationProvider?.setIsActive(isForeground)
    }

    private func shouldActivateSitePermissionsGeolocation(in frame: GeolocationFrame) -> Bool {
        let host = frame.securityOrigin.host.lowercased()
        return !sitePermissionsState.isClosed
            && !isLinkPreview
            && !isError
            && frame.isAssociated(with: webView)
            && !host.isEmpty
            && SitePermissionSecurityOrigin(frame.securityOrigin).isPotentiallyTrustworthy
            && host != "duck.ai"
            && !host.hasSuffix(".duck.ai")
    }

    /// Cross-origin delegation is intentionally unsupported in v1 because the shim cannot reliably
    /// evaluate subframe response headers and `allow="geolocation"`. Revisit only with breakage evidence
    /// or an availability-gated OS-managed API; until then, native attribution denies every cross-origin frame.
    func makeGeolocationSitePermissionContext(for frame: GeolocationFrame) -> SitePermissionRequestContext? {
        guard !sitePermissionsState.isClosed,
              frame.isAssociated(with: webView),
              !isLinkPreview,
              !isError,
              !sitePermissionsState.isCommittedGeolocationPolicyBlocked,
              let topLevelSite = currentSitePermissionKey(),
              isSameOriginAsCommittedMainFrame(SitePermissionSecurityOrigin(frame.securityOrigin)) else {
            return nil
        }

        return SitePermissionRequestContext(
            tabID: tabModel.uid,
            topLevelSite: topLevelSite,
            requestingFrameID: frame.requestingFrameID,
            webContentProcessGeneration: sitePermissionsState.webContentProcessGeneration,
            navigationGeneration: sitePermissionsState.navigationGeneration
        )
    }

    func captureSitePermissionsGeolocationPolicy(from response: URLResponse, isForMainFrame: Bool) {
        guard isForMainFrame,
              sitePermissionsState.isMainFrameNavigationProvisional else { return }

        let header = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Permissions-Policy")
        sitePermissionsState.isProvisionalGeolocationPolicyBlocked = PermissionsPolicy(header: header).blocksGeolocation(for: response.url)
    }

    private func currentSitePermissionContext(tabID: String, requestingFrameID: UInt64) -> SitePermissionRequestContext? {
        let context: SitePermissionRequestContext
        if let pendingRequest = sitePermissionsState.pendingBridgeRequests.values
            .map({ ($0.context, $0.frame) })
            .first(where: { $0.0.tabID == tabID && $0.0.requestingFrameID == requestingFrameID }) {
            // WKFrameInfo exposes identity but no public liveness API. Holding the exact frame object,
            // together with navigation and process generations, is the strongest public validation;
            // same-document iframe removal cannot be observed here.
            guard pendingRequest.0.requestingFrameID
                    == UInt64(UInt(bitPattern: ObjectIdentifier(pendingRequest.1))) else { return nil }
            context = pendingRequest.0
        } else if let geolocationContext = sitePermissionsState.geolocationProvider?.currentContext(
            tabID: tabID,
            requestingFrameID: requestingFrameID
        ) {
            context = geolocationContext
        } else {
            return nil
        }

        guard tabID == tabModel.uid,
              context.webContentProcessGeneration == sitePermissionsState.webContentProcessGeneration,
              context.navigationGeneration == sitePermissionsState.navigationGeneration,
              context.topLevelSite == currentSitePermissionKey() else {
            return nil
        }
        return context
    }

    private func sitePermissionsPromptHandler(frame: SitePermissionsEvent.DialogFrame) -> SitePermissionsCoordinator.PromptHandler {
        sitePermissionsPromptHandlerOverride ?? { [weak self] prompt, completion in
            guard let self else {
                completion(.denyOnce)
                return
            }
            presentSitePermissionDialog(prompt, frame: frame, completion: completion)
        }
    }

    private func consumeMediaCapturePreapproval(for permissionTypes: Set<SitePermissionType>,
                                                origin: WKSecurityOrigin,
                                                frame: WKFrameInfo,
                                                webView: WKWebView) -> Bool {
        let webViewID = ObjectIdentifier(webView)
        pruneExpiredMediaCapturePreapprovals()
        let staleRequestIDs = sitePermissionsState.mediaCapturePreapprovals.filter {
            $0.webViewID != webViewID
                || $0.webContentProcessGeneration != sitePermissionsState.webContentProcessGeneration
                || $0.navigationGeneration != sitePermissionsState.navigationGeneration
        }.map(\.requestID)
        sitePermissionsState.handledBridgeRequestIDs.subtract(staleRequestIDs)
        sitePermissionsState.mediaCapturePreapprovals.removeAll { staleRequestIDs.contains($0.requestID) }

        let trustedOrigin = SitePermissionSecurityOrigin(frame.securityOrigin)
        // WebKit passes the top-level origin here; the requesting frame's origin is frame.securityOrigin.
        guard isSameOriginAsCommittedMainFrame(SitePermissionSecurityOrigin(origin)),
              let index = sitePermissionsState.mediaCapturePreapprovals.firstIndex(where: {
                  $0.permissionTypes == permissionTypes
                      && $0.origin == trustedOrigin
                      && $0.isMainFrame == frame.isMainFrame
                      && $0.webViewID == webViewID
              }) else {
            return false
        }
        let preapproval = sitePermissionsState.mediaCapturePreapprovals.remove(at: index)
        sitePermissionsState.handledBridgeRequestIDs.remove(preapproval.requestID)
        return true
    }

    private func pruneExpiredMediaCapturePreapprovals() {
        let now = sitePermissionsUptimeProvider()
        let expiredRequestIDs = sitePermissionsState.mediaCapturePreapprovals.filter {
            now - $0.createdAtUptime >= sitePermissionsState.preapprovalLifetime
        }.map(\.requestID)
        sitePermissionsState.handledBridgeRequestIDs.subtract(expiredRequestIDs)
        sitePermissionsState.mediaCapturePreapprovals.removeAll { expiredRequestIDs.contains($0.requestID) }
    }

    private func currentSitePermissionKey() -> SitePermissionKey? {
        guard !sitePermissionsState.isMainFrameNavigationProvisional else { return nil }
        return sitePermissionsState.committedMainFrameURL.flatMap(SitePermissionKey.init(committedURL:))
    }

    private func isCurrentSitePermissionsProvisionalNavigation(_ navigation: WKNavigation?) -> Bool {
        guard sitePermissionsState.isMainFrameNavigationProvisional else { return true }
        switch (sitePermissionsState.provisionalNavigation, navigation) {
        case let (current?, callback?):
            return current === callback
        case (nil, nil):
            return true
        default:
            return false
        }
    }

    private func presentSitePermissionDialog(_ prompt: SitePermissionPrompt,
                                             frame: SitePermissionsEvent.DialogFrame,
                                             completion: @escaping (SitePermissionPromptDecision) -> Void) {
        guard let viewModel = SitePermissionDialogViewModel(
                  prompt: prompt,
                  isDuckDuckGoSERP: prompt.permissionTypes == [.location]
                      && sitePermissionsState.committedMainFrameURL?.isDuckDuckGoSearch == true
              ),
              let pixelPermissionType = SitePermissionsEvent.PermissionType(prompt.permissionTypes) else {
            completion(.denyOnce)
            return
        }

        sitePermissionsState.dismissDialog(unansweredReason: .cancelled)
        let dialog = SitePermissionDialogView(viewModel: viewModel) { [weak self] action in
            guard let self else { return }
            sitePermissionsState.dialogHostingController?.fireImpression()
            fireSitePermissionsEvent(.permissionDialogClick(type: pixelPermissionType,
                                                             selection: action.pixelDialogSelection))
            sitePermissionsState.dismissDialog(unansweredReason: nil)
            completion(action.promptDecision)
        }
        let hostingController = SitePermissionDialogHostingController(
            rootView: dialog,
            pixelType: pixelPermissionType,
            frame: frame,
            uptime: { [weak self] in self?.sitePermissionsState.uptimeProvider() ?? ProcessInfo.processInfo.systemUptime },
            isVisible: { [weak self] in
                guard let self else { return false }
                return sitePermissionsState.dialogVisibilityOverride?() ?? isOnScreenForSitePermissionDialog
            },
            onImpression: { [weak self] in
                self?.fireSitePermissionsEvent(.permissionDialogImpression(type: pixelPermissionType))
            }
        )
        hostingController.view.backgroundColor = .clear
        hostingController.view.accessibilityViewIsModal = true
        hostingController.view.translatesAutoresizingMaskIntoConstraints = false

        sitePermissionsState.dialogHostingController = hostingController
        addChild(hostingController)
        view.addSubview(hostingController.view)
        NSLayoutConstraint.activate([
            hostingController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hostingController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hostingController.view.topAnchor.constraint(equalTo: view.topAnchor),
            hostingController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        hostingController.didMove(toParent: self)
        hostingController.updateVisibility()
    }

    private func presentSitePermissionRecovery(_ recovery: SitePermissionRecovery,
                                               completion: @escaping () -> Void) {
        sitePermissionsState.nextRecoveryToken &+= 1
        let recoveryToken = sitePermissionsState.nextRecoveryToken
        sitePermissionsState.recoveryToken = recoveryToken
        sitePermissionsState.recoveryCompletion = completion

        switch recovery {
        case .toast(let permissionTypes):
            guard let message = PermissionReminderDialogViewModel.sitePermissionToastMessage(for: permissionTypes) else {
                sitePermissionsState.finishRecovery(recoveryToken: recoveryToken)
                return
            }

            let messageView = ActionMessageView.presentTracked(
                message: message,
                presentationLocation: .withBottomBar(andAddressBarBottom: appSettings.currentAddressBarPosition.isBottom),
                onDidDismiss: { [weak self] in
                    guard self?.sitePermissionsState.recoveryToken == recoveryToken else { return }
                    self?.sitePermissionsState.recoveryMessageView = nil
                    self?.sitePermissionsState.finishRecovery(recoveryToken: recoveryToken)
                }
            )
            guard let messageView else {
                sitePermissionsState.finishRecovery(recoveryToken: recoveryToken)
                return
            }
            messageView.accessibilityIdentifier = "SitePermissions.Toast"
            sitePermissionsState.recoveryMessageView = messageView

        case .reminder(let permissionTypes):
            guard let viewModel = PermissionReminderDialogViewModel(sitePermissionTypes: permissionTypes),
                  let pixelPermissionType = SitePermissionsEvent.PermissionType(permissionTypes) else {
                sitePermissionsState.finishRecovery(recoveryToken: recoveryToken)
                return
            }

            let dialog = PermissionReminderDialogView(viewModel: viewModel) { [weak self] action in
                guard let self else { return }
                switch action {
                case .changePermissions:
                    fireSitePermissionsEvent(.permissionReminderDialog(type: pixelPermissionType, action: .settings))
                    fireSitePermissionsEvent(.permissionSystemSettingsOpened(type: pixelPermissionType))
                    sitePermissionsState.dismissRecovery(recoveryToken: recoveryToken)
                    openSitePermissionsSystemSettings()
                case .cancel:
                    fireSitePermissionsEvent(.permissionReminderDialog(type: pixelPermissionType, action: .cancel))
                    sitePermissionsState.dismissRecovery(recoveryToken: recoveryToken)
                case .hideVoiceSearch:
                    assertionFailure("Hide Voice Search is not available in a site permission reminder")
                    sitePermissionsState.dismissRecovery(recoveryToken: recoveryToken)
                }
            }
            let hostingController = UIHostingController(rootView: dialog)
            hostingController.view.backgroundColor = .clear
            hostingController.view.accessibilityViewIsModal = true
            hostingController.view.translatesAutoresizingMaskIntoConstraints = false

            addChild(hostingController)
            view.addSubview(hostingController.view)
            NSLayoutConstraint.activate([
                hostingController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                hostingController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                hostingController.view.topAnchor.constraint(equalTo: view.topAnchor),
                hostingController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
            ])
            hostingController.didMove(toParent: self)
            sitePermissionsState.recoveryHostingController = hostingController
            fireSitePermissionsEvent(.permissionReminderDialog(type: pixelPermissionType, action: .shown))
        }
    }

    private func fireSitePermissionsEvent(_ event: SitePermissionsEvent) {
        sitePermissionsState.eventHandler(event)
    }

    func openSitePermissionsSystemSettings(for permissionTypes: Set<SitePermissionType>) {
        if let pixelPermissionType = SitePermissionsEvent.PermissionType(permissionTypes) {
            fireSitePermissionsEvent(.permissionSystemSettingsOpened(type: pixelPermissionType))
        }
        openSitePermissionsSystemSettings()
    }

    private func openSitePermissionsSystemSettings() {
        if let sitePermissionsSystemSettingsOpenerOverride {
            sitePermissionsSystemSettingsOpenerOverride()
            return
        }
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

// MARK: - MediaCaptureUserScriptDelegate

extension TabViewController: MediaCaptureUserScriptDelegate {

    var isMediaCapturePermissionHandlingEnabled: Bool {
        isSitePermissionsEnabled
    }

    func configureSitePermissionsMediaCapture(with userScript: MediaCaptureUserScript) {
        sitePermissionsState.mediaCaptureUserScript = userScript
        userScript.delegate = self
    }

    func mediaCaptureUserScript(_ userScript: MediaCaptureUserScript,
                                requestPermissionFor permissionTypes: Set<SitePermissionType>,
                                requestID: String,
                                topLevelOrigin: SitePermissionSecurityOrigin,
                                in frame: WKFrameInfo,
                                webView: WKWebView) async -> MediaCaptureBridgeDecision {
        guard isSitePermissionsEnabled else {
            return .bypass
        }

        let origin = SitePermissionSecurityOrigin(frame.securityOrigin)
        if Self.isDuckAIMicrophoneAutoGrantEligible(protocolName: frame.securityOrigin.protocol,
                                                    host: origin.host,
                                                    isMainFrame: frame.isMainFrame,
                                                    permissionTypes: permissionTypes) {
            return .bypass
        }

        pruneExpiredMediaCapturePreapprovals()
        guard webView === self.webView,
              !isLinkPreview,
              // Cross-origin frames may ask too: WebKit enforces iframe delegation before capture,
              // and the prompt and saved decision belong to the top-level site. The request must come
              // from the committed page, not from one the tab is leaving.
              origin.isPotentiallyTrustworthy,
              isSameOriginAsCommittedMainFrame(frame.isMainFrame ? origin : topLevelOrigin),
              sitePermissionsState.committedMediaPolicyBlocks.isDisjoint(with: permissionTypes),
              sitePermissionsState.pendingBridgeRequests[requestID] == nil,
              !sitePermissionsState.handledBridgeRequestIDs.contains(requestID),
              sitePermissionsState.handledBridgeRequestIDs.count < sitePermissionsState.maximumOutstandingBridgeRequests,
              isSupportedMediaCapturePermissionTypes(permissionTypes),
              let topLevelSite = currentSitePermissionKey(),
              let dependencies = sitePermissionsDependenciesProvider(),
              let coordinator = makeSitePermissionsCoordinatorIfNeeded(dependencies: dependencies) else {
            return .deny
        }
        sitePermissionsState.handledBridgeRequestIDs.insert(requestID)

        let context = SitePermissionRequestContext(
            tabID: tabModel.uid,
            topLevelSite: topLevelSite,
            requestingFrameID: UInt64(UInt(bitPattern: ObjectIdentifier(frame))),
            webContentProcessGeneration: sitePermissionsState.webContentProcessGeneration,
            navigationGeneration: sitePermissionsState.navigationGeneration
        )

        return await withCheckedContinuation { continuation in
            sitePermissionsState.pendingBridgeRequests[requestID] = SitePermissionsState.PendingBridgeRequest(
                context: context,
                frame: frame,
                permissionTypes: permissionTypes,
                origin: origin,
                webViewID: ObjectIdentifier(webView),
                continuation: continuation
            )
            coordinator.request(
                SitePermissionRequest(context: context, permissionTypes: permissionTypes),
                promptHandler: sitePermissionsPromptHandler(frame: frame.isMainFrame ? .main : .iframe),
                completion: { [weak self] resolution in
                    self?.resolveMediaCaptureBridgeRequest(requestID, resolution: resolution)
                }
            )
        }
    }

    private func resolveMediaCaptureBridgeRequest(_ requestID: String,
                                                  resolution: SitePermissionResolution) {
        guard let pendingRequest = sitePermissionsState.pendingBridgeRequests[requestID] else { return }
        guard resolution == .grant,
              currentSitePermissionContext(tabID: pendingRequest.context.tabID,
                                           requestingFrameID: pendingRequest.context.requestingFrameID) == pendingRequest.context,
              let webView,
              ObjectIdentifier(webView) == pendingRequest.webViewID else {
            sitePermissionsState.pendingBridgeRequests[requestID] = nil
            sitePermissionsState.handledBridgeRequestIDs.remove(requestID)
            pendingRequest.continuation.resume(returning: .deny)
            return
        }

        sitePermissionsState.pendingBridgeRequests[requestID] = nil
        sitePermissionsState.mediaCapturePreapprovals.append(SitePermissionsState.MediaCapturePreapproval(
            requestID: requestID,
            permissionTypes: pendingRequest.permissionTypes,
            origin: pendingRequest.origin,
            isMainFrame: pendingRequest.frame.isMainFrame,
            webViewID: pendingRequest.webViewID,
            webContentProcessGeneration: pendingRequest.context.webContentProcessGeneration,
            navigationGeneration: pendingRequest.context.navigationGeneration,
            createdAtUptime: sitePermissionsUptimeProvider()
        ))
        pendingRequest.continuation.resume(returning: .allow)
    }

    /// Duck.ai voice chat gets microphone access without a site prompt. Only microphone-only requests
    /// from the top-level Duck.ai document over HTTPS qualify; camera, combined capture, subframes and
    /// other DuckDuckGo subdomains go through the normal permission flow.
    static func isDuckAIMicrophoneAutoGrantEligible(protocolName: String,
                                                    host: String,
                                                    isMainFrame: Bool,
                                                    permissionTypes: Set<SitePermissionType>?) -> Bool {
        let host = host.lowercased()
        return permissionTypes == [.microphone]
            && isMainFrame
            && protocolName.lowercased() == "https"
            && (host == "duck.ai" || host == "duckduckgo.com")
    }

    private func isSupportedMediaCapturePermissionTypes(_ permissionTypes: Set<SitePermissionType>) -> Bool {
        permissionTypes == [.camera]
            || permissionTypes == [.microphone]
            || permissionTypes == [.camera, .microphone]
    }

    private func isSameOriginAsCommittedMainFrame(_ origin: SitePermissionSecurityOrigin) -> Bool {
        guard origin.isPotentiallyTrustworthy,
              let committedURL = sitePermissionsState.committedMainFrameURL,
              let topLevelOrigin = SitePermissionSecurityOrigin(committedURL) else {
            return false
        }
        return origin == topLevelOrigin
    }

    func captureSitePermissionsMediaPolicy(from response: URLResponse, isForMainFrame: Bool) {
        guard isForMainFrame, sitePermissionsState.isMainFrameNavigationProvisional else { return }
        let header = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Permissions-Policy")
        sitePermissionsState.provisionalMediaPolicyBlocks = PermissionsPolicy(header: header).blockedMediaTypes
    }
}
