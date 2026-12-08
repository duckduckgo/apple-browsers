//
//  AutoconsentUserScript.swift
//  DuckDuckGo
//
//  Copyright © 2023 DuckDuckGo. All rights reserved.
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

import WebKit
import Common
import FoundationExtensions
import Core
import PrivacyConfig
import UserScript
import PrivacyDashboard
import os.log
import PixelKit
import Combine
import WebExtensions
import FeatureFlags_iOS

protocol AutoconsentPreferences {
    var cookiePopupPreference: CookiePopupPreference { get set }
}

extension AppUserDefaults: AutoconsentPreferences { }

protocol AutoconsentUserScriptDelegate: AnyObject {
    func autoconsentUserScript(consentStatus: CookieConsentInfo)
}

protocol UserScriptWithAutoconsent: UserScript {
    var delegate: AutoconsentUserScriptDelegate? { get set }
}

// @available(macOS 11, *)
final class AutoconsentUserScript: NSObject, WKScriptMessageHandlerWithReply, UserScriptWithAutoconsent {

    struct UserInfoKeys {
        static let topURL = "com.duckduckgo.autoconsent.top-url"
        static let isCosmetic = "com.duckduckgo.autoconsent.is-cosmetic"
    }

    var injectionTime: WKUserScriptInjectionTime { .atDocumentStart }
    var forMainFrameOnly: Bool { false }

    weak var selfTestWebView: WKWebView?
    var selfTestFrameInfo: WKFrameInfo?

    var topUrl: URL? {
        didSet { siteRank = siteRankLookup.siteRank(for: topUrl) }
    }
    private let siteRankLookup = CPMSiteRankLookup()
    private lazy var siteRank = siteRankLookup.siteRank(for: topUrl)
    var preferences: AutoconsentPreferences

    /// This gets set when the script is injected via didInstallContentRuleLists calls.
    var management: AutoconsentManaging?

    // Reload loop detection state (per-tab)
    private var lastHandledCMPName: String?
    private var reloadLoopDetected: Bool = false
    private var consentHeuristicEnabled: Bool?
    private var consentHeuristicMode: String?
    private var cpmStage: CookieConsentCPMStage = .notStarted
    private var lastConsentStatus: CookieConsentInfo?

    public var messageNames: [String] { MessageName.allCases.map(\.rawValue) }
    let source: String
    private let config: PrivacyConfiguration
    private let ignoreNonHTTPURLs: Bool
    private let webExtensionAvailability: WebExtensionAvailabilityProviding?
    private let featureFlagger: FeatureFlagger?
    weak var delegate: AutoconsentUserScriptDelegate?

    // Publisher for cookie popup managed events
    private let popupManagedSubject = PassthroughSubject<AutoconsentDoneMessage, Never>()
    public var popupManagedPublisher: AnyPublisher<AutoconsentDoneMessage, Never> {
        popupManagedSubject.eraseToAnyPublisher()
    }

    init(config: PrivacyConfiguration,
         preferences: AutoconsentPreferences = AppUserDefaults(),
         ignoreNonHTTPURLs: Bool = true,
         webExtensionAvailability: WebExtensionAvailabilityProviding? = nil,
         featureFlagger: FeatureFlagger? = nil,
         isBlankFrameOptimized: Bool = false) {
        Logger.autoconsent.debug("Initialising autoconsent userscript")
        do {
            source = try Self.loadJS(Self.scriptName(isBlankFrameOptimized: isBlankFrameOptimized), from: .main, withReplacements: [:])
        } catch {
            if let error = error as? UserScriptError {
                error.fireLoadJSFailedPixelIfNeeded()
            }
            fatalError("Failed to load JS for AutoconsentUserScript: \(error.localizedDescription)")
        }
        self.config = config
        self.preferences = preferences
        self.ignoreNonHTTPURLs = ignoreNonHTTPURLs
        self.webExtensionAvailability = webExtensionAvailability
        self.featureFlagger = featureFlagger
        super.init()
    }

    private static func scriptName(isBlankFrameOptimized: Bool) -> String {
        isBlankFrameOptimized ? "autoconsent-bundle-skip-blank-frames" : "autoconsent-bundle"
    }

    @MainActor
    func refreshDashboardState(consentManaged: Bool, cosmetic: Bool?, optoutFailed: Bool?, selftestFailed: Bool?, consentReloadLoop: Bool?, consentRule: String?, consentHeuristicEnabled: Bool?) {
        let consentStatus = CookieConsentInfo(
            consentManaged: consentManaged,
            cosmetic: cosmetic,
            optoutFailed: optoutFailed,
            selftestFailed: selftestFailed,
            consentReloadLoop: consentReloadLoop,
            consentRule: consentRule,
            consentHeuristicEnabled: consentHeuristicEnabled,
            cpmExtensionLoaded: webExtensionAvailability?.isAutoconsentExtensionAvailable == true,
            cpmStage: cpmStage,
            cpmConfigVersion: config.version ?? ""
        )
        lastConsentStatus = consentStatus
        Logger.autoconsent.debug("Refreshing dashboard state: \(String(describing: consentStatus))")
        self.delegate?.autoconsentUserScript(consentStatus: consentStatus)
    }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        // this is never used because macOS <11 is not supported by autoconsent
    }

    @MainActor
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        return handleMessage(replyHandler: replyHandler, message: message)
    }
}

extension AutoconsentUserScript {
    enum MessageName: String, CaseIterable {
        case `init`
        case cmpDetected
        case eval
        case popupFound
        case optOutResult
        case optInResult
        case selfTestResult
        case autoconsentDone
        case autoconsentError
        case report
    }

    struct InitMessage: Codable {
        let type: String
        let url: String
    }

    struct CmpDetectedMessage: Codable {
        let type: String
        let cmp: String
        let url: String
    }

    struct EvalMessage: Codable {
        let type: String
        let id: String
        let code: String
    }

    struct PopupFoundMessage: Codable {
        let type: String
        let cmp: String
        let url: String
    }

    struct OptOutResultMessage: Codable {
        let type: String
        let cmp: String
        let result: Bool
        let scheduleSelfTest: Bool
        let url: String
    }

    struct OptInResultMessage: Codable {
        let type: String
        let cmp: String
        let result: Bool
        let scheduleSelfTest: Bool
        let url: String
    }

    struct SelfTestResultMessage: Codable {
        let type: String
        let cmp: String
        let result: Bool
        let url: String
    }

    struct AutoconsentDoneMessage: Codable {
        let type: String
        let cmp: String
        let url: String
        let isCosmetic: Bool
    }

    struct AutoconsentReportState: Codable {
        let lifecycle: String
        let detectedCmps: [String]
        let heuristicPatterns: [String]
        let heuristicSnippets: [String]
        let detectedPopups: [String]
    }

    struct AutoconsentReportMessage: Codable {
        let type: String
        let instanceId: String
        let state: AutoconsentReportState
    }

    func decodeMessageBody<Input: Any, Target: Codable>(from message: Input) -> Target? {
        do {
            let json = try JSONSerialization.data(withJSONObject: message)
            return try JSONDecoder().decode(Target.self, from: json)
        } catch {
            Logger.autoconsent.error("Error decoding message body: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}

// @available(macOS 11, *)
extension AutoconsentUserScript {
    @MainActor
    func handleMessage(replyHandler: @escaping (Any?, String?) -> Void,
                       message: WKScriptMessage) {
        guard let messageName = MessageName(rawValue: message.name) else {
            replyHandler(nil, "Unknown message type")
            return
        }

        switch messageName {
        case MessageName.`init`:
            handleInit(message: message, replyHandler: replyHandler)
        case MessageName.eval:
            handleEval(message: message, replyHandler: replyHandler)
        case MessageName.popupFound:
            handlePopupFound(message: message, replyHandler: replyHandler)
        case MessageName.optOutResult:
            handleOptOutResult(message: message, replyHandler: replyHandler)
        case MessageName.optInResult:
            // this is not supported in browser
            Logger.autoconsent.debug("ignoring optInResult: \(String(describing: message.body))")
            replyHandler(nil, "opt-in is not supported")
        case MessageName.cmpDetected:
            // no need to do anything here
            replyHandler([ "type": "ok" ], nil) // this is just to prevent a Promise rejection
        case MessageName.selfTestResult:
            handleSelfTestResult(message: message, replyHandler: replyHandler)
        case MessageName.autoconsentDone:
            handleAutoconsentDone(message: message, replyHandler: replyHandler)
        case MessageName.autoconsentError:
            handleAutoconsentError(message: message, replyHandler: replyHandler)
        case .report:
            handleReport(message: message, replyHandler: replyHandler)
        }
    }

    @MainActor
    func handleInit(message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        // CPM rule-count measurement only: time the handler, its rule filtering and the reply call.
        let cpmStart = CPMPerfLog.nowMs()
        let cpmStartEpoch = CPMPerfLog.epochMs()
        var cpmFilterMs: Double?
        let cpmLog = { [config, webExtensionAvailability] (outcome: String, replyCallMs: Double?, reply: Any?) in
            let end = CPMPerfLog.nowMs()
            let extensionActive = webExtensionAvailability?.isAutoconsentExtensionAvailable == true
            CPMPerfLog.log([
                "kind": "init",
                "impl": extensionActive ? "embedded" : "legacy",
                "source": "legacyScript",
                "set": CPMPerfLog.ruleSetLabel(configIdentifier: config.identifier),
                "nativeConfigVersion": config.version,
                "outcome": outcome,
                "pageUrl": message.webView?.url?.absoluteString as Any,
                "frameUrl": message.frameInfo.request.url?.absoluteString as Any,
                "url": (message.body as? [String: Any])?["url"] as Any,
                "instanceId": (message.body as? [String: Any])?["instanceId"] as Any,
                "mainFrame": message.frameInfo.isMainFrame,
                "handlerStartEpochMs": cpmStartEpoch,
                "handlerMs": end - cpmStart,
                "filterMs": cpmFilterMs as Any,
                "replyCallMs": replyCallMs as Any
            ], measureBytesOf: reply)
        }
        let cpmReply = { (outcome: String, reply: Any?, error: String?) in
            let replyStart = CPMPerfLog.nowMs()
            replyHandler(reply, error)
            cpmLog(outcome, CPMPerfLog.nowMs() - replyStart, reply)
        }

        guard let messageData: InitMessage = decodeMessageBody(from: message.body),
              let url = URL(string: messageData.url) else {
            assertionFailure("Received a malformed message from autoconsent")
            cpmReply("malformed", nil, "cannot decode message")
            return
        }

        if ignoreNonHTTPURLs && !url.isHttp && !url.isHttps {
            // ignore special schemes
            Logger.autoconsent.debug("Ignoring special URL scheme: \(messageData.url)")
            cpmReply("nonHttp", [ "type": "ok" ], nil) // this is just to prevent a Promise rejection
            return
        }

        if webExtensionAvailability?.isAutoconsentExtensionAvailable == true {
            Logger.autoconsent.debug("Web extension active, deferring autoconsent to extension")
            cpmReply("deferredToExtension", [ "type": "ok" ], nil)
            return
        }

        if message.frameInfo.isMainFrame {
            resetCPMDiagnostics()
        }

        // do the navigation check before checking user settings or whether the domain is allowlisted
        checkMainFrameNavigation(message: message, url: url)

        if preferences.cookiePopupPreference == .off {
            // this will only happen if the user has just declined a prompt in this tab
            cpmReply("settingOff", [ "type": "ok" ], nil) // this is just to prevent a Promise rejection
            if message.frameInfo.isMainFrame {
                cpmStage = .settingDisabled
                refreshCPMDiagnostics()
            }
            return
        }

        self.consentHeuristicEnabled = isHeuristicActionEnabled()
        self.consentHeuristicMode = heuristicModeValue()

        let topURLDomain = message.webView?.url?.host
        guard config.isFeature(.autoconsent, enabledForDomain: topURLDomain) else {
            Logger.autoconsent.info("disabled for site: \(url.shortDescription)")
            cpmReply("siteDisabled", [ "type": "ok" ], nil) // this is just to prevent a Promise rejection
            if message.frameInfo.isMainFrame {
                cpmStage = .siteDisabled
                refreshCPMDiagnostics()
                firePixel(pixel: .disabledForSite)
            }
            return
        }

        if message.frameInfo.isMainFrame {
            cpmStage = .initReceived
            // reset dashboard state
            refreshDashboardState(
                // keep "cookies managed" if we did it for this site since app launch
                consentManaged: management?.sitesNotifiedCache.contains(url.host ?? "") ?? false,
                cosmetic: nil,
                optoutFailed: nil,
                selftestFailed: nil,
                consentReloadLoop: reloadLoopDetected,
                consentRule: lastHandledCMPName, // this will be non-null in case of a reload loop
                consentHeuristicEnabled: consentHeuristicEnabled
            )
            firePixel(pixel: .acInit)
        }
        let remoteConfig = self.config.settings(for: .autoconsent)
        let disabledCMPs = remoteConfig["disabledCMPs"] as? [String] ?? []

        var autoAction: String?
        if reloadLoopDetected {
            // prevent further reloads
            Logger.autoconsent.debug("Reload loop prevention: disabling autoAction for \(messageData.url)")
        } else {
            autoAction = "optOut"
        }

        let cpmFilterStart = CPMPerfLog.nowMs()
        let compactRules = AutoconsentCompactRuleFilter.ruleList(remoteConfig["compactRuleList"],
                                                                 frameURL: messageData.url,
                                                                 isMainFrame: message.frameInfo.isMainFrame)
        cpmFilterMs = CPMPerfLog.nowMs() - cpmFilterStart
        cpmReply("initResp", [
            "type": "initResp",
            "rules": [
                "compact": compactRules
            ],
            "config": [
                "enabled": true,
                "autoAction": autoAction,
                "disabledCmps": disabledCMPs,
                "enablePrehide": true,
                "enableCosmeticRules": true,
                "detectRetries": 20,
                "isMainWorld": false,
                "enableHeuristicDetection": true,
                "heuristicMode": consentHeuristicMode ?? "off",
                "enableHeuristicHitTest": featureFlagger?.isFeatureOn(.heuristicHitTest) ?? false,
                "enablePopupMutationObserver": featureFlagger?.isFeatureOn(.popupMutationObserver) ?? false,
                "heuristicPopupSearchTimeout": Self.heuristicPopupSearchTimeout(from: remoteConfig)
            ] as [String: Any?]
        ] as [String: Any?], nil)
    }

    /// CPM rule-count measurement only: logs a `report` that carries the instrumented bundle's `cpmPerf` snapshot.
    @MainActor
    private func logCPMPerfReport(message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let perf = body["cpmPerf"] else { return }
        let extensionActive = webExtensionAvailability?.isAutoconsentExtensionAvailable == true
        CPMPerfLog.log([
            "kind": "report",
            "impl": extensionActive ? "embedded" : "legacy",
            "source": "legacyScript",
            "set": CPMPerfLog.ruleSetLabel(configIdentifier: config.identifier),
            "nativeConfigVersion": config.version,
            "pageUrl": message.webView?.url?.absoluteString as Any,
            "frameUrl": message.frameInfo.request.url?.absoluteString as Any,
            "url": body["url"] as Any,
            "mainFrame": message.frameInfo.isMainFrame,
            "instanceId": body["instanceId"] as Any,
            "receivedAtEpochMs": CPMPerfLog.epochMs(),
            "cpmPerf": perf
        ])
    }

    @MainActor
    func handleEval(message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        guard let messageData: EvalMessage = decodeMessageBody(from: message.body) else {
            replyHandler(nil, "cannot decode message")
            return
        }
        let script = """
        (() => {
        try {
            return !!(\(messageData.code));
        } catch (e) {
          // ignore any errors
          return;
        }
        })();
        """

        if let webview = message.webView {
            webview.evaluateJavaScript(script, in: message.frameInfo, in: WKContentWorld.page, completionHandler: { (result) in
                switch result {
                case.failure(let error):
                    replyHandler(nil, "Error snippet: \(error)")
                case.success(let value):
                    replyHandler(
                        [
                            "type": "evalResp",
                            "id": messageData.id,
                            "result": value
                        ],
                        nil
                    )
                }
            })
        } else {
            replyHandler(nil, "missing frame target")
        }
    }

    @MainActor
    func handlePopupFound(message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        guard let messageData: PopupFoundMessage = decodeMessageBody(from: message.body) else {
            assertionFailure("Received a malformed message from autoconsent")
            replyHandler(nil, "cannot decode message")
            return
        }
        Logger.autoconsent.debug("Cookie popup found: \(String(describing: messageData))")
        firePixel(pixel: .popupFound)
        cpmStage = .popupFound

        // Check for reload loop
        detectReloadLoop(cmpName: messageData.cmp)
        refreshCPMDiagnostics()

        replyHandler([ "type": "ok" ], nil) // this is just to prevent a Promise rejection
    }

    @MainActor
    func handleOptOutResult(message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        guard let messageData: OptOutResultMessage = decodeMessageBody(from: message.body) else {
            replyHandler(nil, "cannot decode message")
            return
        }
        Logger.autoconsent.debug("opt-out result: \(String(describing: messageData))")

        if !messageData.result {
            cpmStage = .optoutFailed
            refreshDashboardState(
                consentManaged: true,
                cosmetic: nil,
                optoutFailed: true,
                selftestFailed: nil,
                consentReloadLoop: reloadLoopDetected,
                consentRule: messageData.cmp,
                consentHeuristicEnabled: consentHeuristicEnabled
            )
            firePixel(pixel: .errorOptoutFailed)
        } else if messageData.scheduleSelfTest {
            // save a reference to the webview and frame for self-test
            selfTestWebView = message.webView
            selfTestFrameInfo = message.frameInfo
        }

        replyHandler([ "type": "ok" ], nil) // this is just to prevent a Promise rejection
    }

    @MainActor
    func handleAutoconsentDone(message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        // report a managed popup
        guard let messageData: AutoconsentDoneMessage = decodeMessageBody(from: message.body),
              let url = URL(string: messageData.url.replacing(regex: "file://", with: "http://localhost")),
              let host = url.host else {
            assertionFailure("Received a malformed message from autoconsent")
            replyHandler(nil, "cannot decode message")
            return
        }
        Logger.autoconsent.debug("opt-out successful: \(String(describing: messageData))")
        cpmStage = .done

        // Remember the last handled CMP for reload loop detection
        rememberLastHandledCMP(
            cmpName: messageData.cmp,
            isCosmetic: messageData.isCosmetic
        )

        refreshDashboardState(
            consentManaged: true,
            cosmetic: messageData.isCosmetic,
            optoutFailed: false,
            selftestFailed: nil,
            consentReloadLoop: reloadLoopDetected,
            consentRule: messageData.cmp,
            consentHeuristicEnabled: consentHeuristicEnabled
        )
        if messageData.cmp.hasPrefix("HEURISTIC") {
            firePixel(pixel: .doneHeuristic)
        } else {
            firePixel(pixel: messageData.isCosmetic ? .doneCosmetic : .done)
        }

        // Emit event through publisher
        popupManagedSubject.send(messageData)

        // remember that we did it for this site
        management?.sitesNotifiedCache.insert(host)

        // post popover notification on main thread
        Logger.autoconsent.debug("bragging that we closed a popup")
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .newSiteCookiesManaged, object: self, userInfo: [
                UserInfoKeys.topURL: self.topUrl ?? url,
                UserInfoKeys.isCosmetic: messageData.isCosmetic
            ])
        }
        firePixel(pixel: messageData.isCosmetic ? .animationShownCosmetic : .animationShown)

        replyHandler([ "type": "ok" ], nil) // this is just to prevent a Promise rejection

        if let selfTestWebView = selfTestWebView,
           let selfTestFrameInfo = selfTestFrameInfo {
            Logger.autoconsent.debug("requesting self-test in: \(messageData.url)")
            selfTestWebView.evaluateJavaScript(
                "window.autoconsentMessageCallback({ type: 'selfTest' })",
                in: selfTestFrameInfo,
                in: WKContentWorld.defaultClient,
                completionHandler: { (result) in
                    switch result {
                    case.failure(let error):
                        Logger.autoconsent.error("Error running self-test: \(error.localizedDescription, privacy: .public)")
                    case.success:
                        Logger.autoconsent.debug("self-test requested")
                    }
                }
            )
        } else {
            Logger.autoconsent.debug("no self-test scheduled in this tab")
        }
        selfTestWebView = nil
        selfTestFrameInfo = nil
    }

    @MainActor
    func handleSelfTestResult(message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        guard let messageData: SelfTestResultMessage = decodeMessageBody(from: message.body) else {
            replyHandler(nil, "cannot decode message")
            return
        }
        // store self-test result
        Logger.autoconsent.debug("self-test result: \(String(describing: messageData))")
        refreshDashboardState(
            consentManaged: true,
            cosmetic: nil,
            optoutFailed: false,
            selftestFailed: messageData.result,
            consentReloadLoop: reloadLoopDetected,
            consentRule: messageData.cmp,
            consentHeuristicEnabled: consentHeuristicEnabled
        )
        firePixel(pixel: messageData.result ? .selfTestOk : .selfTestFail)
        replyHandler([ "type": "ok" ], nil) // this is just to prevent a Promise rejection
    }

    @MainActor
    private func handleAutoconsentError(message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        Logger.autoconsent.error("Autoconsent error: \(String(describing: message.body))")
        // Currently the only type of error that can be sent here is due to multiple popups on the page.
        firePixel(pixel: .errorMultiplePopups)
        replyHandler([ "type": "ok" ], nil)
    }

    @MainActor
    private func handleReport(message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        logCPMPerfReport(message: message)
        guard let report: AutoconsentReportMessage = decodeMessageBody(from: message.body) else {
            replyHandler(nil, "cannot decode message")
            return
        }
        guard let management else {
            Logger.autoconsent.error("Cache not properly set")
            PixelKit.fire(AutoconsentPixel.errorCacheNotSet, frequency: .daily)
            replyHandler(nil, "Cache not properly set")
            return
        }
        let heuristicMatch = report.state.heuristicPatterns.count > 0 || report.state.heuristicSnippets.count > 0
        if message.frameInfo.isMainFrame && heuristicMatch && !management.detectedByPatternsCache.contains(report.instanceId) {
                    management.detectedByPatternsCache.insert(report.instanceId)
            firePixel(pixel: .detectedByPatterns)
        }

        if message.frameInfo.isMainFrame && heuristicMatch && report.state.detectedPopups.count > 0 && !management.detectedByBothCache.contains(report.instanceId) {
            management.detectedByBothCache.insert(report.instanceId)
            firePixel(pixel: .detectedByBoth)
        }

        if message.frameInfo.isMainFrame && !heuristicMatch && report.state.detectedPopups.count > 0 && !management.detectedOnlyRulesCache.contains(report.instanceId) {
            management.detectedOnlyRulesCache.insert(report.instanceId)
            firePixel(pixel: .detectedOnlyRules)
        }
        replyHandler([ "type": "ok" ], nil)
    }

    func firePixel(pixel: AutoconsentPixel) {
        var additionalParams: [String: String] = [:]
        if let consentHeuristicMode {
            additionalParams["consentHeuristicEnabled"] = consentHeuristicMode
        }

        // Add fromExtension=0 when web extensions are available but autoconsent extension is not
        if webExtensionAvailability?.isAvailable == true &&
           webExtensionAvailability?.isAutoconsentExtensionAvailable == false &&
           config.isSubfeatureEnabled(WebExtensionsSubfeature.embeddedRollout, defaultValue: true) {
            additionalParams["fromExtension"] = "0"
        }

        management?.firePixel(pixel: pixel, siteRank: siteRank, additionalParameters: additionalParams)
    }

    @MainActor
    private func resetCPMDiagnostics() {
        cpmStage = .notStarted
        consentHeuristicEnabled = nil
        consentHeuristicMode = nil
        lastConsentStatus = nil
    }

    @MainActor
    private func refreshCPMDiagnostics() {
        let lastConsentStatus = lastConsentStatus
        refreshDashboardState(
            consentManaged: lastConsentStatus?.consentManaged ?? (management?.sitesNotifiedCache.contains(topUrl?.host ?? "") ?? false),
            cosmetic: lastConsentStatus?.cosmetic,
            optoutFailed: lastConsentStatus?.optoutFailed,
            selftestFailed: lastConsentStatus?.selftestFailed,
            consentReloadLoop: reloadLoopDetected || (lastConsentStatus?.consentReloadLoop ?? false),
            consentRule: lastConsentStatus?.consentRule ?? lastHandledCMPName,
            consentHeuristicEnabled: lastConsentStatus?.consentHeuristicEnabled ?? consentHeuristicEnabled
        )
    }

    @MainActor
    private func isHeuristicActionEnabled() -> Bool? {
        guard let featureFlagger else {
            Logger.autoconsent.debug("heuristic action: no feature flagger configured")
            return nil
        }
        let isEnabled = featureFlagger.isFeatureOn(.heuristicAction)
        Logger.autoconsent.debug("heuristic action enabled: \(isEnabled)")
        return isEnabled
    }

    static let defaultHeuristicPopupSearchTimeout = 100

    static func heuristicPopupSearchTimeout(from settings: PrivacyConfigurationData.PrivacyFeature.FeatureSettings) -> Int {
        guard let timeout = settings["heuristicPopupSearchTimeout"] as? Int, timeout > 0 else {
            return defaultHeuristicPopupSearchTimeout
        }
        return timeout
    }

    @MainActor
    private func heuristicModeValue() -> String {
        if !(consentHeuristicEnabled ?? false) {
            return "off"
        }
        if preferences.cookiePopupPreference == .max {
            return "tier2"
        }
        if preferences.cookiePopupPreference == .default {
            return "tier1"
        }
        return "off"
    }

    @MainActor
    private func checkMainFrameNavigation(message: WKScriptMessage, url: URL) {
        guard message.frameInfo.isMainFrame else { return }

        Logger.autoconsent.debug("Main frame navigated from \(String(describing: self.topUrl)) to \(String(describing: url))")
        let urlChanged = !urlsMatchIgnoringQuery(url, topUrl)
        if urlChanged {
            Logger.autoconsent.debug("Main frame navigated to a different page \(url), clearing reload loop state")
            clearReloadLoopState()
        }
        topUrl = url
    }

    /// Detects a reload loop
    /// - Parameters:
    ///   - cmpName: The name of the CMP that was detected
    private func detectReloadLoop(cmpName: String) {
        // Reload loop is when we catch the same CMP from the same top URL without a navigation in between.
        // At this point we know that the top URL hasn't changed (that's tracked in handleInit), so we can just check the CMP name.
        if !reloadLoopDetected && cmpName == lastHandledCMPName {
            Logger.autoconsent.debug("Reload loop detected: CMP \(cmpName) on \(String(describing: self.topUrl))")
            reloadLoopDetected = true
            firePixel(pixel: .errorReloadLoop)
        }
    }

    /// Stores the URL and CMP name after a popup was successfully handled
    /// - Parameters:
    ///   - cmpName: The name of the CMP that was handled
    ///   - isCosmetic: Whether this was a cosmetic rule (cosmetic rules don't trigger reload loops)
    private func rememberLastHandledCMP(cmpName: String, isCosmetic: Bool) {
        if isCosmetic {
            // Cosmetic rules can trigger on every page load and never cause reload loops
            Logger.autoconsent.debug("Cosmetic rule handled, not storing for reload loop detection")
            clearReloadLoopState()
            return
        }

        if lastHandledCMPName != cmpName {
            Logger.autoconsent.debug("Last handled CMP is changed from \(String(describing: self.lastHandledCMPName)) to \(cmpName), clearing reload loop state")
            clearReloadLoopState()
        }
        Logger.autoconsent.debug("Recording popup handled: CMP \(cmpName) on \(String(describing: self.topUrl))")
        lastHandledCMPName = cmpName
    }

    /// Clears the reload loop detection state
    private func clearReloadLoopState() {
        lastHandledCMPName = nil
        reloadLoopDetected = false
    }

    /// Compares two URL strings ignoring query parameters and fragments
    /// - Parameters:
    ///   - url1: First URL string
    ///   - url2: Second URL string
    /// - Returns: True if protocol, host, and path match, false otherwise
    private func urlsMatchIgnoringQuery(_ url1: URL?, _ url2: URL?) -> Bool {
        guard let url1 = url1, let url2 = url2 else {
            return false
        }
        return url1.scheme == url2.scheme &&
               url1.host == url2.host &&
               url1.path == url2.path
    }
}

extension NSNotification.Name {
    static let newSiteCookiesManaged: NSNotification.Name = Notification.Name(rawValue: "com.duckduckgo.notification.new-site-cookies-managed")
}
