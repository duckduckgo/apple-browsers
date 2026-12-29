//
//  OnboardingIntroContentProviderTests.swift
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

import Foundation
import Onboarding
import Testing
@testable import DuckDuckGo

@Suite("Onboarding - Content Provider")
struct OnboardingIntroContentProviderTests {

    @MainActor
    @Suite("Landing Content")
    struct LandingContent {

        @Test(
            "Check landing title is the welcome header",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkLandingTitleIsCorrect(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.landingContent

            // THEN
            #expect(result.title == UserText.onboardingWelcomeHeader)
        }

        @Test("Check Duck.ai animation is hidden for default flow")
        func shouldShowDuckAIAnimation_isFalseForDefaultFlow() {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: .default, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.landingContent

            // THEN
            #expect(!result.shouldShowDuckAIAnimation)
        }

        @Test("Check Duck.ai animation is shown for Duck.ai flow")
        func shouldShowDuckAIAnimation_isTrueForDuckAIFlow() {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: .duckAI, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.landingContent

            // THEN
            #expect(result.shouldShowDuckAIAnimation)
        }

    }

    @MainActor
    @Suite("Intro Step Content")
    struct IntroStepContent {

        @Test(
            "Check intro title is correct",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkIntroTitleIsCorrect(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.introStepContent

            // THEN
            #expect(result.title == UserText.Onboarding.Rebranding.Intro.title)
        }

        @Test(
            "Check intro message is correct per flow",
            arguments: zip(
                [OnboardingFlowType.default, .duckAI],
                [UserText.Onboarding.Rebranding.Intro.message, UserText.Onboarding.DuckAICPP.Intro.message]
            )
        )
        func checkIntroMessage(flow: OnboardingFlowType, expectedMessage: String) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.introStepContent

            // THEN
            #expect(result.message == expectedMessage)
        }

        @Test(
            "When the install source and download reason are set in the default flow, the intro shows the matching message",
            arguments: [
                // Duck.ai CPP install on iPhone: the AI chat reason is preset.
                (.duckAICPP, .privateAIChat, UserText.Onboarding.DuckAICPP.Intro.message),
                // Duck.ai CPP install on iPad: no reason is preset.
                (.duckAICPP, nil, UserText.Onboarding.Rebranding.Intro.message),
                // Organic install that picked AI chat on the Download Screen.
                (.default, .privateAIChat, UserText.Onboarding.Rebranding.Intro.message),
            ] as [(OnboardingSource, OnboardingDownloadReason?, String)]
        )
        func whenSourceAndReasonSetInDefaultFlowThenIntroShowsMatchingMessage(
            source: OnboardingSource,
            reason: OnboardingDownloadReason?,
            expectedMessage: String
        ) {
            // GIVEN
            let sut = makeDefaultFlowProvider(source: source, reason: reason)

            // WHEN
            let result = sut.introStepContent

            // THEN
            #expect(result.message == expectedMessage)
        }

        @Test("When a Duck.ai CPP install has the AI chat reason, the skip dialog keeps the default copy")
        func whenDuckAICPPInstallHasAIChatReasonThenSkipDialogKeepsDefaultCopy() {
            // GIVEN
            let sut = makeDefaultFlowProvider(source: .duckAICPP, reason: .privateAIChat)

            // WHEN
            let result = sut.introStepContent.skipFlowStepContent

            // THEN
            #expect(result.message == UserText.Onboarding.Skip.message)
            #expect(result.primaryCTA == UserText.Onboarding.Skip.confirmSkipOnboardingCTA)
        }

        private func makeDefaultFlowProvider(source: OnboardingSource, reason: OnboardingDownloadReason?) -> OnboardingIntroContentProvider {
            OnboardingIntroContentProvider(
                flowType: .default,
                featureFlagger: MockFeatureFlagger(),
                downloadReasonProvider: { reason },
                onboardingSourceProvider: { source }
            )
        }

        @Test(
            "Check intro primary CTA is continue",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkIntroPrimaryCTA(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.introStepContent

            // THEN
            #expect(result.primaryCTA == UserText.Onboarding.Intro.continueCTA)
        }

        @Test(
            "Check intro secondary CTA is skip",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkIntroSecondaryCTA(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.introStepContent

            // THEN
            #expect(result.secondaryCTA == UserText.Onboarding.Intro.skipCTA)
        }

        @MainActor
        @Suite("Restore Prompt")
        struct RestorePrompt {

            @Test(
                "Check restore prompt title is correct",
                arguments: [.default, .duckAI] as [OnboardingFlowType]
            )
            func checkRestorePromptTitle(flow: OnboardingFlowType) {
                // GIVEN
                let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

                // WHEN
                let result = sut.introStepContent.restorePromptStepContent

                // THEN
                #expect(result.title == UserText.Onboarding.RestorePrompt.title)
            }

            @Test(
                "Check restore prompt message is correct",
                arguments: [.default, .duckAI] as [OnboardingFlowType]
            )
            func checkRestorePromptMessage(flow: OnboardingFlowType) {
                // GIVEN
                let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

                // WHEN
                let result = sut.introStepContent.restorePromptStepContent

                // THEN
                #expect(result.message == UserText.Onboarding.RestorePrompt.body)
            }

            @Test(
                "Check restore prompt primary CTA is restore",
                arguments: [.default, .duckAI] as [OnboardingFlowType]
            )
            func checkRestorePromptPrimaryCTA(flow: OnboardingFlowType) {
                // GIVEN
                let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

                // WHEN
                let result = sut.introStepContent.restorePromptStepContent

                // THEN
                #expect(result.primaryCTA == UserText.Onboarding.RestorePrompt.restoreCTA)
            }

            @Test(
                "Check restore prompt secondary CTA is skip",
                arguments: [.default, .duckAI] as [OnboardingFlowType]
            )
            func checkRestorePromptSecondaryCTA(flow: OnboardingFlowType) {
                // GIVEN
                let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

                // WHEN
                let result = sut.introStepContent.restorePromptStepContent

                // THEN
                #expect(result.secondaryCTA == UserText.Onboarding.RestorePrompt.skipCTA)
            }

        }

        @MainActor
        @Suite("Skip Flow")
        struct SkipFlow {

            @Test(
                "Check skip flow title is correct",
                arguments: [.default, .duckAI] as [OnboardingFlowType]
            )
            func checkSkipFlowTitle(flow: OnboardingFlowType) {
                // GIVEN
                let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

                // WHEN
                let result = sut.introStepContent.skipFlowStepContent

                // THEN
                #expect(result.title == UserText.Onboarding.Skip.title)
            }

            @Test(
                "Check skip flow message is correct per flow",
                arguments: zip(
                    [OnboardingFlowType.default, .duckAI],
                    [UserText.Onboarding.Skip.message, UserText.Onboarding.DuckAICPP.Skip.message]
                )
            )
            func checkSkipFlowMessage(flow: OnboardingFlowType, expectedMessage: String) {
                // GIVEN
                let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

                // WHEN
                let result = sut.introStepContent.skipFlowStepContent

                // THEN
                #expect(result.message == expectedMessage)
            }

            @Test(
                "Check skip flow primary CTA is correct per flow",
                arguments: zip(
                    [OnboardingFlowType.default, .duckAI],
                    [UserText.Onboarding.Skip.confirmSkipOnboardingCTA, UserText.Onboarding.DuckAICPP.Skip.confirmSkipOnboardingCTA]
                )
            )
            func checkSkipFlowPrimaryCTA(flow: OnboardingFlowType, expectedPrimaryCTA: String) {
                // GIVEN
                let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

                // WHEN
                let result = sut.introStepContent.skipFlowStepContent

                // THEN
                #expect(result.primaryCTA == expectedPrimaryCTA)
            }

            @Test("Check Duck.ai skip flow message contains the chat icon token")
            func duckAISkipFlowMessageContainsChatIconToken() {
                // GIVEN
                let sut = OnboardingIntroContentProvider(flowType: .duckAI, featureFlagger: MockFeatureFlagger())

                // WHEN
                let result = sut.introStepContent.skipFlowStepContent

                // THEN
                #expect(result.message.contains(UserText.Onboarding.ContextualOnboarding.onboardingChatIconToken))
            }

            @Test("Check default skip flow message does not contain the chat icon token")
            func defaultSkipFlowMessageDoesNotContainChatIconToken() {
                // GIVEN
                let sut = OnboardingIntroContentProvider(flowType: .default, featureFlagger: MockFeatureFlagger())

                // WHEN
                let result = sut.introStepContent.skipFlowStepContent

                // THEN
                #expect(!result.message.contains(UserText.Onboarding.ContextualOnboarding.onboardingChatIconToken))
            }

            @Test(
                "Check skip flow secondary CTA is show tutorial",
                arguments: [.default, .duckAI] as [OnboardingFlowType]
            )
            func checkSkipFlowSecondaryCTA(flow: OnboardingFlowType) {
                // GIVEN
                let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

                // WHEN
                let result = sut.introStepContent.skipFlowStepContent

                // THEN
                #expect(result.secondaryCTA == UserText.Onboarding.Skip.resumeOnboardingCTA)
            }

        }

    }

    @MainActor
    @Suite("Browser Comparison Content")
    struct BrowserComparisonContent {

        @Test(
            "Check browser comparison title is correct per flow",
            arguments: zip(
                [OnboardingFlowType.default, .duckAI],
                [UserText.Onboarding.BrowsersComparison.title, UserText.Onboarding.DuckAICPP.BrowserComparison.title]
            )
        )
        func checkBrowserComparisonTitle(flow: OnboardingFlowType, expectedTitle: String) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.setDefaultBrowserContent

            // THEN
            #expect(result.title == expectedTitle)
        }

        @Test(
            "Check browser comparison primary CTA is choose your browser",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkBrowserComparisonPrimaryCTA(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.setDefaultBrowserContent

            // THEN
            #expect(result.primaryCTA == UserText.Onboarding.BrowsersComparison.cta)
        }

        @Test(
            "Check browser comparison secondary CTA is skip",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkBrowserComparisonSecondaryCTA(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.setDefaultBrowserContent

            // THEN
            #expect(result.secondaryCTA == UserText.onboardingSkip)
        }

        @Test(
            "Check browser comparison has no sub-header",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkBrowserComparisonHasNoSubHeader(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.setDefaultBrowserContent

            // THEN
            #expect(result.subHeader == nil)
        }

        @Test(
            "Check browser comparison features default to the model's default list",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkBrowserComparisonFeatures(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.setDefaultBrowserContent

            // THEN
            #expect(result.features == RebrandedComparisonTableModel.defaultBrowserFeatures)
        }

    }

    @MainActor
    @Suite("Comparison Content For Download Reason")
    struct DownloadReasonComparisonContent {

        private func makeSUT(reason: OnboardingDownloadReason?) -> OnboardingIntroContentProvider {
            OnboardingIntroContentProvider(
                flowType: .default,
                featureFlagger: MockFeatureFlagger(),
                downloadReasonProvider: { reason }
            )
        }

        @Test("Nil reason keeps the original content")
        func nilReasonUsesDefaultContent() {
            // GIVEN
            let sut = makeSUT(reason: nil)

            // WHEN
            let result = sut.setDefaultBrowserContent

            // THEN
            #expect(result.title == UserText.Onboarding.BrowsersComparison.title)
            #expect(result.subHeader == nil)
            #expect(result.features == RebrandedComparisonTableModel.defaultBrowserFeatures)
        }

        @Test(
            "Every reason shows its tailored heading and keeps the browser CTAs",
            arguments: OnboardingDownloadReason.allCases
        )
        func headingAndCTAs(reason: OnboardingDownloadReason) {
            // GIVEN
            let sut = makeSUT(reason: reason)

            // WHEN
            let result = sut.setDefaultBrowserContent

            // THEN
            let expectedTitle: String = switch reason {
            case .browserPrivately, .privateAIChat:
                UserText.Onboarding.BrowsersComparison.titleGenericDownloadReasonExperiment
            case .vpn:
                UserText.Onboarding.BrowsersComparison.titleVPNDownloadReasonExperiment
            case .noAI:
                UserText.Onboarding.BrowsersComparison.titleNoAIDownloadReasonExperiment
            case .blockAds:
                UserText.Onboarding.BrowsersComparison.titleNoAdsDownloadReasonExperiment
            }
            #expect(result.title == expectedTitle)
            #expect(result.primaryCTA == UserText.Onboarding.BrowsersComparison.cta)
            #expect(result.secondaryCTA == UserText.onboardingSkip)
        }

        @Test(
            "Browser-style reasons return their tailored feature list with no sub-header",
            arguments: [OnboardingDownloadReason.browserPrivately, .noAI, .blockAds, .vpn]
        )
        func browserStyleReasons(reason: OnboardingDownloadReason) {
            // GIVEN
            let sut = makeSUT(reason: reason)

            // WHEN
            let result = sut.setDefaultBrowserContent

            // THEN
            #expect(result.subHeader == nil)
            #expect(result.features == RebrandedComparisonTableModel.browserFeatures(for: reason))
            #expect(!result.features.isEmpty)
        }

        @Test("The private-AI-chat reason returns the AI-providers table with a sub-header")
        func privateAIChatReasonUsesAITable() {
            // GIVEN
            let sut = makeSUT(reason: .privateAIChat)

            // WHEN
            let result = sut.setDefaultBrowserContent

            // THEN
            #expect(result.subHeader == UserText.Onboarding.DuckAICPP.AIComparison.subHeader)
            #expect(result.features == RebrandedComparisonTableModel.browserFeatures(for: .privateAIChat))
        }

        @Test(
            "Each reason maps to the expected competitor",
            arguments: [
                (.browserPrivately, .safari),
                (.blockAds, .safari),
                (.vpn, .safari),
                (.privateAIChat, .ai),
                (.noAI, .google),
            ] as [(OnboardingDownloadReason, OnboardingComparisonContent.Competitor)]
        )
        func competitorPerReason(reason: OnboardingDownloadReason, expectedCompetitor: OnboardingComparisonContent.Competitor) {
            // GIVEN
            let sut = makeSUT(reason: reason)

            // WHEN
            let result = sut.setDefaultBrowserContent

            // THEN
            #expect(result.competitor == expectedCompetitor)
        }

        @available(iOS 16, macOS 13, *)
        @Test("The VPN reason shows the subscription note, and only the other reasons omit it", .timeLimit(.minutes(1)), arguments: OnboardingDownloadReason.allCases)
        func subscriptionFooterPerReason(reason: OnboardingDownloadReason) {
            // GIVEN
            let sut = makeSUT(reason: reason)

            // WHEN
            let result = sut.setDefaultBrowserContent

            // THEN
            let expectedFooter = reason == .vpn ? UserText.Onboarding.BrowsersComparison.vpnSubscriptionFooter : nil
            #expect(result.footer == expectedFooter)
        }

        @available(iOS 16, macOS 13, *)
        @Test("Only the VPN reason's table springs its checkmarks in already drawn", .timeLimit(.minutes(1)), arguments: [nil] + OnboardingDownloadReason.allCases.map(Optional.some))
        func drawsCheckmarksPerReason(reason: OnboardingDownloadReason?) {
            // GIVEN
            let sut = makeSUT(reason: reason)

            // WHEN
            let result = sut.setDefaultBrowserContent

            // THEN
            #expect(result.drawsCheckmarks == (reason != .vpn))
        }

        @available(iOS 16, macOS 13, *)
        @Test("The VPN reason's table reuses the ad-blocking rows without AI chat and trackers, then adds one subscription VPN row", .timeLimit(.minutes(1)))
        func vpnFeaturesReuseAdBlockingRows() {
            // WHEN
            let features = RebrandedComparisonTableModel.browserFeatures(for: .vpn)

            // THEN
            let adBlockingFeatures = RebrandedComparisonTableModel.browserFeatures(for: .blockAds)
            #expect(Array(features.prefix(3)) == Array(adBlockingFeatures.prefix(3)))
            #expect(features.map(\.title) == [
                BrowsersComparisonModel.PrivacyFeature.UserText.BrowsersComparison.Features.cookiePopupsAndAds,
                BrowsersComparisonModel.PrivacyFeature.UserText.BrowsersComparison.Features.duckplayer,
                BrowsersComparisonModel.PrivacyFeature.UserText.BrowsersComparison.Features.privateSearch,
                BrowsersComparisonModel.PrivacyFeature.UserText.BrowsersComparison.Features.secureWiFiWithVPN
            ])
            #expect(features.map(\.ddgAvailability) == [.available, .available, .available, .subscription])
            #expect(features.allSatisfy { $0.competitorAvailability == .unavailable })
        }

        @Test("Nil Download Reason keeps Safari as the competitor")
        func nilReasonUsesSafariCompetitor() {
            // GIVEN
            let sut = makeSUT(reason: nil)

            // WHEN
            let result = sut.setDefaultBrowserContent

            // THEN
            #expect(result.competitor == .safari)
        }
    }

    @MainActor
    @Suite("Try VPN Content")
    struct TryVPNContent {

        @available(iOS 16, macOS 13, *)
        @Test("Check Try VPN content uses its copy and a skip button", .timeLimit(.minutes(1)))
        func checkTryVPNContent() {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: .default, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.tryVPNContent

            // THEN
            #expect(result.title == UserText.Onboarding.TryVPN.title)
            #expect(result.message == UserText.Onboarding.TryVPN.message)
            #expect(result.footer == UserText.Onboarding.TryVPN.footer)
            #expect(result.primaryCTA == UserText.Onboarding.TryVPN.cta)
            #expect(result.secondaryCTA == UserText.onboardingSkip)
        }

        @available(iOS 16, macOS 13, *)
        @Test("Check VPN activation content reuses the subscription onboarding copy", .timeLimit(.minutes(1)))
        func checkVPNActivationContent() {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: .default, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.vpnActivationContent

            // THEN
            #expect(result.offTitle == UserText.subscriptionOnboardingVPNActivationOffTitle)
            #expect(result.onTitle == UserText.subscriptionOnboardingVPNActivationOnTitle)
            #expect(result.turnOnCTA == UserText.subscriptionOnboardingVPNActivationTurnOnButton)
            #expect(result.skipCTA == UserText.onboardingSkip)
            #expect(result.nextCTA == UserText.subscriptionOnboardingVPNActivationNextButton)
        }

        @available(iOS 16, macOS 13, *)
        @Test("Check subscription reminder content bolds the Settings path on its own line", .timeLimit(.minutes(1)))
        func checkSubscriptionReminderContent() {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: .default, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.subscriptionReminderContent

            // THEN
            #expect(result.title == UserText.Onboarding.SubscriptionReminder.title)
            #expect(String(result.message.characters) == "Add the subscription anytime in\nSettings > DuckDuckGo Subscription.")
            let boldText = result.message.runs
                .filter { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }
                .map { String(result.message[$0.range].characters) }
            #expect(boldText == ["Settings > DuckDuckGo Subscription"])
            #expect(result.cta == UserText.Onboarding.SubscriptionReminder.cta)
        }

    }

    @MainActor
    @Suite("AI Comparison Content")
    struct AIIntroContent {

        @Test(
            "Check AI comparison title is correct",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkAIComparisonTitle(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.aiIntroContent

            // THEN
            #expect(result.title == UserText.Onboarding.DuckAICPP.AIComparison.title)
        }

        @Test(
            "Check AI comparison sub-header is correct",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkAIComparisonSubHeader(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.aiIntroContent

            // THEN
            #expect(result.subHeader == UserText.Onboarding.DuckAICPP.AIComparison.subHeader)
        }

        @Test(
            "Check AI comparison has no secondary CTA",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkAIComparisonHasNoSecondaryCTA(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.aiIntroContent

            // THEN
            #expect(result.secondaryCTA == nil)
        }

        @Test(
            "Check AI comparison primary CTA is correct",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkAIComparisonPrimaryCTA(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.aiIntroContent

            // THEN
            #expect(result.primaryCTA == UserText.Onboarding.DuckAICPP.AIComparison.cta)
        }

        @Test(
            "Check AI comparison features default to the model's default AI list",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkAIComparisonFeatures(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.aiIntroContent

            // THEN
            #expect(result.features == RebrandedComparisonTableModel.defaultAIFeatures)
        }

        @Test(
            "Check AI comparison shows popular AIs as the competitor",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkAIComparisonCompetitor(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.aiIntroContent

            // THEN
            #expect(result.competitor == .ai)
        }

    }

    @MainActor
    @Suite("Add to Dock Content")
    struct AddToDockContent {

        @Test(
            "Check add to dock title is correct",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkAddToDockTitle(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.addToDockContent

            // THEN
            #expect(result.title == UserText.AddToDockOnboarding.Promo.title)
        }

        @Test(
            "Check add to dock message is correct per flow",
            arguments: zip(
                [OnboardingFlowType.default, .duckAI],
                [UserText.AddToDockOnboarding.Promo.introMessageNew, UserText.Onboarding.DuckAICPP.AddToDock.Promo.message]
            )
        )
        func checkAddToDockMessage(flow: OnboardingFlowType, expectedMessage: String) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.addToDockContent

            // THEN
            #expect(result.message == expectedMessage)
        }

        @Test(
            "Check add to dock primary CTA is show tutorial",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkAddToDockPrimaryCTA(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.addToDockContent

            // THEN
            #expect(result.primaryCTA == UserText.AddToDockOnboarding.Buttons.tutorial)
        }

        @Test(
            "Check add to dock secondary CTA is skip",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkAddToDockSecondaryCTA(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.addToDockContent

            // THEN
            #expect(result.secondaryCTA == UserText.AddToDockOnboarding.Buttons.skip)
        }

        @MainActor
        @Suite("Tutorial")
        struct Tutorial {

            @Test(
                "Check tutorial title is correct",
                arguments: [.default, .duckAI] as [OnboardingFlowType]
            )
            func checkTutorialTitle(flow: OnboardingFlowType) {
                // GIVEN
                let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

                // WHEN
                let result = sut.addToDockContent.tutorialStepContent

                // THEN
                #expect(result.title == UserText.AddToDockOnboarding.Tutorial.title)
            }

            @Test(
                "Check tutorial message is correct",
                arguments: [.default, .duckAI] as [OnboardingFlowType]
            )
            func checkTutorialMessage(flow: OnboardingFlowType) {
                // GIVEN
                let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

                // WHEN
                let result = sut.addToDockContent.tutorialStepContent

                // THEN
                #expect(result.message == UserText.AddToDockOnboarding.Tutorial.message)
            }

            @Test(
                "Check tutorial primary CTA is got it",
                arguments: [.default, .duckAI] as [OnboardingFlowType]
            )
            func checkTutorialPrimaryCTA(flow: OnboardingFlowType) {
                // GIVEN
                let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

                // WHEN
                let result = sut.addToDockContent.tutorialStepContent

                // THEN
                #expect(result.primaryCTA == UserText.AddToDockOnboarding.Buttons.gotIt)
            }

        }

    }

    @MainActor
    @Suite("App Icon Color Content")
    struct AppIconColorContent {

        @Test(
            "Check app icon title is correct",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkAppIconTitle(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.appIconColorContent

            // THEN
            #expect(result.title == UserText.Onboarding.AppIconSelection.title)
        }

        @Test(
            "Check app icon message is correct",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkAppIconMessage(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.appIconColorContent

            // THEN
            #expect(result.message == UserText.Onboarding.AppIconSelection.message)
        }

        @Test(
            "Check app icon primary CTA is next",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkAppIconPrimaryCTA(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.appIconColorContent

            // THEN
            #expect(result.primaryCTA == UserText.Onboarding.AppIconSelection.cta)
        }

    }

    @MainActor
    @Suite("Address Bar Position Content")
    struct AddressBarPositionContent {

        @Test(
            "Check address bar title is correct",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkAddressBarTitle(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.addressBarPositionContent

            // THEN
            #expect(result.title == UserText.Onboarding.AddressBarPosition.title)
        }

        @Test(
            "Check address bar default indicator is correct",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkAddressBarDefaultIndicator(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.addressBarPositionContent

            // THEN
            #expect(result.defaultIndicator == UserText.Onboarding.AddressBarPosition.defaultOption)
        }

        @Test(
            "Check address bar primary CTA is next",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkAddressBarPrimaryCTA(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.addressBarPositionContent

            // THEN
            #expect(result.primaryCTA == UserText.Onboarding.AddressBarPosition.cta)
        }

        @Suite("Top Option")
        struct TopOption {

            @Test(
                "Check top option title is correct",
                arguments: [.default, .duckAI] as [OnboardingFlowType]
            )
            func checkTopOptionTitle(flow: OnboardingFlowType) {
                // GIVEN
                let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

                // WHEN
                let result = sut.addressBarPositionContent.topOption

                // THEN
                #expect(result.title == UserText.Onboarding.AddressBarPosition.topTitle)
            }

            @Test(
                "Check top option message is correct",
                arguments: [.default, .duckAI] as [OnboardingFlowType]
            )
            func checkTopOptionMessage(flow: OnboardingFlowType) {
                // GIVEN
                let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

                // WHEN
                let result = sut.addressBarPositionContent.topOption

                // THEN
                #expect(result.message == UserText.Onboarding.AddressBarPosition.topMessage)
            }

        }

        @MainActor
        @Suite("Bottom Option")
        struct BottomOption {

            @Test(
                "Check bottom option title is correct",
                arguments: [.default, .duckAI] as [OnboardingFlowType]
            )
            func checkBottomOptionTitle(flow: OnboardingFlowType) {
                // GIVEN
                let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

                // WHEN
                let result = sut.addressBarPositionContent.bottomOption

                // THEN
                #expect(result.title == UserText.Onboarding.AddressBarPosition.bottomTitle)
            }

            @Test(
                "Check bottom option message is correct",
                arguments: [.default, .duckAI] as [OnboardingFlowType]
            )
            func checkBottomOptionMessage(flow: OnboardingFlowType) {
                // GIVEN
                let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

                // WHEN
                let result = sut.addressBarPositionContent.bottomOption

                // THEN
                #expect(result.message == UserText.Onboarding.AddressBarPosition.bottomMessage)
            }

        }

    }

    @MainActor
    @Suite("Search Experience Content")
    struct SearchExperienceContent {

        @Test(
            "Check search experience title is correct",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkSearchExperienceTitle(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.searchExperienceContent

            // THEN
            #expect(result.title == UserText.Onboarding.SearchExperience.title)
        }

        @Test(
            "Check search experience footer is the attributed footer",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkSearchExperienceFooter(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.searchExperienceContent

            // THEN
            #expect(result.footer == AttributedString(UserText.Onboarding.SearchExperience.footerAttributed()))
        }

        @Test(
            "Check search experience primary CTA is next",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkSearchExperiencePrimaryCTA(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.searchExperienceContent

            // THEN
            #expect(result.primaryCTA == UserText.Onboarding.SearchExperience.cta)
        }

    }

    @MainActor
    @Suite("Duck.ai Query Content")
    struct DuckAIQueryContent {

        @Test(
            "Check duck.ai query title is correct per flow",
            arguments: zip(
                [OnboardingFlowType.default, .duckAI],
                [UserText.Onboarding.DuckAIQuery.title, UserText.Onboarding.DuckAICPP.DuckAIQuery.title]
            )
        )
        func checkDuckAIQueryTitle(flow: OnboardingFlowType, expectedTitle: String) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.duckAIQueryContent

            // THEN
            #expect(result.title == expectedTitle)
        }

        @Test(
            "Check duck.ai query search placeholder is correct",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkDuckAIQuerySearchPlaceholder(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.duckAIQueryContent

            // THEN
            #expect(result.searchPlaceholder == UserText.Onboarding.DuckAIQuery.searchPlaceholder)
        }

        @Test(
            "Check duck.ai query AI placeholder is correct",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkDuckAIQueryAIPlaceholder(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.duckAIQueryContent

            // THEN
            #expect(result.aiPlaceholder == UserText.Onboarding.DuckAIQuery.aiPlaceholder)
        }

        @Test(
            "Check toggle visibility is correct per flow",
            arguments: zip(
                [OnboardingFlowType.default, .duckAI],
                [true, false]
            )
        )
        func checkIsToggleVisible(flow: OnboardingFlowType, expectedVisibility: Bool) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.duckAIQueryContent

            // THEN
            #expect(result.isToggleVisible == expectedVisibility)
        }

        // MARK: Screen selection (title + toggle + default mode)

        @Test(
            "Check Default flow, search-oriented reasons and toggle ON show Toggle on preselected on search",
            arguments: [OnboardingDownloadReason.browserPrivately, .noAI, .blockAds]
        )
        func searchReasonWithToggleOnShowsCombinedScreen(reason: OnboardingDownloadReason) {
            // WHEN
            let result = makeProvider(reason: reason, didEnableAIChatSearchInput: true).duckAIQueryContent

            // THEN
            #expect(result.title == UserText.Onboarding.DuckAIQuery.title)
            #expect(result.isToggleVisible == true)
            #expect(result.defaultMode == .search)
        }

        @Test(
            "Check Default flow, search-oriented reasons and toggle OFF do not show Toggle and preselected on search",
            arguments: [OnboardingDownloadReason.browserPrivately, .noAI, .blockAds]
        )
        func searchReasonWithToggleOffShowsPrivateSearchScreen(reason: OnboardingDownloadReason) {
            // WHEN
            let result = makeProvider(reason: reason, didEnableAIChatSearchInput: false).duckAIQueryContent

            // THEN
            #expect(result.title == "Now, try a private search!")
            #expect(result.isToggleVisible == false)
            #expect(result.defaultMode == .search)
        }

        @Test(
            "Check Default flow, the AI-chat reason → show Toggle preselected on Duck.ai and independent of the search input toggle",
            arguments: [true, false]
        )
        func aiChatReasonShowsPrivateAIChatScreen(didEnableAIChatSearchInput: Bool) {
            // WHEN
            let result = makeProvider(reason: .privateAIChat, didEnableAIChatSearchInput: didEnableAIChatSearchInput).duckAIQueryContent

            // THEN
            #expect(result.title == UserText.Onboarding.DuckAICPP.DuckAIQuery.title)
            #expect(result.isToggleVisible == false)
            #expect(result.defaultMode == .duckAI)
        }

        @Test("Check Default flow without a download reason show Toggle preselected on search")
        func defaultFlowWithoutReasonShowsCombinedScreen() {
            // WHEN
            let result = makeProvider(reason: nil).duckAIQueryContent

            // THEN
            #expect(result.title == UserText.Onboarding.DuckAIQuery.title)
            #expect(result.isToggleVisible == true)
            #expect(result.defaultMode == .search)
        }

        @Test("Check Duck.ai tailored flow does not show toggle and it's preselected on Duck.ai")
        func duckAIFlowShowsPrivateAIChatScreen() {
            // WHEN
            let result = makeProvider(flow: .duckAI).duckAIQueryContent

            // THEN
            #expect(result.title == UserText.Onboarding.DuckAICPP.DuckAIQuery.title)
            #expect(result.isToggleVisible == false)
            #expect(result.defaultMode == .duckAI)
        }

        /// Builds a provider with an injected download reason and AI-chat-search-input state.
        private func makeProvider(
            flow: OnboardingFlowType = .default,
            reason: OnboardingDownloadReason? = nil,
            didEnableAIChatSearchInput: Bool = false
        ) -> OnboardingIntroContentProvider {
            let searchExperienceProvider = MockOnboardingSearchExperienceProvider()
            searchExperienceProvider.didEnableAIChatSearchInputDuringOnboarding = didEnableAIChatSearchInput
            return OnboardingIntroContentProvider(
                flowType: flow,
                featureFlagger: MockFeatureFlagger(),
                searchExperienceProvider: searchExperienceProvider,
                downloadReasonProvider: { reason }
            )
        }

    }

    @MainActor
    @Suite("Download Reason Content")
    struct DownloadReasonContent {

        @Test(
            "Check download reason title is correct",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkDownloadReasonTitle(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.downloadReasonContent

            // THEN
            #expect(result.title == UserText.Onboarding.DownloadReason.title)
        }

        @Test(
            "Check download reason message is correct",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkDownloadReasonMessage(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.downloadReasonContent

            // THEN
            #expect(result.message == UserText.Onboarding.DownloadReason.message)
        }

        @Test(
            "Check download reason primary CTA is next",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func checkDownloadReasonPrimaryCTA(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.downloadReasonContent

            // THEN
            #expect(result.primaryCTA == UserText.Onboarding.DownloadReason.cta)
        }

        @Test(
            "Check download reason options map each tile to its reason and label",
            arguments: [OnboardingFlowType.default, .duckAI] as [OnboardingFlowType]
        )
        func checkDownloadReasonOptions(flow: OnboardingFlowType) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

            // WHEN
            let result = sut.downloadReasonContent

            // THEN
            #expect(result.layout == .grid)
            #expect(result.options == Self.expectedGridOptions)
        }

        @available(iOS 16, macOS 13, *)
        @Test(
            "When the VPN download reason is available the list with VPN last is shown, otherwise the grid",
            .timeLimit(.minutes(1)),
            arguments: [true, false]
        )
        func layoutAndOptionsFollowVPNAvailability(isVPNDownloadReasonAvailable: Bool) {
            // GIVEN
            let sut = OnboardingIntroContentProvider(
                flowType: .default,
                featureFlagger: MockFeatureFlagger(),
                isVPNDownloadReasonAvailable: { isVPNDownloadReasonAvailable }
            )

            // WHEN
            let result = sut.downloadReasonContent

            // THEN
            #expect(result.layout == (isVPNDownloadReasonAvailable ? .list : .grid))
            #expect(result.options == (isVPNDownloadReasonAvailable ? Self.expectedListOptions : Self.expectedGridOptions))
        }

        @available(iOS 16, macOS 13, *)
        @Test("The VPN option's availability is read each time the content is built", .timeLimit(.minutes(1)))
        func vpnOptionAvailabilityIsReadOnDemand() {
            // GIVEN
            var isVPNDownloadReasonAvailable = false
            let sut = OnboardingIntroContentProvider(
                flowType: .default,
                featureFlagger: MockFeatureFlagger(),
                isVPNDownloadReasonAvailable: { isVPNDownloadReasonAvailable }
            )
            #expect(!sut.downloadReasonContent.options.contains { $0.reason == .vpn })

            // WHEN
            isVPNDownloadReasonAvailable = true

            // THEN
            #expect(sut.downloadReasonContent.options.last?.reason == .vpn)
        }

        private static let expectedGridOptions: [OnboardingDownloadReasonContent.Option] = [
            .init(reason: .browserPrivately, asset: .animation(.search), title: UserText.Onboarding.DownloadReason.browsePrivately),
            .init(reason: .privateAIChat, asset: .animation(.duckAIChat), title: UserText.Onboarding.DownloadReason.chatWithAI),
            .init(reason: .noAI, asset: .animation(.noAI), title: UserText.Onboarding.DownloadReason.removeAI),
            .init(reason: .blockAds, asset: .animation(.imageSweep), title: UserText.Onboarding.DownloadReason.blockAds)
        ]

        private static let expectedListOptions: [OnboardingDownloadReasonContent.Option] = [
            .init(reason: .browserPrivately, asset: .icon(.search), title: UserText.Onboarding.DownloadReason.List.browsePrivately),
            .init(reason: .privateAIChat, asset: .icon(.aiChat), title: UserText.Onboarding.DownloadReason.List.chatWithAI),
            .init(reason: .noAI, asset: .icon(.block), title: UserText.Onboarding.DownloadReason.List.removeAI),
            .init(reason: .blockAds, asset: .icon(.adsBlocked), title: UserText.Onboarding.DownloadReason.List.blockAds),
            .init(reason: .vpn, asset: .icon(.vpn), title: UserText.Onboarding.DownloadReason.vpn)
        ]

    }

    @MainActor
    @Suite("Personalization Content")
    struct PersonalizationContent {
        private let sut: OnboardingIntroContentProvider

        init() {
            sut = OnboardingIntroContentProvider(flowType: .default, featureFlagger: MockFeatureFlagger())
        }

        @Test("AI-model personalization content matches the expected copy")
        func aiModelPersonalizationContent() {
            // GIVEN
            let expected = OnboardingAIModelContent(
                title: "Pick an AI to try first",
                message: "With Duck.ai, you can swap anytime.",
                primaryCTA: "Next",
                daxAnimation: .wingLeft
            )

            // WHEN
            let result = sut.aiModelPersonalizationContent

            // THEN
            #expect(result == expected)
        }

        @Test("Address-bar toggle-mode personalization content matches the expected copy and icon")
        func addressBarToggleModePersonalizationContent() {
            // GIVEN
            let expected = OnboardingAddressBarToggleModeContent(
                title: "Want new tabs to open with AI chat?",
                icon: OnboardingImageResources.Personalization.addressBarToggleMode,
                footer: "You can switch to Search with one tap.",
                primaryCTA: "Open Tabs With AI Chat",
                secondaryCTA: "Not Now",
                daxAnimation: nil
            )

            // WHEN
            let result = sut.addressBarToggleModePersonalizationContent

            // THEN
            #expect(result == expected)
        }

        @Test("AI-search (no-AI) personalization content matches the expected copy and toggles")
        func aiSearchPersonalizationContent() {
            // GIVEN
            let expected = OnboardingPersonalizationContent(
                title: "Search without AI",
                message: nil,
                items: [
                    .init(type: .searchAssist, title: "Search Assist", subtitle: "Include AI-generated answers with search results"),
                    .init(type: .aiGeneratedImages, title: "Hide AI-generated images", subtitle: "Filter out known AI spam sites from image search results")
                ],
                primaryCTA: "Next",
                daxAnimation: .wingLeft
            )

            // WHEN
            let result = sut.aiSearchPersonalizationContent

            // THEN
            #expect(result == expected)
        }

        @Test("Keep-Duck.ai personalization content matches the expected copy and icon")
        func aiChatEnabledPersonalizationContent() {
            // GIVEN
            let expected = OnboardingDuckAIEnabledPersonalizationContent(
                icon: OnboardingImageResources.Personalization.addressBarToggleMode,
                title: "Want the option to chat privately with popular AIs?",
                message: "In Duck.ai, your chats are anonymized by us and never used to train AI.",
                primaryCTA: "Turn Duck.ai On",
                secondaryCTA: "Keep Duck.ai Off",
                daxAnimation: nil
            )

            // WHEN
            let result = sut.aiChatEnabledPersonalizationContent

            // THEN
            #expect(result == expected)
        }

        @Test("Ad-blocking personalization content matches the expected copy and nested cookie toggles")
        func adBlockingPersonalizationContent() {
            // GIVEN
            let expected = OnboardingPersonalizationContent(
                title: "Internet, without the noise.",
                message: nil,
                items: [
                    .init(type: .youTubeAdBlocking, title: "Block video ads on YouTube", subtitle: nil),
                    .init(
                        type: .rejectOptionalCookies,
                        title: "Reject optional cookies",
                        subtitle: "Maximizes privacy and closes cookie pop-ups",
                        dependentItems: [
                            .init(
                                type: .acceptOtherCookies,
                                title: "Accept some cookies",
                                subtitle: "Hides more pop-ups by accepting cookies that can’t be rejected"
                            )
                        ]
                    )
                ],
                primaryCTA: "Next",
                daxAnimation: .wingLeft,
                footer: "You can always adjust later in Settings."
            )

            // WHEN
            let result = sut.adBlockingPersonalizationContent

            // THEN
            #expect(result == expected)
        }
    }

    @MainActor
    @Suite("Dax Animations")
    struct DaxAnimations {

        @Test(
            "Check intro step uses thumbUp animation",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func introStepDaxAnimation(flow: OnboardingFlowType) {
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())
            #expect(sut.introStepContent.daxAnimation == .thumbUp)
        }

        @Test(
            "Check download reason uses wingBottom animation",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func downloadReasonDaxAnimation(flow: OnboardingFlowType) {
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())
            #expect(sut.downloadReasonContent.daxAnimation == .wingBottom)
        }

        @Test(
            "Check browser comparison uses wingBottom animation",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func browserComparisonDaxAnimation(flow: OnboardingFlowType) {
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())
            #expect(sut.setDefaultBrowserContent.daxAnimation == .wingBottom)
        }

        @Test(
            "Check AI comparison uses wingBottom animation",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func aiIntroDaxAnimation(flow: OnboardingFlowType) {
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())
            #expect(sut.aiIntroContent.daxAnimation == .wingBottom)
        }

        @Test(
            "Check add to dock uses wingLeft animation",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func addToDockDaxAnimation(flow: OnboardingFlowType) {
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())
            #expect(sut.addToDockContent.daxAnimation == .wingLeft)
        }

        @Test(
            "Check app icon color uses wingRight animation",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func appIconColorDaxAnimation(flow: OnboardingFlowType) {
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())
            #expect(sut.appIconColorContent.daxAnimation == .wingRight)
        }

        @Test(
            "Check address bar position has no overlay animation (Dax is embedded in the background)",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func addressBarPositionDaxAnimation(flow: OnboardingFlowType) {
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())
            #expect(sut.addressBarPositionContent.daxAnimation == nil)
        }

        @Test(
            "Check search experience uses wingLeft animation",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func searchExperienceDaxAnimation(flow: OnboardingFlowType) {
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())
            #expect(sut.searchExperienceContent.daxAnimation == .wingLeft)
        }

        @Test(
            "Check duck.ai query has no animation",
            arguments: [.default, .duckAI] as [OnboardingFlowType]
        )
        func duckAIQueryDaxAnimation(flow: OnboardingFlowType) {
            let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())
            #expect(sut.duckAIQueryContent.daxAnimation == nil)
        }

    }

}

@MainActor
@Suite("Onboarding - Content Provider - Returning user setup")
struct OnboardingQuickSetupContentProviderTests {

    @available(iOS 16, macOS 13, *)
    @Test(
        "Start button matches the flow's skip button",
        .timeLimit(.minutes(1)),
        arguments: zip(
            [OnboardingFlowType.default, .duckAI],
            [UserText.Onboarding.Skip.confirmSkipOnboardingCTA, UserText.Onboarding.DuckAICPP.Skip.confirmSkipOnboardingCTA]
        )
    )
    func startButtonMatchesFlow(flow: OnboardingFlowType, expectedCTA: String) {
        let sut = OnboardingIntroContentProvider(flowType: flow, featureFlagger: MockFeatureFlagger())

        #expect(sut.quickSetupContent.primaryCTA == expectedCTA)
    }

}
