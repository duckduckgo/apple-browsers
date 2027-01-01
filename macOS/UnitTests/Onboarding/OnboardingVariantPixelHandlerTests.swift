//
//  OnboardingVariantPixelHandlerTests.swift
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

import FeatureFlags_macOS
import Onboarding
@_spi(Testing) import Persistence
import PrivacyConfig
import Testing

@testable import DuckDuckGo_Privacy_Browser

@Suite("Onboarding variant pixel handler")
struct OnboardingVariantPixelHandlerTests {

    private let recorder = RecordingOnboardingSharedPixelHandler()
    private let resumeSettings: any KeyedStoring<OnboardingResumeSettings> = InMemoryKeyValueStore().keyedStoring()
    private let cohort = SegmentedCohort()
    private let handler: OnboardingVariantPixelHandler

    init() {
        handler = OnboardingVariantPixelHandler(handler: recorder,
                                                settings: InMemoryKeyValueStore().keyedStoring(),
                                                resumeSettings: resumeSettings,
                                                isSegmentedTreatment: { [cohort] in cohort.isTreatment })
    }

    @available(iOS 16, macOS 13, *)
    @Test("Pixels before the search or chat choice carry no variant", .timeLimit(.minutes(1)))
    func pixelsBeforeChoiceCarryNoVariant() {
        handler.fire(.searchExperience(.shown))
        handler.fire(.searchChatToggle(.shown))

        #expect(recorder.searchExperienceVariants == [nil, nil])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Pixels after the choice carry it, but not the choice's own click",
          .timeLimit(.minutes(1)),
          arguments: [
            (OnboardingSharedPixelEvent.SuggestionOrCustomToggleEvent.Value.customChat, OnboardingPixelParameter.SearchExperienceVariant.duckAIChat),
            (.suggestedChat, .duckAIChat),
            (.customSearch, .duckAISearch),
            (.suggestedSearch, .duckAISearch)
          ])
    func pixelsAfterChoiceCarryVariant(value: OnboardingSharedPixelEvent.SuggestionOrCustomToggleEvent.Value,
                                       variant: OnboardingPixelParameter.SearchExperienceVariant) {
        handler.fire(.searchChatToggle(.clicked(value)))
        handler.fire(.fireButton(.shown))

        #expect(recorder.searchExperienceVariants == [nil, variant])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Linear step pixels shown again after the choice carry no variant", .timeLimit(.minutes(1)))
    func linearPixelsAfterChoiceCarryNoVariant() {
        handler.fire(.searchChatToggle(.clicked(.customChat)))
        handler.fire(.welcome(.shown))
        handler.fire(.setDefault(.shown))
        handler.fire(.addToDock(.shown))
        handler.fire(.importData(.shown))
        handler.fire(.chromeExtensionInstall(.shown))
        handler.fire(.duckPlayer(.shown))
        handler.fire(.customization(.shown))
        handler.fire(.topSitesPicker(.shown))
        handler.fire(.searchExperience(.shown))

        #expect(recorder.searchExperienceVariants.dropFirst().allSatisfy { $0 == nil })
    }

    @available(iOS 16, macOS 13, *)
    @Test("The first choice is kept", .timeLimit(.minutes(1)))
    func firstChoiceIsKept() {
        handler.fire(.searchChatToggle(.clicked(.customChat)))
        handler.fire(.searchChatToggle(.clicked(.customSearch)))
        handler.fire(.end(.shown))

        #expect(recorder.searchExperienceVariants.last == .duckAIChat)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The choice outlives the handler that recorded it", .timeLimit(.minutes(1)))
    func choiceIsStored() {
        let settings: any KeyedStoring<OnboardingPixelSettings> = InMemoryKeyValueStore().keyedStoring()
        OnboardingVariantPixelHandler(handler: recorder, settings: settings, isSegmentedTreatment: { false })
            .fire(.searchChatToggle(.clicked(.suggestedChat)))

        OnboardingVariantPixelHandler(handler: recorder, settings: settings, isSegmentedTreatment: { false }).fire(.end(.shown))

        #expect(recorder.searchExperienceVariants.last == .duckAIChat)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Outside treatment, pixels carry no flow or reason, even with a reason saved earlier", .timeLimit(.minutes(1)))
    func outsideTreatmentAddsNothing() {
        resumeSettings.downloadReason = OnboardingDownloadReason.noAI.rawValue
        cohort.isTreatment = false

        handler.fire(.welcome(.shown))
        handler.fire(.setDefault(.shown))

        #expect(recorder.flows == [nil, nil])
        #expect(recorder.downloadReasonVariants == [nil, nil])
    }

    @available(iOS 16, macOS 13, *)
    @Test("In treatment, pixels before the reason carry the tailored flow without a reason", .timeLimit(.minutes(1)))
    func treatmentBeforeReasonCarriesFlowOnly() {
        handler.fire(.welcome(.shown))
        handler.fire(.downloadChoice(.shown))

        #expect(recorder.flows == [.tailoredByDownloadReason, .tailoredByDownloadReason])
        #expect(recorder.downloadReasonVariants == [nil, nil])
    }

    @available(iOS 16, macOS 13, *)
    @Test("In treatment, once a reason is saved, every pixel carries the tailored flow and that reason",
          .timeLimit(.minutes(1)),
          arguments: [
            (OnboardingDownloadReason.browserPrivately, OnboardingPixelParameter.DownloadReasonVariant.downloadReasonSearch),
            (.privateAIChat, .downloadReasonAIChat),
            (.noAI, .downloadReasonNoAI),
            (.blockAds, .downloadReasonAdBlocking)
          ])
    func savedReasonDecoratesPixels(reason: OnboardingDownloadReason, variant: OnboardingPixelParameter.DownloadReasonVariant) {
        resumeSettings.downloadReason = reason.rawValue

        handler.fire(.preferencesAISearch(.shown))
        handler.fire(.customization(.shown))
        handler.fire(.fireButton(.shown))

        #expect(recorder.flows == [.tailoredByDownloadReason, .tailoredByDownloadReason, .tailoredByDownloadReason])
        #expect(recorder.downloadReasonVariants == [variant, variant, variant])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Firing a pixel reads the segmented cohort without enrolling", .timeLimit(.minutes(1)), arguments: [false, true])
    func firingPixelNeverEnrols(isAlreadyAssigned: Bool) {
        let featureFlagger = MockFeatureFlagger(resolveCohortStub: FeatureFlag.OnboardingSegmentedCohort.treatment,
                                                isAlreadyAssigned: isAlreadyAssigned)
        let handler = OnboardingVariantPixelHandler(handler: recorder,
                                                    settings: InMemoryKeyValueStore().keyedStoring(),
                                                    resumeSettings: resumeSettings,
                                                    isSegmentedTreatment: { featureFlagger.isOnboardingSegmentedTreatment })

        handler.fire(.welcome(.shown))

        #expect(featureFlagger.resolveCohortFlagRawValues.isEmpty)
        #expect(recorder.flows == [isAlreadyAssigned ? .tailoredByDownloadReason : nil])
    }
}

private final class SegmentedCohort {
    var isTreatment = true
}

private final class RecordingOnboardingSharedPixelHandler: OnboardingSharedPixelHandling {
    private(set) var searchExperienceVariants: [OnboardingPixelParameter.SearchExperienceVariant?] = []
    private(set) var flows: [OnboardingPixelParameter.Flow?] = []
    private(set) var downloadReasonVariants: [OnboardingPixelParameter.DownloadReasonVariant?] = []

    func fire(_ event: OnboardingSharedPixelEvent,
              source: OnboardingPixelParameter.Source?,
              flow: OnboardingPixelParameter.Flow?,
              variants: OnboardingPixelParameter.Variants) {
        searchExperienceVariants.append(variants.searchExperience)
        flows.append(flow)
        downloadReasonVariants.append(variants.downloadReason)
    }
}
