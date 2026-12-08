//
//  NewTabPageOmnibarModelsProviderTests.swift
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

import XCTest
import AIChat
import Combine
import FeatureFlags_macOS
import PrivacyConfig
import SharedTestUtilities
import NewTabPage
@_spi(Testing) @testable import Subscription
@testable import DuckDuckGo_Privacy_Browser

@MainActor
final class NewTabPageOmnibarModelsProviderTests: XCTestCase {

    private var mockModelsService: MockModelsService!
    private var mockSubscriptionManager: SubscriptionManagerMock!
    private var mockFeatureFlagger: MockFeatureFlagger!
    private var provider: NewTabPageOmnibarModelsProvider!

    override func setUp() {
        super.setUp()
        mockModelsService = MockModelsService()
        mockSubscriptionManager = SubscriptionManagerMock()
        // The tab-attachment limit defaults on, so enable it here; the off case has its own test.
        mockFeatureFlagger = MockFeatureFlagger()
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatTabAttachmentLimit]
        provider = NewTabPageOmnibarModelsProvider(
            modelsService: mockModelsService,
            subscriptionManager: mockSubscriptionManager,
            featureFlagger: mockFeatureFlagger
        )
    }

    override func tearDown() {
        provider = nil
        mockModelsService = nil
        mockSubscriptionManager = nil
        mockFeatureFlagger = nil
        super.tearDown()
    }

    // MARK: - Mapping Tests

    func testWhenFetchingModelsThenFieldsAreMappedCorrectly() async {
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "gpt-4o-mini", name: "GPT-4o mini", shortName: "4o-mini",
                            supportsImageUpload: true, supportedTools: ["WebSearch", "NewsSearch"], accessTier: ["free"])
        ]

        let sections = await provider.fetchAIModelSections()
        let item = sections.first?.items.first

        XCTAssertEqual(item?.id, "gpt-4o-mini")
        XCTAssertEqual(item?.name, "GPT-4o mini")
        XCTAssertEqual(item?.shortName, "4o-mini")
        XCTAssertTrue(item?.isAvailable == true)
        XCTAssertTrue(item?.supportsImageUpload == true)
        XCTAssertEqual(item?.supportedTools, ["WebSearch", "NewsSearch"])
        XCTAssertNil(item?.accessTier)
    }

    func testWhenFreeUserThenPremiumModelsAreDisabled() async {
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "free-model", accessTier: ["free"]),
            makeRemoteModel(id: "premium-model", accessTier: ["plus", "pro"]),
        ]

        let sections = await provider.fetchAIModelSections()
        let allItems = sections.flatMap(\.items)

        let freeItem = allItems.first(where: { $0.id == "free-model" })
        let premiumItem = allItems.first(where: { $0.id == "premium-model" })

        XCTAssertTrue(freeItem?.isAvailable == true)
        XCTAssertTrue(premiumItem?.isAvailable == false)
    }

    func testWhenSubscribedUserThenAllAccessibleModelsAreEnabled() async {
        mockSubscriptionManager.resultSubscription = .success(makeSubscription(tier: .plus))
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "free-model", accessTier: ["free", "plus"]),
            makeRemoteModel(id: "plus-model", accessTier: ["plus", "pro"]),
        ]

        let sections = await provider.fetchAIModelSections()
        let allItems = sections.flatMap(\.items)

        XCTAssertTrue(allItems.allSatisfy(\.isAvailable))
    }

    /// A Pro-only model must still show (disabled, with an upsell) to a Plus subscriber, not be dropped.
    func testWhenSubscribedPlusUserThenProOnlyModelIsShownDisabledWithUpgradeUpsell() async {
        // `upsell` only ships while the kill switch is on.
        mockFeatureFlagger.enabledFeatureFlags.append(.aiChatOmnibarSubscriptionUpsell)
        mockSubscriptionManager.resultSubscription = .success(makeSubscription(tier: .plus))
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "plus-model", accessTier: ["plus", "pro"]),
            makeRemoteModel(id: "pro-only", accessTier: ["pro"]),
            makeRemoteModel(id: "free-model", accessTier: ["free", "plus"]),
        ]

        let sections = await provider.fetchAIModelSections()
        let allItems = sections.flatMap(\.items)
        let proOnlyItem = allItems.first(where: { $0.id == "pro-only" })

        XCTAssertTrue(allItems.contains(where: { $0.id == "plus-model" }))
        XCTAssertTrue(allItems.contains(where: { $0.id == "free-model" }))
        XCTAssertEqual(proOnlyItem?.isAvailable, false)
        XCTAssertEqual(proOnlyItem?.accessTier, "pro")
        XCTAssertEqual(proOnlyItem?.upsell, "upgrade")
    }

    /// Where the storefront sells nothing, the purchase page would only fail.
    func testWhenFreeUserHasNoAppStoreProductsThenGatedModelsAndEffortsAreHidden() async {
        mockFeatureFlagger.enabledFeatureFlags.append(.aiChatOmnibarSubscriptionUpsell)
        mockSubscriptionManager.hasAppStoreProductsAvailable = false
        mockModelsService.modelsToReturn = [
            makeRemoteModel(
                id: "reasoning-model",
                supportedReasoningEffort: [.none, .low],
                accessTier: ["free"],
                reasoningEffortAccess: [
                    AIChatReasoningEffortAccess(effort: .none, accessTier: ["free"], entityHasAccess: true),
                    AIChatReasoningEffortAccess(effort: .low, accessTier: ["plus", "pro"], entityHasAccess: false)
                ]
            ),
            makeRemoteModel(id: "pro-only", accessTier: ["pro"]),
        ]

        let sections = await provider.fetchAIModelSections()
        let items = sections.flatMap(\.items)

        XCTAssertEqual(items.map(\.id), ["reasoning-model"])
        XCTAssertEqual(items.first?.reasoningEfforts.map(\.isAvailable), [true])
        XCTAssertFalse(provider.allowsSubscriptionUpsell)
    }

    /// A subscriber may have bought on Stripe, so an empty storefront doesn't stop the upgrade.
    func testWhenPlusUserHasNoAppStoreProductsThenGatedModelStillOffersUpgrade() async {
        mockFeatureFlagger.enabledFeatureFlags.append(.aiChatOmnibarSubscriptionUpsell)
        mockSubscriptionManager.hasAppStoreProductsAvailable = false
        mockSubscriptionManager.resultSubscription = .success(makeSubscription(tier: .plus))
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "plus-model", accessTier: ["plus", "pro"]),
            makeRemoteModel(id: "pro-only", accessTier: ["pro"]),
        ]

        let sections = await provider.fetchAIModelSections()

        XCTAssertEqual(sections.flatMap(\.items).first(where: { $0.id == "pro-only" })?.upsell, "upgrade")
        XCTAssertTrue(provider.allowsSubscriptionUpsell)
    }

    // MARK: - Attachment Limits Tests

    func testWhenResponseHasNoAttachmentLimitsThenFileAndImageLimitsAreNilButTabLimitIsPresent() async {
        mockModelsService.modelsToReturn = [makeRemoteModel(id: "free-model", accessTier: ["free"])]
        mockModelsService.attachmentLimitsToReturn = nil

        _ = await provider.fetchAIModelSections()

        // File/image limits absent, tab cap still forwarded. Asserted via Equatable (fields are internal).
        let expected = NewTabPageDataModel.AttachmentLimits(
            files: nil,
            images: nil,
            tabs: .init(maxAttached: AIChatOmnibarController.maxTabAttachments)
        )
        XCTAssertEqual(provider.attachmentLimits, expected)
    }

    func testWhenTabAttachmentLimitFlagOffThenTabsLimitIsOmitted() async {
        mockFeatureFlagger.enabledFeatureFlags = []
        mockModelsService.modelsToReturn = [makeRemoteModel(id: "free-model", accessTier: ["free"])]
        mockModelsService.attachmentLimitsToReturn = makeAttachmentLimits()

        _ = await provider.fetchAIModelSections()

        // Kill switch off: files/images still mapped, but no tab cap is forwarded to the web.
        XCTAssertEqual(provider.attachmentLimits, expectedAttachmentLimits(base: freeBase, tabsMaxAttached: nil))
    }

    func testWhenResponseHasAttachmentLimitsThenTheyAreMappedForFreeTier() async {
        mockModelsService.modelsToReturn = [makeRemoteModel(id: "free-model", accessTier: ["free"])]
        mockModelsService.attachmentLimitsToReturn = makeAttachmentLimits()

        _ = await provider.fetchAIModelSections()

        XCTAssertEqual(provider.attachmentLimits, expectedAttachmentLimits(base: freeBase))
    }

    func testWhenPlusUserThenPlusAttachmentLimitsAreMapped() async {
        mockSubscriptionManager.resultSubscription = .success(makeSubscription(tier: .plus))
        mockModelsService.modelsToReturn = [makeRemoteModel(id: "plus-model", accessTier: ["plus"])]
        mockModelsService.attachmentLimitsToReturn = makeAttachmentLimits()

        _ = await provider.fetchAIModelSections()

        XCTAssertEqual(provider.attachmentLimits, expectedAttachmentLimits(base: plusBase))
    }

    func testWhenProUserThenProAttachmentLimitsAreMapped() async {
        mockSubscriptionManager.resultSubscription = .success(makeSubscription(tier: .pro))
        mockModelsService.modelsToReturn = [makeRemoteModel(id: "pro-model", accessTier: ["pro"])]
        mockModelsService.attachmentLimitsToReturn = makeAttachmentLimits()

        _ = await provider.fetchAIModelSections()

        XCTAssertEqual(provider.attachmentLimits, expectedAttachmentLimits(base: proBase))
    }

    func testWhenFetchFailsThenAttachmentLimitsRemainNil() async {
        mockModelsService.errorToThrow = NSError(domain: "test", code: -1)

        _ = await provider.fetchAIModelSections()

        XCTAssertNil(provider.attachmentLimits)
    }

    // MARK: - Reasoning Effort Tests

    /// One entry per conceptual mode, not per raw effort — `id` is the mode's representative effort.
    func testWhenModelHasSupportedReasoningEffortThenItIsMappedToItem() async {
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "reasoning-model", supportedReasoningEffort: [.none, .low, .medium], accessTier: ["free"])
        ]

        let sections = await provider.fetchAIModelSections()
        let item = sections.flatMap(\.items).first(where: { $0.id == "reasoning-model" })

        XCTAssertEqual(item?.reasoningEfforts.map(\.id), ["none", "low", "medium"])
        XCTAssertEqual(item?.reasoningEfforts.map(\.isAvailable), [true, true, true])
        XCTAssertEqual(item?.reasoningEfforts.map(\.upsell), [nil, nil, nil])
        XCTAssertEqual(item?.reasoningEfforts.first?.name, UserText.aiChatReasoningEffortFastTitle)
        XCTAssertEqual(item?.reasoningEfforts.first?.description, UserText.aiChatReasoningEffortFastSubtitle)
    }

    func testWhenModelHasNoReasoningSupportThenMappedItemHasEmptyArray() async {
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "plain-model", accessTier: ["free"])
        ]

        let sections = await provider.fetchAIModelSections()
        let item = sections.flatMap(\.items).first(where: { $0.id == "plain-model" })

        XCTAssertEqual(item?.reasoningEfforts, [])
    }

    /// A reasoning effort gated behind a higher tier than the user's must be mapped `unavailable`
    /// with the right `upsell` flow, while effort ids/order stay stable regardless of gating.
    func testWhenReasoningEffortIsGatedForPlusUserThenItIsMappedUnavailableWithUpgradeUpsell() async {
        // `upsell` only ships while the kill switch is on.
        mockFeatureFlagger.enabledFeatureFlags.append(.aiChatOmnibarSubscriptionUpsell)
        mockSubscriptionManager.resultSubscription = .success(makeSubscription(tier: .plus))
        mockModelsService.modelsToReturn = [
            makeRemoteModel(
                id: "reasoning-model",
                supportedReasoningEffort: [.none, .low, .medium],
                accessTier: ["free", "plus", "pro"],
                reasoningEffortAccess: [
                    AIChatReasoningEffortAccess(effort: .none, accessTier: ["free", "plus", "pro"], entityHasAccess: true),
                    AIChatReasoningEffortAccess(effort: .low, accessTier: ["free", "plus", "pro"], entityHasAccess: true),
                    AIChatReasoningEffortAccess(effort: .medium, accessTier: ["pro"], entityHasAccess: false)
                ]
            )
        ]

        let sections = await provider.fetchAIModelSections()
        let efforts = sections.flatMap(\.items).first(where: { $0.id == "reasoning-model" })?.reasoningEfforts

        XCTAssertEqual(efforts?.map(\.id), ["none", "low", "medium"])
        XCTAssertEqual(efforts?.map(\.isAvailable), [true, true, false])
        XCTAssertEqual(efforts?.last?.upsell, "upgrade")
        XCTAssertEqual(efforts?.last?.name, UserText.aiChatReasoningEffortMediumTitle)
    }

    /// `extendedReasoning` supports two raw efforts (`.high` then `.medium`); the representative
    /// one picked for display is `.high`. Availability must be checked against that specific
    /// effort, not whether the mode has *any* accessible effort — otherwise a Plus user with only
    /// `.medium` access would see the `.high`-labeled row reported as available.
    func testWhenRepresentativeEffortIsGatedButModeHasAnotherAccessibleEffortThenItIsMappedUnavailable() async {
        // `upsell` only ships while the kill switch is on.
        mockFeatureFlagger.enabledFeatureFlags.append(.aiChatOmnibarSubscriptionUpsell)
        mockSubscriptionManager.resultSubscription = .success(makeSubscription(tier: .plus))
        mockModelsService.modelsToReturn = [
            makeRemoteModel(
                id: "reasoning-model",
                supportedReasoningEffort: [.none, .low, .high, .medium],
                accessTier: ["free", "plus", "pro"],
                reasoningEffortAccess: [
                    AIChatReasoningEffortAccess(effort: .none, accessTier: ["free", "plus", "pro"], entityHasAccess: true),
                    AIChatReasoningEffortAccess(effort: .low, accessTier: ["free", "plus", "pro"], entityHasAccess: true),
                    AIChatReasoningEffortAccess(effort: .high, accessTier: ["pro"], entityHasAccess: false),
                    AIChatReasoningEffortAccess(effort: .medium, accessTier: ["plus", "pro"], entityHasAccess: true)
                ]
            )
        ]

        let sections = await provider.fetchAIModelSections()
        let efforts = sections.flatMap(\.items).first(where: { $0.id == "reasoning-model" })?.reasoningEfforts

        XCTAssertEqual(efforts?.map(\.id), ["none", "low", "high"])
        XCTAssertEqual(efforts?.map(\.isAvailable), [true, true, false])
        XCTAssertEqual(efforts?.last?.upsell, "upgrade")
    }

    /// The same gated effort routes to "subscribe" rather than "upgrade" for a free user.
    func testWhenReasoningEffortIsGatedForFreeUserThenItIsMappedUnavailableWithSubscribeUpsell() async {
        // `upsell` only ships while the kill switch is on.
        mockFeatureFlagger.enabledFeatureFlags.append(.aiChatOmnibarSubscriptionUpsell)
        mockModelsService.modelsToReturn = [
            makeRemoteModel(
                id: "reasoning-model",
                supportedReasoningEffort: [.none, .low],
                accessTier: ["free"],
                reasoningEffortAccess: [
                    AIChatReasoningEffortAccess(effort: .none, accessTier: ["free"], entityHasAccess: true),
                    AIChatReasoningEffortAccess(effort: .low, accessTier: ["plus", "pro"], entityHasAccess: false)
                ]
            )
        ]

        let sections = await provider.fetchAIModelSections()
        let efforts = sections.flatMap(\.items).first(where: { $0.id == "reasoning-model" })?.reasoningEfforts

        XCTAssertEqual(efforts?.last?.isAvailable, false)
        XCTAssertEqual(efforts?.last?.upsell, "subscribe")
    }

    // MARK: - Section Structure Tests

    func testWhenFreeUserThenTwoSectionsReturned() async {
        mockFeatureFlagger.enabledFeatureFlags.append(.aiChatOmnibarSubscriptionUpsell)
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "free-model", accessTier: ["free"]),
            makeRemoteModel(id: "premium-model", accessTier: ["plus"]),
        ]

        let sections = await provider.fetchAIModelSections()

        XCTAssertEqual(sections.count, 2)
        XCTAssertNil(sections[0].header)
        XCTAssertNotNil(sections[1].header)
    }

    func testWhenSubscribedUserHasGatedModelThenTwoSectionsReturned() async {
        mockFeatureFlagger.enabledFeatureFlags.append(.aiChatOmnibarSubscriptionUpsell)
        mockSubscriptionManager.resultSubscription = .success(makeSubscription(tier: .plus))
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "plus-model", accessTier: ["plus"]),
            makeRemoteModel(id: "pro-only", accessTier: ["pro"]),
        ]

        let sections = await provider.fetchAIModelSections()

        XCTAssertEqual(sections.count, 2)
        XCTAssertNil(sections[0].header)
        XCTAssertNotNil(sections[1].header)
    }

    /// A free user whose entire model list is gated must get a single gated section, not a stray
    /// empty headerless section in front of it (Cursor Bugbot, PR #5793).
    func testWhenFreeUserHasNoAccessibleModelsThenOnlyGatedSectionReturned() async {
        mockFeatureFlagger.enabledFeatureFlags.append(.aiChatOmnibarSubscriptionUpsell)
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "premium-model", accessTier: ["plus"]),
        ]

        let sections = await provider.fetchAIModelSections()

        XCTAssertEqual(sections.count, 1)
        XCTAssertNotNil(sections[0].header)
        XCTAssertEqual(sections[0].items.map(\.id), ["premium-model"])
    }

    /// A subscribed user with nothing gated gets one flat section — this is what regressed to two
    /// sections under the old Basic/Advanced split (Asana comment 1216793923923610).
    func testWhenSubscribedUserHasNothingGatedThenSingleSectionReturned() async {
        mockSubscriptionManager.resultSubscription = .success(makeSubscription(tier: .plus))
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "plus-model", accessTier: ["plus"]),
            makeRemoteModel(id: "free-model", accessTier: ["free", "plus"]),
        ]

        let sections = await provider.fetchAIModelSections()

        XCTAssertEqual(sections.count, 1)
        XCTAssertNil(sections[0].header)
    }

    /// Mirrors the address bar: accessible models render as one flat section regardless of tier.
    /// The old Basic/Advanced split left a stray section for a Pro user (Asana comment 1216793923923610).
    func testWhenProUserHasBothBasicAndAdvancedModelsThenSingleFlatSectionReturned() async {
        mockSubscriptionManager.resultSubscription = .success(makeSubscription(tier: .pro))
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "basic-model", accessTier: ["free", "plus", "pro"]),
            makeRemoteModel(id: "advanced-model", accessTier: ["plus", "pro"]),
        ]

        let sections = await provider.fetchAIModelSections()

        XCTAssertEqual(sections.count, 1)
        XCTAssertNil(sections[0].header)
        XCTAssertEqual(Set(sections[0].items.map(\.id)), ["basic-model", "advanced-model"])
    }

    // MARK: - Caching

    func testWhenFetchSucceedsThenLastFetchedSectionsIsCached() async {
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "free-model", accessTier: ["free"]),
        ]

        XCTAssertNil(provider.lastFetchedSections)

        _ = await provider.fetchAIModelSections()

        XCTAssertEqual(provider.lastFetchedSections?.flatMap(\.items).map(\.id), ["free-model"])
    }

    func testWhenFetchFailsThenLastFetchedSectionsRemainsNil() async {
        mockModelsService.errorToThrow = NSError(domain: "test", code: -1)

        _ = await provider.fetchAIModelSections()

        XCTAssertNil(provider.lastFetchedSections)
    }

    // MARK: - Error Handling

    func testWhenFetchFailsThenEmptySectionsReturned() async {
        mockModelsService.errorToThrow = NSError(domain: "test", code: -1)

        let sections = await provider.fetchAIModelSections()

        XCTAssertTrue(sections.isEmpty)
    }

    func testWhenNothingFetchedYetThenNewChatDefaultIsUnknown() {
        XCTAssertNil(provider.newChatDefaults.selectionOrLocalDefaultBeforeModelsLoad)
    }

    func testWhenPaidUserFetchFailsThenNewChatDefaultIsPaidLocalDefault() async {
        mockSubscriptionManager.resultSubscription = .success(makeSubscription(tier: .plus))
        mockModelsService.errorToThrow = NSError(domain: "test", code: -1)

        _ = await provider.fetchAIModelSections()

        XCTAssertEqual(provider.newChatDefaults.selectionOrLocalDefaultBeforeModelsLoad?.modelId, "gpt-5.6-terra")
    }

    /// A transient failure after a prior success must not pair a fresh-empty model list with the
    /// stale `isEligibleForFreeTrial`/`attachmentLimits` left over from that success.
    func testWhenFetchFailsAfterPriorSuccessThenLastKnownGoodSectionsAreReturned() async {
        mockSubscriptionManager.isEligibleForFreeTrialResult = true
        mockModelsService.modelsToReturn = [makeRemoteModel(id: "free-model", accessTier: ["free"])]
        let goodSections = await provider.fetchAIModelSections()
        XCTAssertFalse(goodSections.isEmpty)

        mockModelsService.errorToThrow = NSError(domain: "test", code: -1)
        let sectionsAfterFailure = await provider.fetchAIModelSections()

        XCTAssertEqual(sectionsAfterFailure.flatMap(\.items).map(\.id), goodSections.flatMap(\.items).map(\.id))
        XCTAssertTrue(provider.isEligibleForFreeTrial)
    }

    func testWhenSubscriptionFailsThenDefaultsToFreeUser() async {
        mockSubscriptionManager.resultSubscription = .failure(NSError(domain: "test", code: -1))
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "free-model", accessTier: ["free"]),
            makeRemoteModel(id: "premium-model", accessTier: ["plus"]),
        ]

        let sections = await provider.fetchAIModelSections()
        let premiumItem = sections.flatMap(\.items).first(where: { $0.id == "premium-model" })

        XCTAssertTrue(premiumItem?.isAvailable == false)
    }

    // MARK: - Free Trial Eligibility

    func testWhenFreeUserEligibleForFreeTrialThenProviderReflectsIt() async {
        mockSubscriptionManager.isEligibleForFreeTrialResult = true
        mockModelsService.modelsToReturn = [makeRemoteModel(id: "free-model", accessTier: ["free"])]

        _ = await provider.fetchAIModelSections()

        XCTAssertTrue(provider.isEligibleForFreeTrial)
    }

    func testWhenFreeUserNotEligibleForFreeTrialThenProviderReflectsIt() async {
        mockSubscriptionManager.isEligibleForFreeTrialResult = false
        mockModelsService.modelsToReturn = [makeRemoteModel(id: "free-model", accessTier: ["free"])]

        _ = await provider.fetchAIModelSections()

        XCTAssertFalse(provider.isEligibleForFreeTrial)
    }

    /// StoreKit trial eligibility is independent of subscription tier — an existing subscriber can
    /// still read as eligible. The tier check has to win, or a subscriber would see "Try for Free".
    func testWhenSubscribedUserThenNotEligibleForFreeTrialRegardlessOfStoreKit() async {
        mockSubscriptionManager.resultSubscription = .success(makeSubscription(tier: .plus))
        mockSubscriptionManager.isEligibleForFreeTrialResult = true
        mockModelsService.modelsToReturn = [makeRemoteModel(id: "plus-model", accessTier: ["plus"])]

        _ = await provider.fetchAIModelSections()

        XCTAssertFalse(provider.isEligibleForFreeTrial)
    }

    // MARK: - Models-did-change publisher

    /// `NewTabPageOmnibarClient` refetches whenever this fires — the only way an already-open NTP
    /// tab (one webview reused per window) notices a subscription purchase completing mid-session.
    func testWhenTheSubscriptionChangesThenModelsDidChangePublisherEmits() async {
        let expectation = expectation(description: "modelsDidChangeEmitted")
        let cancellable = provider.modelsDidChangePublisher.sink { expectation.fulfill() }

        mockSubscriptionManager.sendUpdate(.subscriptionChanged(nil))

        await fulfillment(of: [expectation], timeout: 1)
        cancellable.cancel()
    }

    /// Losing a plan or signing out changes no subscription, so an open NTP tab must also refetch on these.
    func testWhenEntitlementsChangeOrTheUserSignsInOrOutThenModelsDidChangePublisherEmits() async {
        let updates = [
            SubscriptionUpdate(event: .entitlementsChanged(userInitiated: false), isAuthenticated: true, entitlements: []),
            SubscriptionUpdate(event: .authenticationChanged, isAuthenticated: false, entitlements: []),
            SubscriptionUpdate(event: .authenticationChanged, isAuthenticated: true, entitlements: [])
        ]
        for update in updates {
            let expectation = expectation(description: "modelsDidChangeEmitted for \(update.event)")
            let cancellable = provider.modelsDidChangePublisher.sink { expectation.fulfill() }

            mockSubscriptionManager.sendUpdate(update)

            await fulfillment(of: [expectation], timeout: 1)
            cancellable.cancel()
        }
    }

    /// On a fresh install purchase eligibility is false until App Store products load, so an open
    /// NTP tab must refetch once they arrive or it keeps hiding the paid models.
    func testWhenAppStoreProductsBecomeAvailableThenModelsDidChangePublisherEmits() async {
        mockSubscriptionManager.hasAppStoreProductsAvailable = false
        let expectation = expectation(description: "modelsDidChangeEmitted")
        let cancellable = provider.modelsDidChangePublisher.sink { expectation.fulfill() }

        mockSubscriptionManager.hasAppStoreProductsAvailable = true

        await fulfillment(of: [expectation], timeout: 1)
        cancellable.cancel()
    }

    // MARK: - Concurrency

    /// Overlapping callers (`NewTabPageOmnibarClient.getConfig` and `refreshModelsAndNotify`) must
    /// not corrupt the cached sections. `@MainActor` isolation serializes these accesses on the main
    /// actor; before isolation the provider was non-isolated, so concurrent writes to
    /// `lastFetchedSections` raced on the array's ARC refcount and double-freed its backing storage
    /// (EXC_BAD_ACCESS in `swift_arrayDestroy`, Sentry APPLE-MACOS-C4H/C6Q/C72). Hammering the
    /// provider from many overlapping tasks must complete with a well-formed cache; most effective
    /// under the Thread Sanitizer.
    func testWhenFetchedConcurrentlyThenCachedSectionsAreNotCorrupted() async {
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "free-model", accessTier: ["free"]),
            makeRemoteModel(id: "premium-model", accessTier: ["plus", "pro"]),
        ]
        let provider = self.provider!

        // Child tasks only return values; assertions run in this `@MainActor` parent so XCTest
        // failure recording is never invoked concurrently from background executors.
        let fetchedIDs = await withTaskGroup(of: [String]?.self) { group -> [[String]] in
            for _ in 0..<500 {
                group.addTask {
                    await provider.fetchAIModelSections().flatMap(\.items).map(\.id)
                }
                // Interleave concurrent reads of the cached property with the in-flight writes.
                group.addTask {
                    _ = await provider.lastFetchedSections
                    return nil
                }
            }
            return await group.reduce(into: [[String]]()) { result, ids in
                if let ids { result.append(ids) }
            }
        }

        for ids in fetchedIDs {
            XCTAssertEqual(Set(ids), ["free-model", "premium-model"])
        }
        XCTAssertEqual(Set(provider.lastFetchedSections?.flatMap(\.items).map(\.id) ?? []),
                       ["free-model", "premium-model"])
    }

    // MARK: - Recommendation Label / Gated Section Copy Tests

    /// Labelled models sort before unlabelled ones regardless of input order, and only the
    /// labelled one carries the label copy as its `description`.
    func testWhenModelsHaveRecommendationLabelsThenLabelledModelsComeFirstWithDescription() async {
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "plain-model", accessTier: ["free"]),
            makeRemoteModel(id: "labelled-model", accessTier: ["free"], label: .everydayUse),
        ]

        let sections = await provider.fetchAIModelSections()
        let items = sections.first?.items ?? []

        XCTAssertEqual(items.map(\.id), ["labelled-model", "plain-model"])
        XCTAssertEqual(items.first?.description, UserText.aiChatModelPickerLabelEverydayUse)
        XCTAssertNil(items.last?.description)
    }

    /// Gated rows never show a subtitle, matching the address bar's `gatedModel` picker item (no
    /// subtitle param); only the accessible section carries the label copy as `description`.
    func testWhenGatedModelHasRecommendationLabelThenDescriptionIsNilButAccessibleLabelledModelKeepsIt() async {
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "accessible-labelled", accessTier: ["free"], label: .everydayUse),
            makeRemoteModel(id: "gated-labelled", accessTier: ["plus"], label: .everydayUse),
        ]

        let sections = await provider.fetchAIModelSections()
        let accessibleItem = sections.first?.items.first(where: { $0.id == "accessible-labelled" })
        let gatedItem = sections.last?.items.first(where: { $0.id == "gated-labelled" })

        XCTAssertEqual(accessibleItem?.description, UserText.aiChatModelPickerLabelEverydayUse)
        XCTAssertNil(gatedItem?.description)
    }

    func testWhenFreeUserEligibleForFreeTrialThenGatedSectionHeaderIsTryFree() async {
        mockFeatureFlagger.enabledFeatureFlags.append(.aiChatOmnibarSubscriptionUpsell)
        mockSubscriptionManager.isEligibleForFreeTrialResult = true
        mockModelsService.modelsToReturn = [makeRemoteModel(id: "premium-model", accessTier: ["plus"])]

        let sections = await provider.fetchAIModelSections()

        XCTAssertEqual(sections.first?.header, UserText.aiChatModelPickerTryFreeSectionHeader)
    }

    func testWhenFreeUserNotEligibleForFreeTrialThenGatedSectionHeaderIsAvailableWithPaidPlans() async {
        mockFeatureFlagger.enabledFeatureFlags.append(.aiChatOmnibarSubscriptionUpsell)
        mockSubscriptionManager.isEligibleForFreeTrialResult = false
        mockModelsService.modelsToReturn = [makeRemoteModel(id: "premium-model", accessTier: ["plus"])]

        let sections = await provider.fetchAIModelSections()

        XCTAssertEqual(sections.first?.header, UserText.aiChatModelPickerAvailableWithPaidPlansSectionHeader)
    }

    func testWhenPlusSubscriberHasGatedModelThenGatedSectionHeaderIsAvailableWithPro() async {
        mockFeatureFlagger.enabledFeatureFlags.append(.aiChatOmnibarSubscriptionUpsell)
        mockSubscriptionManager.resultSubscription = .success(makeSubscription(tier: .plus))
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "plus-model", accessTier: ["plus"]),
            makeRemoteModel(id: "pro-only", accessTier: ["pro"]),
        ]

        let sections = await provider.fetchAIModelSections()

        XCTAssertEqual(sections.last?.header, UserText.aiChatModelPickerAvailableWithProSectionHeader)
    }

    /// Kill switch off: the gated section still ships (with its items/upsells) but with no header —
    /// this is the promo the switch exists to suppress.
    func testWhenSubscriptionUpsellFlagOffThenGatedSectionHeaderIsNilButSectionStillShips() async {
        mockSubscriptionManager.isEligibleForFreeTrialResult = true
        mockModelsService.modelsToReturn = [makeRemoteModel(id: "premium-model", accessTier: ["plus"])]

        let sections = await provider.fetchAIModelSections()

        XCTAssertNil(sections.first?.header)
        XCTAssertEqual(sections.first?.items.first?.id, "premium-model")
        // No upsell target either, so the web leaves the row inert instead of opening the dialog.
        XCTAssertNil(sections.first?.items.first?.upsell)
    }

    /// Two efforts are gated behind higher tiers; only the first of them should head the section.
    func testWhenMultipleReasoningEffortsAreGatedThenOnlyFirstGatedEffortHasSectionHeader() async {
        mockFeatureFlagger.enabledFeatureFlags.append(.aiChatOmnibarSubscriptionUpsell)
        mockModelsService.modelsToReturn = [
            makeRemoteModel(
                id: "reasoning-model",
                supportedReasoningEffort: [.none, .low, .medium],
                accessTier: ["free", "plus", "pro"],
                reasoningEffortAccess: [
                    AIChatReasoningEffortAccess(effort: .none, accessTier: ["free", "plus", "pro"], entityHasAccess: true),
                    AIChatReasoningEffortAccess(effort: .low, accessTier: ["plus", "pro"], entityHasAccess: false),
                    AIChatReasoningEffortAccess(effort: .medium, accessTier: ["pro"], entityHasAccess: false)
                ]
            )
        ]

        let sections = await provider.fetchAIModelSections()
        let efforts = sections.flatMap(\.items).first(where: { $0.id == "reasoning-model" })?.reasoningEfforts

        XCTAssertEqual(efforts?.map(\.isAvailable), [true, false, false])
        XCTAssertNil(efforts?.first?.gatedSectionHeader)
        XCTAssertEqual(efforts?[1].gatedSectionHeader, UserText.aiChatModelPickerAvailableWithPaidPlansSectionHeader)
        XCTAssertNil(efforts?[2].gatedSectionHeader)
    }

    /// Kill switch off: no reasoning effort carries a `gatedSectionHeader`, even the first gated one.
    func testWhenSubscriptionUpsellFlagOffThenNoReasoningEffortHasGatedSectionHeader() async {
        mockModelsService.modelsToReturn = [
            makeRemoteModel(
                id: "reasoning-model",
                supportedReasoningEffort: [.none, .low, .medium],
                accessTier: ["free", "plus", "pro"],
                reasoningEffortAccess: [
                    AIChatReasoningEffortAccess(effort: .none, accessTier: ["free", "plus", "pro"], entityHasAccess: true),
                    AIChatReasoningEffortAccess(effort: .low, accessTier: ["plus", "pro"], entityHasAccess: false),
                    AIChatReasoningEffortAccess(effort: .medium, accessTier: ["pro"], entityHasAccess: false)
                ]
            )
        ]

        let sections = await provider.fetchAIModelSections()
        let efforts = sections.flatMap(\.items).first(where: { $0.id == "reasoning-model" })?.reasoningEfforts

        XCTAssertEqual(efforts?.map(\.isAvailable), [true, false, false])
        XCTAssertTrue(efforts?.allSatisfy { $0.gatedSectionHeader == nil } == true)
        XCTAssertTrue(efforts?.allSatisfy { $0.upsell == nil } == true)
    }

    /// A model whose efforts are all available produces no `gatedSectionHeader` anywhere.
    func testWhenAllReasoningEffortsAreAvailableThenNoGatedSectionHeaderProduced() async {
        mockModelsService.modelsToReturn = [
            makeRemoteModel(
                id: "reasoning-model",
                supportedReasoningEffort: [.none, .low, .medium],
                accessTier: ["free"]
            )
        ]

        let sections = await provider.fetchAIModelSections()
        let efforts = sections.flatMap(\.items).first(where: { $0.id == "reasoning-model" })?.reasoningEfforts

        XCTAssertEqual(efforts?.map(\.isAvailable), [true, true, true])
        XCTAssertTrue(efforts?.allSatisfy { $0.gatedSectionHeader == nil } == true)
    }

    // MARK: - Helpers

    private func makeRemoteModel(
        id: String,
        name: String = "Model",
        shortName: String? = nil,
        supportsImageUpload: Bool = false,
        supportedTools: [String] = [],
        supportedReasoningEffort: [AIChatReasoningEffort] = [],
        accessTier: [String],
        reasoningEffortAccess: [AIChatReasoningEffortAccess]? = nil,
        label: AIChatModelLabel? = nil
    ) -> AIChatRemoteModel {
        AIChatRemoteModel(
            id: id,
            name: name,
            modelShortName: shortName ?? id,
            provider: "openai",
            entityHasAccess: true,
            supportsImageUpload: supportsImageUpload,
            supportedTools: supportedTools,
            accessTier: accessTier,
            supportedReasoningEffort: supportedReasoningEffort,
            reasoningEffortAccess: reasoningEffortAccess,
            label: label
        )
    }

    // Distinct base values per tier so tier-specific mapping is verifiable.
    private let freeBase = 10
    private let plusBase = 100
    private let proBase = 1000

    private func makeAttachmentLimits() -> AIChatAttachmentLimits {
        AIChatAttachmentLimits(
            free: makeTierLimits(base: freeBase),
            plus: makeTierLimits(base: plusBase),
            pro: makeTierLimits(base: proBase)
        )
    }

    private func makeTierLimits(base: Int) -> AIChatAttachmentTierLimits {
        AIChatAttachmentTierLimits(
            files: AIChatAttachmentFileLimits(
                maxPerConversation: base + 1,
                maxFileSizeMB: base + 2,
                maxTotalFileSizeBytes: base + 3,
                maxPagesPerFile: base + 4
            ),
            images: AIChatAttachmentImageLimits(
                maxPerTurn: base + 5,
                maxPerConversation: base + 6,
                maxInputCharsWithAttachments: base + 7
            )
        )
    }

    private func expectedAttachmentLimits(base: Int, tabsMaxAttached: Int? = AIChatOmnibarController.maxTabAttachments) -> NewTabPageDataModel.AttachmentLimits {
        NewTabPageDataModel.AttachmentLimits(
            files: .init(
                maxPerConversation: base + 1,
                maxFileSizeMB: base + 2,
                maxTotalFileSizeBytes: base + 3,
                maxPagesPerFile: base + 4
            ),
            images: .init(
                maxPerTurn: base + 5,
                maxPerConversation: base + 6,
                maxInputCharsWithAttachments: base + 7
            ),
            tabs: tabsMaxAttached.map { .init(maxAttached: $0) }
        )
    }

    private func makeSubscription(tier: TierName) -> DuckDuckGoSubscription {
        DuckDuckGoSubscription(
            productId: "test",
            name: "test",
            billingPeriod: .yearly,
            startedAt: Date(),
            expiresOrRenewsAt: Date().addingTimeInterval(86400 * 30),
            platform: .stripe,
            status: .autoRenewable,
            activeOffers: [],
            tier: tier,
            availableChanges: nil,
            pendingPlans: nil,
            planCountry: nil
        )
    }
}

// MARK: - Mocks

@MainActor
private final class MockModelsService: AIChatModelsProviding {
    var modelsToReturn: [AIChatRemoteModel] = []
    var attachmentLimitsToReturn: AIChatAttachmentLimits?
    var errorToThrow: Error?

    func fetchModels() async throws -> AIChatModelsResponse {
        if let error = errorToThrow { throw error }
        return AIChatModelsResponse(models: modelsToReturn, attachmentLimits: attachmentLimitsToReturn)
    }
}
