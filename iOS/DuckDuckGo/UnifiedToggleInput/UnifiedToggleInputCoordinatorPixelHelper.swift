//
//  UnifiedToggleInputCoordinatorPixelHelper.swift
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

import AppExtensionTelemetry
import AIChat
import BrowserServicesKit
import AppStatistics
import AppTelemetry
import BrowserUtilities
import Foundation
import Persistence
import PixelKit
import Subscription

/// Install-lifetime first-Duck.ai-prompt flag behind the shared `first_prompt_new_install` pixel
/// parameter. Read by every prompt-submission pixel; marked once per submission flow after its
/// pixels fire. `DuckAIFirstPromptNewInstallCohort` pre-marks existing installs at launch, so the
/// parameter can only ever fire on a brand-new install's genuine first prompt.
extension FeatureDiscovery {

    var isFirstDuckAIPromptNewInstall: Bool {
        !wasUsedBefore(.duckAIPrompt)
    }

    func markDuckAIPromptSubmitted() {
        setWasUsedBefore(.duckAIPrompt)
    }
}

/// Launch-time cohort gate for `first_prompt_new_install`: installs that predate this measurement
/// are pre-marked as having prompted, so only brand-new installs can ever report the parameter.
enum DuckAIFirstPromptNewInstallCohort {

    static let cohortAssignedKey = "com.duckduckgo.aichat.firstPromptNewInstall.cohortAssigned"

    /// Must run before StatisticsLoader stores install statistics (mirrors `IdleReturnCohort`):
    /// once they exist every install looks existing, which would disqualify a genuinely new one.
    static func assignIfNeeded(statisticsStore: StatisticsStore,
                               featureDiscovery: FeatureDiscovery = DefaultFeatureDiscovery(),
                               marker: KeyValueStoring = UserDefaults.standard) {
        guard marker.object(forKey: cohortAssignedKey) == nil else { return }
        if statisticsStore.hasInstallStatistics {
            featureDiscovery.markDuckAIPromptSubmitted()
        }
        marker.set(true, forKey: cohortAssignedKey)
    }
}

/// The schedule suffix is part of the name, fired with frequencies that append nothing, so PixelKit's
/// platform suffix lands after it and the wire name stays `..._daily_ios_phone` as the legacy pixel reports it.
enum ExperimentalOmnibarPixel: PixelKit.Event {
    /// This pixel signature is non-standard and not aligned to the current PixelKit defaults. This policy freezes the signature to a legacy, and incorrect, suffix ordering.
    var platformSuffixPolicy: PixelKitPlatformSuffixPolicy { .legacyBeforeFrequencySuffix }

    /// `isToggleVisible`: whether the Search/Duck.ai toggle was on screen when the surface appeared.
    case omnibarShownDaily(isToggleVisible: Bool)
    case omnibarShownCount(isToggleVisible: Bool)

    var name: String {
        switch self {
        case .omnibarShownDaily: "m_aichat_experimental_omnibar_shown_daily"
        case .omnibarShownCount: "m_aichat_experimental_omnibar_shown_count"
        }
    }

    var parameters: [String: String]? {
        switch self {
        case .omnibarShownDaily(let isToggleVisible), .omnibarShownCount(let isToggleVisible):
            ["toggle_visible": String(isToggleVisible)]
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { [.pixelSource] }

    var namePrefix: PixelKitNamePrefix { .none }
}

/// The UTI surface a pixel is fired from, sent as the `surface` param (`voice_tapped` reuses `source`).
enum UnifiedToggleInputPixelSurface: String {
    /// The address bar / omnibar (any omnibar surface that isn't the Duck.ai tab).
    case addressBar = "address_bar"
    /// The dedicated Duck.ai tab.
    case duckAI = "duck_ai"
    /// The contextual chat sheet presented over a web page.
    case contextualChat = "contextual_chat"
}

/// Whether a submitted address-bar query was a search or an address, so URLs can be filtered out.
enum UnifiedToggleInputQueryType: String {
    case search
    case url

    init(query: String) {
        self = URL.isValidAddressBarURLInput(query) ? .url : .search
    }

    init(loading url: URL) {
        self = url.isDuckDuckGoSearch ? .search : .url
    }
}

enum UnifiedToggleInputPromptPageType: String {
    case ntp
    case serp
    case website
    case duckAI = "duck_ai"
    case contextual
    case unknown
}

extension Tab {

    var promptPageType: UnifiedToggleInputPromptPageType {
        if isAITab { return .duckAI }
        guard let url = link?.url else { return .ntp }
        return url.isDuckDuckGoSearch ? .serp : .website
    }
}

enum UnifiedPromptSubmittedSelectedToolPixelValue: String {
    case webSearch = "web_search"
    case imageGeneration = "image_generation"
    case none

    init(selectedTool: AIChatRAGTool?) {
        guard let selectedTool else {
            self = .none
            return
        }

        guard let identifier = UTIToolsMenu.Item.Identifier(tool: selectedTool) else {
            self = .none
            return
        }

        self = Self(identifier: identifier)
    }

    private init(identifier: UTIToolsMenu.Item.Identifier) {
        switch identifier {
        case .webSearch:
            self = .webSearch
        case .imageGeneration:
            self = .imageGeneration
        case .customizeResponses:
            // Not a model tool — never produced from a selected tool, so it never reports as one.
            self = .none
        }
    }
}

extension UTIToolsMenu.Item.Identifier {
    init?(tool: AIChatRAGTool) {
        switch tool {
        case .webSearch:
            self = .webSearch
        case .imageGeneration:
            self = .imageGeneration
        case .newsSearch, .videosSearch, .localSearch, .relatedSearchTerms, .weatherForecast:
            assertionFailure("Unsupported UTI selected tool: \(tool.rawValue)")
            return nil
        }
    }

    /// Whether activating this tool hides the reasoning picker in the UTI UI.
    var hidesReasoningPicker: Bool {
        switch self {
        case .imageGeneration: return true
        case .webSearch: return false
        case .customizeResponses: return false
        }
    }
}

final class UnifiedToggleInputCoordinatorPixelHelper {
    private init() {}

    static let addressBarPositionKey = "address_bar_position"
    static let resubmitOfSearchKey = "resubmit_of_search"
    static let resubmitOfPromptKey = "resubmit_of_prompt"

    /// Temporary, for the `unifiedToggleInputSimplifiedPromptBox` rollout: `on` when the iPhone prompt box is the
    /// simplified one, so dashboards can compare flag-on and flag-off devices. Remove after monitoring.
    static let simplifiedPromptBoxKey = "simplified_prompt_box"

    static func simplifiedPromptBoxValue(_ isOn: Bool) -> String {
        isOn ? "on" : "off"
    }

    static func fireAttachmentRemovedPixel(for attachment: UnifiedToggleInputAttachment,
                                           surface: UnifiedToggleInputPixelSurface,
                                           pageType: UnifiedToggleInputPromptPageType = .unknown,
                                           firing: UTIPixelFiring = .live) {
        switch attachment {
        case .tab(let tab):
            firing.fire(MultiTabAttachmentPixel(action: .removed, source: tab.source,
                                               attribution: .init(surface: surface, pageType: pageType)), frequency: .dailyAndCount)
        case .image:
            firing.fireDailyAndCount(.unifiedToggleInputImageRemoved, surfaceParameters(surface))
        case .file, .invalidFile:
            firing.fireDailyAndCount(.unifiedToggleInputFileRemoved, surfaceParameters(surface))
        case .pastedText:
            firing.fire(UnifiedToggleInputPastedTextPixel(action: .removed, surface: surface), frequency: .dailyAndCount)
        }
    }

    static func fireEditAttachmentRemovedPixel(for attachment: UnifiedToggleInputAttachment, surface: UnifiedToggleInputPixelSurface, firing: UTIPixelFiring = .live) {
        switch attachment {
        case .tab:
            break
        case .image:
            firing.fireDailyAndCount(.unifiedToggleInputEditImageRemoved, surfaceParameters(surface))
        case .file, .invalidFile:
            firing.fireDailyAndCount(.unifiedToggleInputEditFileRemoved, surfaceParameters(surface))
        case .pastedText:
            break
        }
    }

    static func fireSubscriptionUpsellTriggeredPixel(
        source: SubscriptionFlowSource,
        currentTier: AIChatUserTier,
        requiredTier: AIChatModelPublicAccessTier,
        flowType: UpsellFlowType,
        isAITabState: Bool,
        firing: UTIPixelFiring = .live
    ) {
        firing.fire(.unifiedToggleInputSubscriptionUpsellTriggered, [
            "source": source == .modelPicker ? "model_picker" : "reasoning_picker",
            "current_tier": currentTier.rawValue,
            "required_tier": requiredTier == .pro ? "pro" : "plus",
            "flow_type": flowType.rawValue,
            AttributionParameter.origin: measurementOrigin(for: source, isAITabState: isAITabState).rawValue
        ])
    }

    static func measurementOrigin(for source: SubscriptionFlowSource, isAITabState: Bool) -> SubscriptionFunnelOrigin {
        switch (isAITabState, source) {
        case (true, .modelPicker):
            return .duckAIModelPicker
        case (true, .reasoningPicker):
            return .duckAIReasoningPicker
        case (false, .modelPicker):
            return .addressBarModelPicker
        case (false, .reasoningPicker):
            return .addressBarReasoningPicker
        }
    }

    static func fireToolSelectedPixel(for tool: AIChatRAGTool,
                                      surface: UnifiedToggleInputPixelSurface,
                                      simplifiedPromptBox: Bool,
                                      firing: UTIPixelFiring = .live) {
        var parameters = surfaceParameters(surface)
        parameters[simplifiedPromptBoxKey] = simplifiedPromptBoxValue(simplifiedPromptBox)
        switch tool {
        case .imageGeneration:
            firing.fireDailyAndCount(.unifiedToggleInputImageGenerationSelected, parameters)
        case .webSearch:
            firing.fireDailyAndCount(.unifiedToggleInputWebSearchSelected, parameters)
        default:
            break
        }
    }

    static func fireToolDeselectedPixel(for tool: AIChatRAGTool, surface: UnifiedToggleInputPixelSurface, firing: UTIPixelFiring = .live) {
        switch tool {
        case .imageGeneration:
            firing.fireDailyAndCount(.unifiedToggleInputImageGenerationDeselected, surfaceParameters(surface))
        case .webSearch:
            firing.fireDailyAndCount(.unifiedToggleInputWebSearchDeselected, surfaceParameters(surface))
        default:
            break
        }
    }

    static func fireUnifiedPromptSubmittedPixel(
        hasText: Bool,
        selectedTool: AIChatRAGTool?,
        attachments: [UnifiedToggleInputAttachment],
        reasoningMode: AIChatReasoningMode?,
        modelId: String?,
        surface: UnifiedToggleInputPixelSurface,
        pageType: UnifiedToggleInputPromptPageType? = nil,
        origin: AIChatEntryPointSource? = nil,
        defaultMode: DefaultOmnibarMode? = nil,
        isFirstPromptNewInstall: Bool = false,
        usageContext: UsageContext? = nil,
        addressBarPosition: AddressBarPosition? = nil,
        resubmitOfSearch: CrossModeResubmitDetector.DelayBucket? = nil,
        simplifiedPromptBox: Bool,
        modelSource: DuckAINewChatModelSource? = nil,
        firing: UTIPixelFiring = .live
    ) {
        let selectedToolValue = UnifiedPromptSubmittedSelectedToolPixelValue(selectedTool: selectedTool).rawValue
        let reasoningEffort = reasoningMode?.rawValue ?? "none"
        let modelId = modelId ?? ""

        var parameters = [
            "selected_tool": selectedToolValue,
            "model_id": modelId,
            "reasoning_effort": reasoningEffort,
            "has_image_attachment": hasImageAttachment(in: attachments) ? "true" : "false",
            "has_file_attachment": hasFileAttachment(in: attachments) ? "true" : "false",
            "has_tab_attachment": attachments.contains(where: \.isTab) ? "true" : "false",
            "has_pasted_text": attachments.contains { $0.pastedText != nil } ? "true" : "false",
            "has_text": hasText ? "true" : "false",
            "surface": surface.rawValue
        ]
        parameters["page_type"] = pageType?.rawValue
        parameters["origin"] = origin?.rawValue
        parameters["default_mode"] = defaultMode?.rawValue
        parameters[PixelParameters.aiChatFirstPromptNewInstall] = isFirstPromptNewInstall ? "true" : nil
        parameters.merge(usageContext?.parameters ?? [:]) { $1 }
        parameters[Self.addressBarPositionKey] = addressBarPosition?.rawValue
        parameters[Self.resubmitOfSearchKey] = resubmitOfSearch?.rawValue
        parameters[Self.simplifiedPromptBoxKey] = simplifiedPromptBoxValue(simplifiedPromptBox)
        parameters[DuckAINewChatModelSource.pixelParameterKey] = modelSource?.rawValue

        firing.fireDailyAndCount(.unifiedToggleInputPromptSubmitted, parameters)
    }

    static func fireUnifiedQuerySubmittedPixel(
        surface: UnifiedToggleInputPixelSurface,
        pageType: UnifiedToggleInputPromptPageType? = nil,
        isToggleVisible: Bool,
        defaultMode: DefaultOmnibarMode? = nil,
        queryType: UnifiedToggleInputQueryType,
        usageContext: UsageContext? = nil,
        addressBarPosition: AddressBarPosition? = nil,
        resubmitOfPrompt: CrossModeResubmitDetector.DelayBucket? = nil,
        firing: UTIPixelFiring = .live
    ) {
        var parameters = [
            "surface": surface.rawValue,
            "toggle_visible": isToggleVisible ? "true" : "false",
            "query_type": queryType.rawValue
        ]
        parameters["page_type"] = pageType?.rawValue
        parameters["default_mode"] = defaultMode?.rawValue
        parameters.merge(usageContext?.parameters ?? [:]) { $1 }
        parameters[Self.addressBarPositionKey] = addressBarPosition?.rawValue
        parameters[Self.resubmitOfPromptKey] = resubmitOfPrompt?.rawValue

        firing.fireDailyAndCount(.unifiedToggleInputQuerySubmitted, parameters)
    }

    static func fireModelSelectedPixel(modelId: String, surface: UnifiedToggleInputPixelSurface, firing: UTIPixelFiring = .live) {
        firing.fire(.unifiedToggleInputModelSelected, ["model_id": modelId, "surface": surface.rawValue])
    }

    static func fireModelPickerShownPixel(isAITabState: Bool, firing: UTIPixelFiring = .live) {
        firing.fire(.unifiedToggleInputModelPickerShown, [
            AttributionParameter.origin: measurementOrigin(for: .modelPicker, isAITabState: isAITabState).rawValue
        ])
    }

    static func fireReasoningPickerShownPixel(isAITabState: Bool, firing: UTIPixelFiring = .live) {
        firing.fire(.unifiedToggleInputReasoningEffortPickerShown, [
            AttributionParameter.origin: measurementOrigin(for: .reasoningPicker, isAITabState: isAITabState).rawValue
        ])
    }

    static func fireToolSubmittedPixelIfNeeded(selectedTool: AIChatRAGTool?, attachments: [UnifiedToggleInputAttachment], surface: UnifiedToggleInputPixelSurface, firing: UTIPixelFiring = .live) {
        guard let selectedTool else { return }
        switch selectedTool {
        case .imageGeneration:
            firing.fireDailyAndCount(.unifiedToggleInputImageGenerationSubmitted, [
                "has_reference_image": hasImageAttachment(in: attachments) ? "true" : "false",
                "surface": surface.rawValue
            ])
        case .webSearch:
            firing.fireDailyAndCount(.unifiedToggleInputWebSearchSubmitted, surfaceParameters(surface))
        default:
            break
        }
    }

    private static func surfaceParameters(_ surface: UnifiedToggleInputPixelSurface) -> [String: String] {
        ["surface": surface.rawValue]
    }

    private static func hasImageAttachment(in attachments: [UnifiedToggleInputAttachment]) -> Bool {
        attachments.contains { attachment in
            if case .image = attachment { return true }
            return false
        }
    }

    private static func hasFileAttachment(in attachments: [UnifiedToggleInputAttachment]) -> Bool {
        attachments.contains { attachment in
            switch attachment {
            case .file, .invalidFile: return true
            case .image, .tab, .pastedText: return false
            }
        }
    }
}
