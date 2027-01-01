//
//  OnboardingUserScript.swift
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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

import Common
import FoundationExtensions
import Foundation
import Onboarding
import PixelKit
import UserScript
import WebKit

final class OnboardingUserScript: NSObject, Subfeature {

    let onboardingActionsManager: OnboardingActionsManaging
    var messageOriginPolicy: MessageOriginPolicy = .only(rules: [.exact(hostname: "onboarding")])
    let featureName: String = "onboarding"
    weak var broker: UserScriptMessageBroker?

    // MARK: - MessageNames
    enum MessageNames: String, CaseIterable {
        case `init`
        case dismissToSettings
        case dismissToAddressBar
        case requestDockOptIn
        case stepCompleted
        case setBlockCookiePopups
        case setDuckPlayer
        case setBookmarksBar
        case setSessionRestore
        case setShowHomeButton
        case setThemeVariant
        case setDuckAiInAddressBar
        case setSearchAssist
        case setHideAIImages
        case setDuckAiEnabled
        case setNewTabOpensDuckAi
        case setAdBlocking
        case setCookiePopUpProtection
        case setAcceptSomeCookies
        case setDownloadReason
        case requestAISearchSettings
        case requestAdBlockingSettings
        case requestSearchOrChatMode
        case requestAIModels
        case setAiModel
        case requestAddToDock
        case requestImport
        case requestChromeExtensionInstall
        case requestSetAsDefault
        case reportInitException
        case reportPageException
        case telemetryEvent
        case submitQuery
        case shouldShowTopSitesPicker
        case addFavorites
    }

    init(onboardingActionsManager: OnboardingActionsManaging) {
        self.onboardingActionsManager = onboardingActionsManager
    }

    public func with(broker: UserScriptMessageBroker) {
        self.broker = broker
    }

    private lazy var methodHandlers: [MessageNames: Handler] = [
            .`init`: setInit,
            .dismissToAddressBar: dismissToAddressBar,
            .dismissToSettings: dismissToSettings,
            .requestDockOptIn: requestDockOptIn,
            .requestImport: requestImport,
            .requestChromeExtensionInstall: requestChromeExtensionInstall,
            .requestSetAsDefault: requestSetAsDefault,
            .setBookmarksBar: setBookmarksBar,
            .setSessionRestore: setSessionRestore,
            .setShowHomeButton: setShowHome,
            .setThemeVariant: setThemeVariant,
            .setDuckAiInAddressBar: setDuckAiInAddressBar,
            .setSearchAssist: setPersonalization(.searchAssist),
            .setHideAIImages: setPersonalization(.hideAIImages),
            .setDuckAiEnabled: setPersonalization(.duckAI),
            .setNewTabOpensDuckAi: setPersonalization(.newTabOpensDuckAI),
            .setAdBlocking: setPersonalization(.youTubeAdBlocking),
            .setCookiePopUpProtection: setPersonalization(.cookiePopUpProtection),
            .setAcceptSomeCookies: setPersonalization(.acceptSomeCookies),
            .setDownloadReason: setDownloadReason,
            .requestAISearchSettings: requestAISearchSettings,
            .requestAdBlockingSettings: requestAdBlockingSettings,
            .requestSearchOrChatMode: requestSearchOrChatMode,
            .requestAIModels: requestAIModels,
            .setAiModel: setAiModel,
            .stepCompleted: stepCompleted,
            .reportInitException: reportException,
            .reportPageException: reportException,
            .telemetryEvent: reportTelemetryEvent,
            .submitQuery: submitQuery,
            .shouldShowTopSitesPicker: shouldShowTopSitesPicker,
            .addFavorites: addFavorites
    ]

    @MainActor
    func handler(forMethodNamed methodName: String) -> Handler? {
        guard let messageName = MessageNames(rawValue: methodName) else { return nil }
        return methodHandlers[messageName]
    }

    // MARK: - UserValuesNotification

    struct UserValuesNotification: Encodable {
        let userValuesNotification: UserValues
    }

    // MARK: - SubmitQuery

    /// Sent by the Search or Duck.ai step when the user submits.
    struct SubmitQuery: Decodable, Equatable {
        enum Mode: String, Decodable {
            case search
            case duckAi
        }

        enum Source: String, Decodable {
            case typed
            case suggestion
        }

        let mode: Mode
        let query: String
        let source: Source
    }

    // MARK: - Personalization requests

    private struct ThemeVariantSelection: Decodable {
        let themeVariant: String
    }

    /// Starting values for the Search without AI step.
    struct AISearchSettings: Encodable, Equatable {
        let searchAssist: Bool
        let hideAIImages: Bool
    }

    /// Starting values for the Internet without the noise step.
    struct AdBlockingSettings: Encodable, Equatable {
        let youTubeAdBlocking: Bool
        let cookiePopUpProtection: Bool
        let acceptSomeCookies: Bool
    }

    /// Which version of the Search or Duck.ai step to show.
    struct SearchOrChatMode: Encodable, Equatable {
        enum Mode: String, Encodable {
            case search
            case duckAi
            case both
        }

        let mode: Mode
    }

    /// The models the AI model step offers, in display order.
    struct AIModels: Encodable, Equatable {
        let models: [AIModel]
    }

    struct AIModel: Encodable, Equatable {
        let id: String
        let name: String
    }

    // MARK: - AddFavorites

    /// Sent once by the top sites picker step when the user adds the picked sites, without the existing favorites.
    /// Sites that aren't web pages are dropped; a missing or blank title falls back to the host.
    struct AddFavorites: Decodable, Equatable {
        private struct PickedSite: Decodable {
            let id: String?
            let url: String?
            let title: String?

            var favoriteSite: FavoriteSite? {
                guard let url = url.flatMap(URL.init(string:)),
                      url.navigationalScheme?.isHypertextScheme == true,
                      let host = url.host, !host.isEmpty else {
                    return nil
                }
                let title = title.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 } ?? host
                return FavoriteSite(id: id ?? "", url: url, title: title)
            }
        }

        private enum CodingKeys: String, CodingKey {
            case favorites
        }

        let favorites: [FavoriteSite]

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let pickedSites = try container.decodeIfPresent([PickedSite].self, forKey: .favorites) ?? []
            favorites = pickedSites.compactMap(\.favoriteSite)
        }
    }

    struct FavoriteSite: Decodable, Equatable {
        let id: String
        let url: URL
        let title: String
    }

}

extension OnboardingUserScript {
    @MainActor
    private func setInit(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        // The configuration enrols in the segmented experiment, so the welcome pixel fired next carries the cohort.
        let configuration = onboardingActionsManager.configuration
        onboardingActionsManager.onboardingStarted()
        return configuration
    }

    @MainActor
    private func dismissToAddressBar(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        onboardingActionsManager.goToAddressBar()
        return nil
    }

    @MainActor
    private func dismissToSettings(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        onboardingActionsManager.goToSettings()
        return nil
    }

    private func requestDockOptIn(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        onboardingActionsManager.addToDock()
        return Result()
    }

    @MainActor
    private func requestImport(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        let isDataImported = await onboardingActionsManager.importData()
        return OnboardingImportResponse(enabled: isDataImported)
    }

    @MainActor
    private func requestChromeExtensionInstall(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        onboardingActionsManager.installChromeExtension()
        return nil
    }

    private func requestSetAsDefault(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        onboardingActionsManager.setAsDefault()
        return Result()
    }

    @MainActor
    private func setBookmarksBar(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let params = params as? [String: Bool], let enabled = params["enabled"] else { return nil }
        onboardingActionsManager.setBookmarkBar(enabled: enabled)
        return nil
    }

    @MainActor
    private func setThemeVariant(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let selection: ThemeVariantSelection = DecodableHelper.decode(from: params),
              let themeVariant = ThemeName(rawValue: selection.themeVariant) else { return nil }
        onboardingActionsManager.setThemeVariant(themeVariant)
        return nil
    }

    private func setSessionRestore(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let params = params as? [String: Bool], let enabled = params["enabled"] else { return nil }
        onboardingActionsManager.setSessionRestore(enabled: enabled)
        return nil
    }

    private func setShowHome(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let params = params as? [String: Bool], let enabled = params["enabled"] else { return nil }
        onboardingActionsManager.setHomeButtonPosition(enabled: enabled)
        return nil
    }

    private func setDuckAiInAddressBar(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let params = params as? [String: Bool], let enabled = params["enabled"] else { return nil }
        onboardingActionsManager.setDuckAiInAddressBar(enabled: enabled)
        let pixel: AIChatPixel = enabled ? .aiChatOnboardingTogglePreferenceOn : .aiChatOnboardingTogglePreferenceOff
        PixelKit.fire(pixel, frequency: .dailyAndCount, includeAppVersionParameter: true)
        return nil
    }

    /// One handler per setting message, all with `{ "enabled": Bool }`.
    private func setPersonalization(_ setting: OnboardingPersonalizationSetting) -> Handler {
        return { [weak self] params, _ in
            guard let params = params as? [String: Bool], let enabled = params["enabled"] else { return nil }
            await self?.onboardingActionsManager.setPersonalization(setting, enabled: enabled)
            return Result()
        }
    }

    /// On the main actor, like `setDownloadReason`: the page sends the reason right before completing its step, and the
    /// next step's shown pixel needs the reason saved.
    @MainActor
    private func stepCompleted(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        if let params = params as? [String: String], let stepString = params["id"], let step = OnboardingSteps(rawValue: stepString) {
            onboardingActionsManager.stepCompleted(step: step)
        }
        if let params = params as? [String: String], let stepString = params["next"], let step = OnboardingSteps(rawValue: stepString) {
            onboardingActionsManager.stepShown(step: step)
        }
        // `next` is null after the last step, and may be a step this app doesn't know.
        if let params = params as? [String: Any], params.keys.contains("next") {
            onboardingActionsManager.nextStep(params["next"] as? String)
        }
        return nil
    }

    private func reportException(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let params = params as? [String: String] else { return nil }
        onboardingActionsManager.reportException(with: params)
        return nil
    }

    @MainActor
    private func reportTelemetryEvent(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let event: OnboardingUserScript.TelemetryEvent = DecodableHelper.decode(from: params) else { return nil }
        onboardingActionsManager.reportTelemetryEvent(event)
        return nil
    }

    @MainActor
    private func submitQuery(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let query: SubmitQuery = DecodableHelper.decode(from: params) else { return nil }
        onboardingActionsManager.submitQuery(query)
        return nil
    }

    @MainActor
    private func shouldShowTopSitesPicker(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        onboardingActionsManager.topSitesPickerAnswer()
    }

    @MainActor
    private func setDownloadReason(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let params = params as? [String: String],
              let reason = params["reason"].flatMap(OnboardingDownloadReason.init(rawValue:)) else { return nil }
        await onboardingActionsManager.setDownloadReason(reason)
        return Result()
    }

    private func requestAISearchSettings(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        await onboardingActionsManager.aiSearchSettings()
    }

    private func requestAdBlockingSettings(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        await onboardingActionsManager.adBlockingSettings()
    }

    private func requestSearchOrChatMode(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        await onboardingActionsManager.searchOrChatMode()
    }

    private func requestAIModels(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        await onboardingActionsManager.aiModels()
    }

    private func setAiModel(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let params = params as? [String: String], let model = params["model"] else { return nil }
        await onboardingActionsManager.setAIModel(model)
        return Result()
    }

    @MainActor
    private func addFavorites(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let addFavorites: AddFavorites = DecodableHelper.decode(from: params) else { return nil }
        onboardingActionsManager.addFavorites(addFavorites.favorites)
        return nil
    }

    struct Result: Encodable {}

}
