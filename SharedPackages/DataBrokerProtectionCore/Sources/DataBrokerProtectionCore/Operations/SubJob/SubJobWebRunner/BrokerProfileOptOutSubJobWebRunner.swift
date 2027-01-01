//
//  BrokerProfileOptOutSubJobWebRunner.swift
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

import Foundation
import WebKit
import PrivacyConfig
import BrowserServicesKit
import UserScript
import os.log
import Common
import ConcurrencyExtensions

public typealias BrokerProfileOptOutSubJobWebProtocol = BrokerProfileOptOutSubJobWebRunning & BrokerProfileOptOutSubJobWebTesting

public protocol BrokerProfileOptOutSubJobWebRunning {
    func optOut(extractedProfile: ExtractedProfile,
                showWebView: Bool,
                shouldRunNextStep: @escaping () -> Bool) async throws
}

public protocol BrokerProfileOptOutSubJobWebTesting {
    func run(inputValue: ExtractedProfile,
             webViewHandler: WebViewHandler?,
             actionsHandler: ActionsHandler?,
             showWebView: Bool) async throws
}

extension BrokerProfileOptOutSubJobWebTesting {
    public func run(inputValue: ExtractedProfile,
                    webViewHandler: WebViewHandler? = nil,
                    actionsHandler: ActionsHandler? = nil,
                    showWebView: Bool = false) async throws {
        try await run(inputValue: inputValue, webViewHandler: webViewHandler, actionsHandler: actionsHandler, showWebView: showWebView)
    }
}

public final class BrokerProfileOptOutSubJobWebRunner: SubJobWebRunning, BrokerProfileOptOutSubJobWebProtocol {
    public enum ActionsHandlerMode {
        case testing // for injecting custom actionsHandler
        case optOut // for opt-out operations (action list is truncated before the email confirmation action)
        case emailConfirmation(URL) // for email confirmation operations
    }

    public typealias ReturnValue = Void
    public typealias InputValue = ExtractedProfile

    public let privacyConfig: PrivacyConfigurationManaging
    public let prefs: ContentScopeProperties
    public let context: SubJobContextProviding
    public let emailConfirmationDataService: EmailConfirmationDataServiceProvider
    public let captchaService: CaptchaServiceProtocol
    public let cookieHandler: CookieHandler
    public let stageCalculator: StageDurationCalculator
    public var webViewHandler: WebViewHandler?
    public var actionsHandler: ActionsHandler?
    public let runnerContinuation = SubJobRunnerContinuationState<Void>()
    public var extractedProfile: ExtractedProfile?
    public let pacing: OptOutActionPacing
    public var sleeper: Sleeper = .default
    public let runnerCancellation: SubJobRunnerCancellationState
    public var clickAwaitTime: TimeInterval {
        pacing.beforeClick
    }
    public let pixelHandler: EventMapping<DataBrokerProtectionSharedPixels>
    public var postLoadingSiteStartTime: Date?
    public let executionConfig: BrokerJobExecutionConfig
    public let featureFlagger: DBPFeatureFlagging
    public let contentBlocking: DBPWebViewContentBlocking?
    public var fetchedEmail: String?
    public var emailData: ExtractedEmailData = [:]
    private let actionsHandlerMode: ActionsHandlerMode
    public let assistanceObserver: OptOutAssistanceObserving?

    public var retriesCountOnError: Int = 0

    public init(privacyConfig: PrivacyConfigurationManaging,
                prefs: ContentScopeProperties,
                context: SubJobContextProviding,
                emailConfirmationDataService: EmailConfirmationDataServiceProvider,
                captchaService: CaptchaServiceProtocol,
                featureFlagger: DBPFeatureFlagging,
                cookieHandler: CookieHandler = BrokerCookieHandler(),
                operationAwaitTime: TimeInterval = 3,
                stageCalculator: StageDurationCalculator,
                pixelHandler: EventMapping<DataBrokerProtectionSharedPixels>,
                executionConfig: BrokerJobExecutionConfig,
                actionsHandlerMode: ActionsHandlerMode,
                contentBlocking: DBPWebViewContentBlocking? = nil,
                assistanceObserver: OptOutAssistanceObserving? = nil,
                pacing: OptOutActionPacing? = nil,
                shouldRunNextStep: @escaping () -> Bool) {
        self.assistanceObserver = assistanceObserver
        self.privacyConfig = privacyConfig
        self.prefs = prefs
        self.context = context
        self.emailConfirmationDataService = emailConfirmationDataService
        self.captchaService = captchaService
        self.pacing = pacing ?? .regular(betweenActions: operationAwaitTime, executionConfig: executionConfig)
        self.stageCalculator = stageCalculator
        self.runnerCancellation = SubJobRunnerCancellationState(shouldRunNextStep: shouldRunNextStep)
        self.cookieHandler = cookieHandler
        self.pixelHandler = pixelHandler
        self.executionConfig = executionConfig
        self.actionsHandlerMode = actionsHandlerMode
        self.featureFlagger = featureFlagger
        self.contentBlocking = contentBlocking
    }

    public func optOut(extractedProfile: ExtractedProfile,
                       showWebView: Bool,
                       shouldRunNextStep: @escaping () -> Bool) async throws {
        try await run(inputValue: extractedProfile, showWebView: showWebView)
    }

    @MainActor
    public func run(inputValue: ExtractedProfile,
                    webViewHandler: WebViewHandler?,
                    actionsHandler: ActionsHandler?,
                    showWebView: Bool) async throws {
        var task: Task<Void, Never>?

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.extractedProfile = inputValue.merge(with: context.profileQuery)
                self.runnerContinuation.install(continuation)

                guard self.shouldRunNextStep() else {
                    failed(with: DataBrokerProtectionError.cancelled)
                    return
                }

                let modeActionsHandler: ActionsHandler? = context.dataBroker.optOutStep().flatMap { optOutStep in
                    switch actionsHandlerMode {
                    case .testing:
                        if actionsHandler == nil {
                            assertionFailure("Missing ActionsHandler")
                        }
                        return actionsHandler
                    case .optOut:
                        if actionsHandler != nil {
                            assertionFailure("Use .testing actionsHandlerMode instead")
                        }
                        return ActionsHandler.forOptOut(optOutStep)
                    case .emailConfirmation(let url):
                        if actionsHandler != nil {
                            assertionFailure("Use .testing actionsHandlerMode instead")
                        }
                        return ActionsHandler.forEmailConfirmationContinuation(optOutStep, confirmationURL: url)
                    }
                }

                // Fail before loading the page: without a user to hand it to, this opt-out can't finish.
                let needsUser = modeActionsHandler?.actions.contains(where: \.requiresUserAssistance) ?? false
                if needsUser, assistanceObserver == nil {
                    failed(with: DataBrokerProtectionError.userAssistanceRequired)
                    return
                }

                task = Task {
                    do {
                        try await initialize(handler: webViewHandler,
                                         isFakeBroker: context.dataBroker.isFakeBroker,
                                         showWebView: showWebView)
                    } catch {
                        failed(with: error)
                        return
                    }

                    if context.dataBroker.optOutStep() != nil {
                        if let modeActionsHandler {
                            self.actionsHandler = modeActionsHandler
                        }

                        if self.shouldRunNextStep() {
                            await executeNextStep()
                        } else {
                            await failAsCancelledAndTearDown()
                        }

                    } else {
                        // If we try to run an optout on a broker without an optout step, we throw.
                        await self.webViewHandler?.finish()
                        failed(with: DataBrokerProtectionError.noOptOutStep)
                    }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, self.runnerCancellation.markCancelled() else { return }

                task?.cancel()
                await self.failAsCancelledAndTearDown()
            }
        }
    }

    public func extractedProfiles(profiles: [ExtractedProfile], meta: [String: Any]?) async {
        // No - op
    }

    public func executeNextStep() async {
        guard !isCancelled else {
            await failAsCancelledAndTearDown()
            return
        }

        resetRetriesCount()
        await waitForPageAfterClickIfNeeded()
        Logger.action.debug(loggerContext(), message: "Waiting \(self.pacing.betweenActions) seconds...")
        recordDebugEvent(kind: .wait,
                         actionType: actionsHandler?.currentAction()?.actionType,
                         details: "Waiting \(pacing.betweenActions)s (between actions)")
        await pause(pacing.betweenActions)

        let shouldContinue = self.shouldRunNextStep()
        if let action = actionsHandler?.nextAction(), shouldContinue {
            stageCalculator.setLastAction(action)
            Logger.action.debug(loggerContext(for: action), message: "Next action")
            await runNextAction(action)
        } else {
#if DEBUG
            if capturesDebugSnapshots && shouldContinue {
                await captureDebugSnapshot(.result, action: actionsHandler?.currentAction())
            }
#endif
            Logger.action.debug(loggerContext(), message: "Releasing the web view")
            await webViewHandler?.finish() // If we executed all steps we release the web view

            if shouldContinue {
                Logger.action.debug(loggerContext(), message: "Job completed")
                complete(())
            } else {
                Logger.action.debug(loggerContext(), message: "Job canceled")
                failed(with: DataBrokerProtectionError.cancelled)
            }
        }
    }

    public func pause(_ seconds: TimeInterval) async {
        guard seconds > 0 else { return }
        try? await sleeper.sleep(for: seconds)
    }

    @MainActor
    private func waitForPageAfterClickIfNeeded() async {
        guard let grace = pacing.pageLoadGraceAfterClick, actionsHandler?.currentAction() is ClickAction else { return }
        recordDebugEvent(kind: .wait,
                         actionType: .click,
                         details: "Waiting for the page to load after the click")
        await pause(grace)
        let webView = (webViewHandler as? DataBrokerProtectionWebViewHandler)?.currentWebView
        let pollInterval: TimeInterval = 0.1
        var waited: TimeInterval = 0
        while webView?.isLoading == true, waited < pacing.pageLoadLimitAfterClick, shouldRunNextStep() {
            await pause(pollInterval)
            waited += pollInterval
        }
    }

    private func loggerContext(for action: Action? = nil) -> PIRActionLogContext {
        .init(stepType: .optOut, broker: context.dataBroker, attemptId: stageCalculator.attemptId, action: action)
    }
}
