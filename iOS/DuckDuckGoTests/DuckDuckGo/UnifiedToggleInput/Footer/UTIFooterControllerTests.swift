//
//  UTIFooterControllerTests.swift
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
import XCTest
@testable import DuckDuckGo

@MainActor
final class UTIFooterControllerTests: XCTestCase {

    private var limitsProvider: StubUsageLimitsProvider!
    private var dismissalStore: InMemoryDuckAiUsageWarningDismissalStore!
    private var presenter: SpyUTIFooterPresenter!
    private var viewModel: DuckAiUsageWarningViewModel!
    private var measurementFiring: RecordingUsageWarningPixelFiring!
    private var createImagePixelFiring: MockCreateImagePixelFiring!
    private var selectedModel: (id: String?, shortName: String?) = (nil, nil)
    private var allowsSubscriptionUpsell = true
    private var isTrialEligible = false
    private var animationCount = 0
    private var reportedBlocks: [Bool] = []
    private var termsUserDefaults: UserDefaults!
    private var termsSuiteName: String { String(describing: self) + ".terms" }
    private var sut: UTIFooterController!
    private var privacyKind: UTIAttachmentPrivacyKind?
    private var privacyEnabled = true
    private var privacyDisplayStore: PrivacyDisplayStore!
    private var privacyEvents: [AttachmentPrivacyPixel.Action] = []
    private var privacyEventKinds: [UTIAttachmentPrivacyKind] = []

    private var now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() {
        super.setUp()
        termsUserDefaults = UserDefaults(suiteName: termsSuiteName)
        termsUserDefaults.removePersistentDomain(forName: termsSuiteName)
        now = Date(timeIntervalSince1970: 1_800_000_000)
        limitsProvider = StubUsageLimitsProvider()
        dismissalStore = InMemoryDuckAiUsageWarningDismissalStore()
        presenter = SpyUTIFooterPresenter()
        measurementFiring = RecordingUsageWarningPixelFiring()
        createImagePixelFiring = MockCreateImagePixelFiring()
        selectedModel = (nil, nil)
        allowsSubscriptionUpsell = true
        isTrialEligible = false
        animationCount = 0
        reportedBlocks = []
        viewModel = makeViewModel()
        privacyKind = nil
        privacyEnabled = true
        privacyEvents = []
        privacyEventKinds = []
        privacyDisplayStore = PrivacyDisplayStore()
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: nil)
    }

    private func makeSUT(viewModel: DuckAiUsageWarningViewModel?,
                         termsOfServiceStore: DuckAiTermsOfServiceStore?,
                         multiTabPromotion: UTIFooterMultiTabPromotionSource? = nil) -> UTIFooterController {
        let privacySource = UTIFooterAttachmentPrivacyNoticeSource(
            attachmentKind: { [unowned self] in privacyKind },
            isEnabled: { [unowned self] in privacyEnabled },
            displayStore: privacyDisplayStore)
        let controller = UTIFooterController(viewModel: viewModel,
                                  termsOfServiceStore: termsOfServiceStore,
                                  highUsageNotice: makeNoticeSource(),
                                  attachmentPrivacyNotice: privacySource,
                                  multiTabPromotion: multiTabPromotion,
                                  measurement: DuckAiUsageWarningMeasurement(pixelFiring: measurementFiring),
                                  highUsageMeasurement: DuckAiUsageWarningMeasurement(pixelFiring: measurementFiring),
                                  createImagePixelFiring: createImagePixelFiring,
                                  allowsSubscriptionUpsell: { [unowned self] in allowsSubscriptionUpsell },
                                  animator: { [unowned self] changes in
                                      animationCount += 1
                                      changes()
                                  })
        controller.onAttachmentPrivacyEvent = { [unowned self] action, kind in
            privacyEvents.append(action)
            privacyEventKinds.append(kind)
        }
        controller.presenter = presenter
        controller.onInputBlockChanged = { [unowned self] blocked in reportedBlocks.append(blocked) }
        return controller
    }

    override func tearDown() {
        termsUserDefaults.removePersistentDomain(forName: termsSuiteName)
        termsUserDefaults = nil
        sut = nil
        viewModel = nil
        presenter = nil
        measurementFiring = nil
        createImagePixelFiring = nil
        dismissalStore = nil
        limitsProvider = nil
        super.tearDown()
    }

    func testPriorityResolverOrdersRequiredActionAndInformational() {
        let message = UTIFooterMessageMapper().attachmentPrivacyMessage()
        let ids: [UTIFooterItem.ID] = [.highUsage, .usageWarning, .modelSwitch, .attachmentPrivacy]
        let all = ids.map { UTIFooterItem(id: $0, message: message) }
        XCTAssertEqual(UTIFooterItem.visible(from: all, isEditing: false).map(\.id), [.attachmentPrivacy])
        let ordinary = all.filter { if case .required = $0.type { false } else { true } }
        XCTAssertEqual(UTIFooterItem.visible(from: ordinary, isEditing: false).map(\.id), [.modelSwitch])
        XCTAssertTrue(UTIFooterItem.visible(from: all, isEditing: true).isEmpty)
    }

    func testHiddenHighUsageCannotBeDismissedOrReportAnImpression() {
        limitsProvider.limits = weeklyUsage(75)
        selectedModel = (id: "claude-opus-4-8", shortName: "Opus 4.8")
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        sut.dismiss(.highUsage)
        XCTAssertEqual(sut.currentMessages.map(\.id), [.usageWarning])
        XCTAssertEqual(measurementFiring.events, [.shown(approachingExposure(percentBucket: 75))])

        limitsProvider.limits = .noData
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        XCTAssertEqual(sut.currentMessages.map(\.id), [.highUsage])
        XCTAssertEqual(measurementFiring.events.last, .shown(DuckAiUsageWarningExposure(kind: .highUsageModelNotice,
                                                                                     modelId: "claude-opus-4-8")))
    }


    func testDismissalDoesNotFillVacancyUntilNewOccurrenceEvenWithIdenticalCopy() {
        limitsProvider.limits = weeklyUsage(75)
        sut.refresh()
        let notice = modelSwitchNotice()
        sut.showModelSwitchNotice(notice)
        sut.footerVisibilityChanged(isVisible: true)
        sut.dismiss(.modelSwitch)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        XCTAssertTrue(sut.currentMessages.isEmpty)
        XCTAssertTrue(measurementFiring.events.isEmpty)

        sut.showModelSwitchNotice(notice)
        XCTAssertEqual(sut.currentMessages.map(\.id), [.modelSwitch])
        sut.footerVisibilityChanged(isVisible: true)
        sut.dismiss(.modelSwitch)
        sut.refresh()
        XCTAssertTrue(sut.currentMessages.isEmpty)
    }

    func testAttachmentRemovalImmediatelyFillsVacancyWithoutDismissal() {
        limitsProvider.limits = weeklyUsage(75)
        privacyKind = .image
        sut.refresh()
        sut.showModelSwitchNotice(modelSwitchNotice())

        privacyKind = nil
        sut.refresh()

        XCTAssertEqual(sut.currentMessages.map(\.id), [.modelSwitch])
        XCTAssertFalse(privacyDisplayStore.hasShown)
    }

    func testEndingVisibleMessageImmediatelyFillsItsSlot() {
        limitsProvider.limits = weeklyUsage(75)
        selectedModel = (id: "claude-opus-4-8", shortName: "Opus 4.8")
        sut.refresh()
        sut.showModelSwitchNotice(modelSwitchNotice())
        sut.clearModelSwitchNotice()
        XCTAssertEqual(sut.currentMessages.map(\.id), [.usageWarning])
    }

    func testAttachmentChangeAfterPrivacyShownDoesNotReleaseVacancy() {
        privacyDisplayStore.hasShown = true
        limitsProvider.limits = weeklyUsage(75)
        sut.refresh()
        sut.showModelSwitchNotice(modelSwitchNotice())
        sut.footerVisibilityChanged(isVisible: true)
        sut.dismiss(.modelSwitch)
        privacyKind = .file
        sut.refresh()
        XCTAssertTrue(sut.currentMessages.isEmpty)
        XCTAssertTrue(privacyDisplayStore.hasShown)
    }

    func testCountdownChangesDoNotReleaseDismissalVacancy() {
        limitsProvider.limits = weeklyUsage(75)
        sut.refresh()
        sut.showModelSwitchNotice(modelSwitchNotice())
        sut.footerVisibilityChanged(isVisible: true)
        sut.dismiss(.modelSwitch)
        let previousReset = viewModel.warning?.resetsIn

        now = now.addingTimeInterval(86_400)
        sut.refresh()

        XCTAssertNotEqual(viewModel.warning?.resetsIn, previousReset)
        XCTAssertTrue(sut.currentMessages.isEmpty)
    }

    func testPercentageChangesDoNotReleaseVacancyButNewRequiredMessageDoes() {
        limitsProvider.limits = weeklyUsage(75)
        sut.refresh()
        sut.showModelSwitchNotice(modelSwitchNotice())
        sut.footerVisibilityChanged(isVisible: true)
        sut.dismiss(.modelSwitch)
        limitsProvider.limits = weeklyUsage(90)
        sut.refresh()
        XCTAssertTrue(sut.currentMessages.isEmpty)

        limitsProvider.limits = weeklyReached()
        sut.refresh()
        XCTAssertEqual(sut.currentMessages.map(\.id), [.outOfUsage])
    }

    func testCTADoesNotRevealWaitingHighUsageEvenDuringReentrantRefresh() {
        limitsProvider.limits = weeklyUsage(75)
        selectedModel = (id: "claude-opus-4-8", shortName: "Opus 4.8")
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        viewModel.onAction = { [unowned self] _ in
            limitsProvider.limits = .noData
            sut.refresh()
            XCTAssertTrue(sut.currentMessages.isEmpty)
        }
        sut.performPrimaryAction(.usageWarning)
        sut.refresh()
        XCTAssertTrue(sut.currentMessages.isEmpty)

        selectedModel = (nil, nil)
        sut.refresh()
        selectedModel = (id: "claude-opus-4-8", shortName: "Opus 4.8")
        sut.refresh()
        XCTAssertEqual(sut.currentMessages.map(\.id), [.highUsage])
    }

    func testExitingEditReevaluatesMessagesWaitingAfterDismissal() {
        limitsProvider.limits = weeklyUsage(75)
        sut.refresh()
        sut.showModelSwitchNotice(modelSwitchNotice())
        sut.footerVisibilityChanged(isVisible: true)
        sut.dismiss(.modelSwitch)

        sut.setEditing(true)
        sut.clearModelSwitchNotice()
        sut.setEditing(false)

        XCTAssertEqual(sut.currentMessages.map(\.id), [.usageWarning])
    }

    func testBlockingLimitOutranksCreateImageAndResolvingItRefillsImmediately() {
        limitsProvider.limits = dailyReachedWithWeeklyHandOff()
        sut.refresh()
        sut.showModelSwitchNotice(modelSwitchNotice())
        sut.footerVisibilityChanged(isVisible: true)
        XCTAssertEqual(sut.currentMessages.map(\.id), [.outOfUsage])
        XCTAssertFalse(sut.currentMessage?.isDismissible ?? true)
        viewModel.onAction = { [unowned self] _ in
            limitsProvider.limits = .noData
            sut.refresh()
        }

        sut.performPrimaryAction(.outOfUsage)

        XCTAssertEqual(sut.currentMessages.map(\.id), [.modelSwitch])
        XCTAssertEqual(reportedBlocks.last, false)
    }

    func testOpeningSubscriptionDoesNotDismissBlockingLimit() {
        limitsProvider.limits = weeklyReachedWithUpsell()
        sut.refresh()
        sut.showModelSwitchNotice(modelSwitchNotice())
        sut.footerVisibilityChanged(isVisible: true)
        sut.performPrimaryAction(.outOfUsage)
        XCTAssertEqual(sut.currentMessages.map(\.id), [.outOfUsage])
        XCTAssertTrue(viewModel.warning?.blocksInput == true)
    }

    func testHiddenActionEndingDoesNotReleaseDismissalVacancy() {
        limitsProvider.limits = weeklyUsage(75)
        sut.refresh()
        sut.showModelSwitchNotice(modelSwitchNotice())
        sut.footerVisibilityChanged(isVisible: true)
        sut.dismiss(.modelSwitch)
        sut.clearModelSwitchNotice()
        sut.recordPromptSubmitted()
        sut.refresh()
        XCTAssertTrue(sut.currentMessages.isEmpty)
    }

    func testNewlyApplicableMessageReleasesVacancyEvenWhenDiscoveredByRefresh() {
        limitsProvider.limits = weeklyUsage(75)
        sut.refresh()
        sut.showModelSwitchNotice(modelSwitchNotice())
        sut.footerVisibilityChanged(isVisible: true)
        sut.dismiss(.modelSwitch)
        XCTAssertTrue(sut.currentMessages.isEmpty)

        privacyKind = .file
        sut.refresh()

        XCTAssertEqual(sut.currentMessages.map(\.id), [.attachmentPrivacy])
    }

    func testPrivacyWorksWithoutUsageWarningsModel() {
        let source = UTIFooterAttachmentPrivacyNoticeSource(attachmentKind: { .image },
                                                           isEnabled: { true },
                                                           displayStore: privacyDisplayStore)
        let controller = UTIFooterController(viewModel: nil,
                                             attachmentPrivacyNotice: source,
                                             createImagePixelFiring: createImagePixelFiring,
                                             animator: { $0() })
        controller.presenter = presenter
        controller.refresh()

        XCTAssertEqual(controller.currentMessage, UTIFooterMessageMapper().attachmentPrivacyMessage())
        controller.footerVisibilityChanged(isVisible: true)
        controller.dismissCurrent()
        XCTAssertEqual(controller.currentMessages.map(\.id), [.attachmentPrivacy])
        XCTAssertTrue(privacyDisplayStore.hasShown)
    }

    func testPrivacyOutranksUsageWarningAndRemovalRestoresWarning() {
        limitsProvider.limits = weeklyUsage(75)
        privacyKind = .image
        sut.refresh()
        XCTAssertEqual(sut.currentMessage, UTIFooterMessageMapper().attachmentPrivacyMessage())

        privacyKind = nil
        sut.refresh()
        XCTAssertTrue(sut.currentMessage?.title.contains("75%") == true)
        XCTAssertFalse(privacyDisplayStore.hasShown)
    }

    func testAttachedTabDoesNotTriggerFileUploadPrivacy() {
        let attachment = UnifiedToggleInputAttachment.tab(.init(tabId: "page-tab", title: "Page",
                                                                 url: URL(string: "https://example.com")!, source: .recentTabs))
        XCTAssertNil(UTIAttachmentPrivacyKind(attachment: attachment))
    }

    func testHidingPromotionPreservesVisiblePrivacyNoticeWithoutUpdatingPresenter() {
        let feature = FooterPromotionFeature()
        let promotion = UTIFooterMultiTabPromotionSource(feature: { feature }, isEligible: { true })
        promotion.beginPresentation()
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: nil, multiTabPromotion: promotion)
        privacyKind = .file
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        XCTAssertTrue(promotion.isPresented)
        XCTAssertEqual(sut.currentMessages.map(\.id), [.attachmentPrivacy])
        let messages = sut.currentMessages
        let appliedCount = presenter.appliedStacks.count
        let snapshotReadCount = limitsProvider.readCount

        feature.isPromotionAvailable = false
        sut.refreshMultiTabPromotion()

        XCTAssertFalse(promotion.isPresented)
        XCTAssertEqual(sut.currentMessages, messages)
        XCTAssertEqual(presenter.appliedStacks.count, appliedCount)
        XCTAssertEqual(presenter.pendingClearCount, 0)
        XCTAssertEqual(limitsProvider.readCount, snapshotReadCount)
        XCTAssertTrue(privacyDisplayStore.hasShown)
    }

    func testHidingPromotionPreservesVisibleUsageWarningWithoutReadingNewLimitsOrUpdatingPresenter() {
        let feature = FooterPromotionFeature()
        let promotion = UTIFooterMultiTabPromotionSource(feature: { feature }, isEligible: { true })
        promotion.beginPresentation()
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: nil, multiTabPromotion: promotion)
        limitsProvider.limits = weeklyUsage(75)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        XCTAssertTrue(promotion.isPresented)
        XCTAssertEqual(sut.currentMessages.map(\.id), [.usageWarning])
        let messages = sut.currentMessages
        let appliedCount = presenter.appliedStacks.count
        let snapshotReadCount = limitsProvider.readCount

        feature.isPromotionAvailable = false
        limitsProvider.limits = .noData
        sut.refreshMultiTabPromotion()

        XCTAssertFalse(promotion.isPresented)
        XCTAssertEqual(sut.currentMessages, messages)
        XCTAssertEqual(presenter.appliedStacks.count, appliedCount)
        XCTAssertEqual(presenter.pendingClearCount, 0)
        XCTAssertEqual(limitsProvider.readCount, snapshotReadCount)
    }

    func testPrivacyCannotBeDismissedAndDoesNotSpendUsageWarningDismissal() {
        limitsProvider.limits = weeklyUsage(75)
        privacyKind = .file
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        sut.dismiss(.attachmentPrivacy)
        sut.refresh()
        XCTAssertEqual(sut.currentMessages.map(\.id), [.attachmentPrivacy])
        XCTAssertNil(dismissalStore.dismissal(for: .weekly))
        XCTAssertTrue(privacyDisplayStore.hasShown)
        XCTAssertEqual(privacyEvents, [.shown])
        XCTAssertTrue(measurementFiring.events.isEmpty)
        privacyKind = nil
        sut.refresh()
        XCTAssertEqual(sut.currentMessages.map(\.id), [.usageWarning])
    }

    func testPrivacyShownOncePerAppearanceAndLinkUsesCurrentAttachmentKind() {
        privacyKind = .image
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        sut.footerVisibilityChanged(isVisible: true)
        privacyKind = .file
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        sut.recordLinkTapped()
        XCTAssertEqual(privacyEvents, [.shown, .learnMoreTapped])
        XCTAssertEqual(privacyEventKinds, [.image, .file])

        sut.footerVisibilityChanged(isVisible: false)
        sut.footerVisibilityChanged(isVisible: true)
        XCTAssertEqual(privacyEvents, [.shown, .learnMoreTapped])
        XCTAssertTrue(privacyDisplayStore.hasShown)
        sut.resetForPoseChange()
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        XCTAssertTrue(sut.currentMessages.isEmpty)
        XCTAssertEqual(privacyEvents, [.shown, .learnMoreTapped])
    }

    func testRemovingAndReattachingShowsOnce() {
        privacyKind = .image
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        privacyKind = nil
        sut.refresh()
        privacyKind = .file
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        XCTAssertTrue(sut.currentMessages.isEmpty)
        XCTAssertTrue(privacyDisplayStore.hasShown)
        XCTAssertEqual(privacyEvents, [.shown])
        XCTAssertEqual(privacyEventKinds, [.image])
    }

    func testTermsLinkDoesNotFireAttachmentPrivacyPixel() {
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        privacyKind = .image
        sut.refresh()
        sut.footerVisibilityChanged(visible: [.termsConsent, .attachmentPrivacy])
        XCTAssertEqual(privacyEvents, [.shown])
        sut.recordLinkTapped(.termsConsent)
        XCTAssertEqual(privacyEvents, [.shown])
        sut.recordLinkTapped(.attachmentPrivacy)
        XCTAssertEqual(privacyEvents, [.shown, .learnMoreTapped])
    }

    func testPrivacyFlagOffDoesNotResolveOrReport() {
        privacyKind = .image
        privacyEnabled = false
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        sut.recordLinkTapped()
        XCTAssertNil(sut.currentMessage)
        XCTAssertTrue(privacyEvents.isEmpty)
    }

    func testPrivacyWaitsForVisibilityBeforeReporting() {
        privacyKind = .image
        sut.refresh()
        XCTAssertTrue(privacyEvents.isEmpty)
        sut.footerVisibilityChanged(isVisible: true)
        XCTAssertEqual(privacyEvents, [.shown])
    }

    func testShareThatLeavesZeroProviderVisibilityShowsItsWarningBesideTheUploadNotice() {
        privacyKind = .image
        sut.refresh()
        let notice = CreateImageModelSwitchNotice(previousModel: model(shortName: "Llama", provider: .oss),
                                                  newModel: model(shortName: "5.6 Luna", provider: .openAI),
                                                  reason: .sharedFiles)
        XCTAssertTrue(notice.leavesExtraPrivacyProtections)

        sut.showModelSwitchNotice(notice)

        XCTAssertEqual(sut.currentMessages.map(\.id), [.attachmentPrivacy, .modelSwitch])
    }

    func testZeroProviderVisibilityWarningShowsEvenBesideTwoOtherRequiredCards() {
        let message = UTIFooterMessageMapper().attachmentPrivacyMessage()
        let items = [
            UTIFooterItem(id: .modelSwitch, message: message, type: .required(blocksSend: false)),
            UTIFooterItem(id: .attachmentPrivacy, message: message),
            UTIFooterItem(id: .termsConsent, message: message),
            UTIFooterItem(id: .highUsage, message: message)
        ]

        XCTAssertEqual(UTIFooterItem.visible(from: items, isEditing: false).map(\.id), [.termsConsent, .attachmentPrivacy, .modelSwitch])
    }

    func testShareMovingBetweenZeroProviderVisibilityModelsNeedsNoWarning() {
        let notice = CreateImageModelSwitchNotice(previousModel: model(shortName: "Llama", provider: .oss),
                                                  newModel: model(shortName: "Qwen", provider: .oss),
                                                  reason: .sharedFiles)

        XCTAssertFalse(notice.leavesExtraPrivacyProtections)
        XCTAssertNil(UTIFooterMessageMapper().message(for: notice).subtitle)
    }

    func testShareThatKeepsZeroProviderVisibilityStillWaitsBehindTheUploadNotice() {
        privacyKind = .image
        sut.refresh()
        let notice = modelSwitchNotice(reason: .sharedFiles)
        XCTAssertFalse(notice.leavesExtraPrivacyProtections)

        sut.showModelSwitchNotice(notice)

        XCTAssertEqual(sut.currentMessages.map(\.id), [.attachmentPrivacy])
    }

    func testPrivacyHidesModelSwitchWithoutDismissingItOrRepeatingImpression() {
        privacyKind = .image
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        sut.showModelSwitchNotice(modelSwitchNotice())
        sut.footerVisibilityChanged(isVisible: true)
        XCTAssertEqual(sut.currentMessages.map(\.id), [.attachmentPrivacy])
        sut.dismiss(.modelSwitch)
        XCTAssertTrue(createImagePixelFiring.isEmpty)
        privacyKind = nil
        sut.refresh()
        XCTAssertEqual(sut.currentMessages.map(\.id), [.modelSwitch])
        XCTAssertEqual(privacyEvents, [.shown])
        XCTAssertTrue(privacyDisplayStore.hasShown)
    }

    func testSwitchingToSuggestedModelRetiresHiddenWarningWithoutDismissal() {
        limitsProvider.limits = weeklyUsage(75)
        privacyKind = .image
        selectedModel = (id: "claude-opus-4-8", shortName: "Opus 4.8")
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)

        sut.userSwitchedModel(from: "gpt-5.4", to: "gpt-5.4-mini")
        privacyKind = nil
        sut.refresh()

        XCTAssertEqual(sut.currentMessages.map(\.id), [.highUsage])
        XCTAssertNotNil(dismissalStore.actedSnapshot())
        XCTAssertNil(dismissalStore.dismissal(for: .weekly))
        XCTAssertTrue(measurementFiring.events.isEmpty)
    }

    func testHiddenMessagesCannotBeDismissedOrActedOn() {
        limitsProvider.limits = weeklyUsage(75)
        privacyKind = .image
        selectedModel = (id: "claude-opus-4-8", shortName: "Opus 4.8")
        sut.refresh()
        sut.showModelSwitchNotice(modelSwitchNotice())
        sut.footerVisibilityChanged(isVisible: true)
        var actions: [DuckAiUsageAction] = []
        viewModel.onAction = { actions.append($0) }

        sut.dismiss(.usageWarning)
        sut.dismiss(.highUsage)
        sut.performPrimaryAction(.usageWarning)
        XCTAssertTrue(actions.isEmpty)
        XCTAssertTrue(measurementFiring.events.isEmpty)

        sut.recordPromptSubmitted()
        privacyKind = nil
        sut.refresh()
        XCTAssertEqual(sut.currentMessages.map(\.id), [.usageWarning])
    }

    func testEditPromptHidesRequiredAndOrdinaryMessagesAndReevaluatesOnExit() {
        limitsProvider.limits = weeklyReached()
        privacyKind = .image
        sut.refresh()
        sut.showModelSwitchNotice(modelSwitchNotice())
        XCTAssertEqual(sut.currentMessages.map(\.id), [.outOfUsage])
        sut.setEditing(true)
        XCTAssertTrue(sut.currentMessages.isEmpty)
        privacyKind = nil
        sut.clearModelSwitchNotice()
        sut.refresh()
        sut.setEditing(false)
        XCTAssertEqual(sut.currentMessages.map(\.id), [.outOfUsage])
        XCTAssertFalse(privacyDisplayStore.hasShown)
    }

    func testBlockedSubmissionPreventsDisclosureWithoutCountingIt() {
        limitsProvider.limits = weeklyReached()
        privacyKind = .image
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        sut.dismiss(.attachmentPrivacy)
        sut.dismiss(.outOfUsage)
        sut.refresh()
        XCTAssertEqual(sut.currentMessages.map(\.id), [.outOfUsage])
        XCTAssertFalse(privacyDisplayStore.hasShown)
        XCTAssertTrue(privacyEvents.isEmpty)
        XCTAssertTrue(viewModel.warning?.blocksInput == true)
        limitsProvider.limits = .noData
        sut.refresh()
        XCTAssertEqual(sut.currentMessages.map(\.id), [.attachmentPrivacy])
        sut.footerVisibilityChanged(isVisible: true)
        XCTAssertTrue(privacyDisplayStore.hasShown)
    }

    func testUnseenResolvedMessageCannotBeDismissed() {
        privacyKind = .image
        sut.refresh()
        sut.dismiss(.attachmentPrivacy)
        XCTAssertFalse(privacyDisplayStore.hasShown)
        XCTAssertEqual(sut.currentMessages.map(\.id), [.attachmentPrivacy])
    }

    func testPrivacySuppressionAndPoseChangeDoNotCountUnseenCards() {
        privacyKind = .image
        sut.refresh()
        sut.setSuppressed(true)
        XCTAssertNil(sut.currentMessage)
        sut.setSuppressed(false)
        XCTAssertEqual(sut.currentMessage, UTIFooterMessageMapper().attachmentPrivacyMessage())
        sut.resetForPoseChange()
        sut.refresh()
        XCTAssertEqual(sut.currentMessage, UTIFooterMessageMapper().attachmentPrivacyMessage())
        XCTAssertFalse(privacyDisplayStore.hasShown)
    }

    func testPrivacySubmissionAndAttachmentRemovalClearDisplayWithoutIncrementing() {
        privacyKind = .image
        sut.refresh()
        sut.recordPromptSubmitted()
        XCTAssertFalse(privacyDisplayStore.hasShown)
        privacyKind = nil
        sut.refresh()
        XCTAssertNil(sut.currentMessage)
        privacyKind = .file
        sut.refresh()
        XCTAssertEqual(sut.currentMessage, UTIFooterMessageMapper().attachmentPrivacyMessage())
    }

    func testTemporaryOcclusionPreservesDisplayButPoseChangeEndsIt() {
        privacyKind = .image
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        sut.footerVisibilityChanged(isVisible: false)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        XCTAssertEqual(sut.currentMessages.map(\.id), [.attachmentPrivacy])
        XCTAssertEqual(privacyEvents, [.shown])
        sut.resetForPoseChange()
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        XCTAssertTrue(sut.currentMessages.isEmpty)
        XCTAssertEqual(privacyEvents, [.shown])
    }

    func testDisplaySurvivesRefreshAndLinkThenStopsAfterRemoval() {
        privacyKind = .image
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        XCTAssertTrue(privacyDisplayStore.hasShown)
        sut.footerVisibilityChanged(isVisible: false)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        sut.recordLinkTapped()
        XCTAssertEqual(sut.currentMessages.map(\.id), [.attachmentPrivacy])
        XCTAssertEqual(privacyEvents, [.shown, .learnMoreTapped])
        privacyKind = nil
        sut.refresh()
        privacyKind = .file
        sut.refresh()
        XCTAssertTrue(sut.currentMessages.isEmpty)
        XCTAssertTrue(privacyDisplayStore.hasShown)
    }

    func testDisplayDoesNotReturnAfterPoseReset() {
        privacyKind = .image
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        sut.resetForPoseChange()
        sut.refresh()
        XCTAssertTrue(sut.currentMessages.isEmpty)
        XCTAssertEqual(privacyEvents, [.shown])
    }

    func testTermsStackFirstAndAcceptOnSubmit() {
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        privacyKind = .image
        sut.refresh()
        XCTAssertEqual(sut.currentMessages.map(\.id), [.termsConsent, .attachmentPrivacy])
        XCTAssertTrue(sut.currentMessages.allSatisfy { !$0.message.isDismissible })
        sut.footerVisibilityChanged(isVisible: true)
        sut.dismiss(.termsConsent)
        sut.dismiss(.attachmentPrivacy)
        XCTAssertEqual(sut.currentMessages.count, 2)
        XCTAssertTrue(privacyDisplayStore.hasShown)
        sut.acceptTermsIfDisclaimerShown()
        privacyKind = nil
        sut.recordPromptSubmitted()
        XCTAssertTrue(sut.currentMessages.isEmpty)
        XCTAssertTrue(termsStore.hasAccepted)
    }

    func testTermsAloneAfterPrivacyShownAndHiddenWhileEditing() {
        privacyDisplayStore.hasShown = true
        privacyKind = .image
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        sut.refresh()
        XCTAssertEqual(sut.currentMessages.map(\.id), [.termsConsent])
        sut.setEditing(true)
        XCTAssertTrue(sut.currentMessages.isEmpty)
        termsStore.recordWebReport()
        sut.setEditing(false)
        XCTAssertTrue(sut.currentMessages.isEmpty)
    }

    // MARK: - Refresh

    func test_refresh_presentsAMessageForTheResolvedWarning() {
        limitsProvider.limits = weeklyUsage(50)

        sut.refresh()

        XCTAssertEqual(presenter.appliedMessages.count, 1)
        XCTAssertTrue(presenter.appliedMessages.last??.title.contains("50%") ?? false)
    }

    func test_refresh_presentsNothingWhenThereIsNoWarning() {
        limitsProvider.limits = .noData

        sut.refresh()

        XCTAssertTrue(presenter.appliedMessages.isEmpty)
    }

    func test_refresh_doesNotReapplyAnUnchangedMessage() {
        limitsProvider.limits = weeklyUsage(50)

        sut.refresh()
        sut.refresh()

        XCTAssertEqual(presenter.appliedMessages.count, 1)
        XCTAssertEqual(animationCount, 1)
    }

    func test_refresh_animatesEveryVisibleChange() {
        limitsProvider.limits = weeklyUsage(50)
        sut.refresh()

        limitsProvider.limits = weeklyUsage(90)
        sut.refresh()

        XCTAssertEqual(animationCount, 2)
    }

    // MARK: - Input block

    /// The allowance is spent, so the card is the only thing left to act on.
    func test_refresh_reportsTheInputBlockedWhenTheLimitIsReached() {
        limitsProvider.limits = weeklyReachedWithUpsell()

        sut.refresh()

        XCTAssertEqual(reportedBlocks, [true])
    }

    func test_refresh_leavesTheInputLiveWhileTheWarningIsOnlyApproaching() {
        limitsProvider.limits = weeklyUsage(90)

        sut.refresh()

        XCTAssertTrue(reportedBlocks.isEmpty)
    }

    /// A block with no card on screen to explain it would read as the input having broken.
    func test_setSuppressed_liftsTheBlockWithTheCard() {
        limitsProvider.limits = weeklyReachedWithUpsell()
        sut.refresh()

        sut.setSuppressed(true)

        XCTAssertEqual(reportedBlocks, [true, false])
    }

    func test_resetForPoseChange_liftsTheBlock() {
        limitsProvider.limits = weeklyReachedWithUpsell()
        sut.refresh()

        sut.resetForPoseChange()

        XCTAssertEqual(reportedBlocks, [true, false])
    }

    /// The CTA exists to unblock the user, and since #6644 it pushes the hand-off to the live chat
    /// instead of writing an entry — so no snapshot update comes back to lift the block for it.
    func test_performPrimaryAction_liftsTheBlockWhenTheHandOffIsTaken() {
        limitsProvider.limits = dailyReachedWithWeeklyHandOff()
        sut.refresh()
        XCTAssertEqual(reportedBlocks, [true])

        sut.footerVisibilityChanged(isVisible: true)
        sut.performPrimaryAction()

        XCTAssertEqual(reportedBlocks, [true, false])
    }

    // MARK: - Dismissal

    func test_dismissCurrent_hidesTheFooter() {
        limitsProvider.limits = weeklyUsage(50)
        sut.refresh()

        sut.footerVisibilityChanged(isVisible: true)
        sut.dismissCurrent()

        XCTAssertEqual(presenter.appliedMessages.last, .some(nil))
    }

    func test_dismissCurrent_keepsTheSameWarningHiddenOnTheNextRefresh() {
        limitsProvider.limits = weeklyUsage(50)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        sut.dismissCurrent()

        sut.refresh()

        XCTAssertEqual(presenter.appliedMessages.last, .some(nil))
    }

    /// The dismissal is recorded against a rung of the redisplay ladder, so crossing the next one
    /// brings the card back.
    func test_dismissCurrent_doesNotHideTheNextThreshold() {
        limitsProvider.limits = weeklyUsage(50)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        sut.dismissCurrent()

        limitsProvider.limits = weeklyUsage(90)
        sut.refresh()

        XCTAssertTrue(presenter.appliedMessages.last??.title.contains("90%") ?? false)
    }

    /// A dismissed approaching message must not take the reached one with it.
    func test_dismissCurrent_doesNotHideADifferentNotice() {
        limitsProvider.limits = weeklyUsage(50)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        sut.dismissCurrent()

        limitsProvider.limits = weeklyReached()
        sut.refresh()

        XCTAssertTrue(presenter.appliedMessages.last??.title.contains("Weekly usage limit reached") ?? false)
    }

    // MARK: - Model switch

    /// Picking the model the message offered from the bar's picker settles it as the CTA would.
    func test_userSwitchedModel_hidesTheFooterWhenTheModelIsTheOneOffered() {
        limitsProvider.limits = weeklyUsage(75)
        sut.refresh()

        sut.footerVisibilityChanged(isVisible: true)
        sut.userSwitchedModel(from: "gpt-5.4", to: "gpt-5.4-mini")

        XCTAssertEqual(presenter.appliedMessages.last, .some(nil))
    }

    func test_userSwitchedModel_keepsTheMessageHiddenUntilWebPublishesAgain() {
        limitsProvider.limits = weeklyUsage(75)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        sut.userSwitchedModel(from: "gpt-5.4", to: "gpt-5.4-mini")

        sut.refresh()
        XCTAssertEqual(presenter.appliedMessages.last, .some(nil))

        limitsProvider.limits = weeklyUsage(80)
        sut.refresh()
        XCTAssertTrue(presenter.appliedMessages.last??.title.contains("80%") ?? false)
    }

    /// A heavier or sideways switch has not dealt with the message.
    func test_userSwitchedModel_leavesTheFooterUpWhenTheModelIsNotOneOffered() {
        limitsProvider.limits = weeklyUsage(75)
        sut.refresh()

        sut.userSwitchedModel(from: "gpt-5.4", to: "claude-opus")

        XCTAssertEqual(presenter.appliedMessages.count, 1)
        XCTAssertNotNil(presenter.appliedMessages.last ?? nil)
    }

    func test_userSwitchedModel_leavesAMessageThatAskedForNoSwitchUp() {
        limitsProvider.limits = weeklyReachedWithUpsell()
        sut.refresh()

        sut.userSwitchedModel(from: "gpt-5.4", to: "gpt-5.4-mini")

        XCTAssertEqual(presenter.appliedMessages.count, 1)
        XCTAssertNotNil(presenter.appliedMessages.last ?? nil)
    }

    // MARK: - Suppression

    func test_setSuppressed_hidesTheFooterWithoutForgettingTheWarning() {
        limitsProvider.limits = weeklyUsage(50)
        sut.refresh()

        sut.setSuppressed(true)

        XCTAssertEqual(presenter.appliedMessages.last, .some(nil))
    }

    func test_setSuppressed_restoresTheWarningWithoutReadingTheSnapshotAgain() {
        limitsProvider.limits = weeklyUsage(50)
        sut.refresh()
        sut.setSuppressed(true)
        limitsProvider.readCount = 0

        sut.setSuppressed(false)

        XCTAssertEqual(limitsProvider.readCount, 0)
        XCTAssertTrue(presenter.appliedMessages.last??.title.contains("50%") ?? false)
    }

    func test_refresh_presentsNothingWhileSuppressed() {
        sut.setSuppressed(true)
        limitsProvider.limits = weeklyUsage(50)

        sut.refresh()

        XCTAssertTrue(presenter.appliedMessages.allSatisfy { $0 == nil })
    }

    // MARK: - Pose changes

    func test_resetForPoseChange_neverAppliesOrAnimatesAMessage() {
        limitsProvider.limits = weeklyUsage(50)
        sut.refresh()

        sut.resetForPoseChange()

        XCTAssertEqual(presenter.appliedMessages.count, 1)
        XCTAssertEqual(animationCount, 1)
    }

    func test_resetForPoseChange_dropsTheViewsPendingMessage() {
        limitsProvider.limits = weeklyUsage(50)
        sut.refresh()

        sut.resetForPoseChange()

        XCTAssertEqual(presenter.pendingClearCount, 1)
    }

    func test_refresh_afterAPoseResetWithTheWarningGone_hasNothingLeftToResurrect() {
        limitsProvider.limits = weeklyUsage(50)
        sut.refresh()
        sut.resetForPoseChange()

        limitsProvider.limits = .noData
        sut.refresh()

        // No second apply is needed precisely because the reset already dropped the view's pending copy.
        XCTAssertEqual(presenter.appliedMessages.count, 1)
        XCTAssertEqual(presenter.pendingClearCount, 1)
        XCTAssertNil(sut.currentMessage)
    }

    /// A pose reset is not a dismissal, so the same message comes back.
    func test_resetForPoseChange_reappliesTheWarningOnTheNextRefresh() {
        limitsProvider.limits = weeklyUsage(50)
        sut.refresh()
        sut.resetForPoseChange()

        sut.refresh()

        XCTAssertEqual(presenter.appliedMessages.count, 2)
        XCTAssertTrue(presenter.appliedMessages.last??.title.contains("50%") ?? false)
    }

    // MARK: - Actions

    func test_performPrimaryAction_forwardsTheResolvedAction() {
        var received: [DuckAiUsageAction] = []
        viewModel.onAction = { received.append($0) }
        limitsProvider.limits = weeklyUsage(50)
        sut.refresh()

        sut.footerVisibilityChanged(isVisible: true)
        sut.performPrimaryAction()

        XCTAssertEqual(received, [.switchToModel(DuckAiModelSuggestion(modelId: "gpt-5.4-mini", modelShortName: "5.4 mini"))])
    }

    /// Acting on the message retires it, exactly as the close button would.
    func test_performPrimaryAction_hidesTheMessageWhenItSwitchesModel() {
        limitsProvider.limits = weeklyUsage(50)
        sut.refresh()

        sut.footerVisibilityChanged(isVisible: true)
        sut.performPrimaryAction()

        XCTAssertEqual(presenter.appliedMessages.last, .some(nil))
    }

    func test_performPrimaryAction_keepsTheMessageHiddenOnTheNextRefresh() {
        limitsProvider.limits = weeklyUsage(50)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        sut.performPrimaryAction()

        sut.refresh()

        XCTAssertEqual(presenter.appliedMessages.last, .some(nil))
    }

    /// Recorded against a rung like a close, not a blanket kill, so the next one still shows.
    /// Acting is keyed to the snapshot, not the reset period: a republished snapshot is web's answer
    /// to what the user just did, so the message it carries is shown.
    func test_performPrimaryAction_showsTheMessageAgainWhenWebRepublishes() {
        limitsProvider.limits = weeklyUsage(50)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        sut.performPrimaryAction()
        XCTAssertEqual(presenter.appliedMessages.last, .some(nil))

        limitsProvider.limits = weeklyUsage(90)
        sut.refresh()

        XCTAssertTrue(presenter.appliedMessages.last??.title.contains("90%") ?? false)
    }

    /// Web republishing the same message under a new payload right after the switch must not read as
    /// the button having done nothing.
    func test_performPrimaryAction_keepsAnIdenticalRepublishedMessageHidden() {
        limitsProvider.limits = weeklyUsage(50)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        sut.performPrimaryAction()

        limitsProvider.limits = weeklyUsage(50, signature: "snapshot-50-republished")
        sut.refresh()

        XCTAssertEqual(presenter.appliedMessages.last, .some(nil))
    }

    /// The debug menu clears the persisted record; the controller's own copy must not outlive it.
    func test_performPrimaryAction_showsTheMessageAgainOnceTheActedRecordIsCleared() {
        limitsProvider.limits = weeklyUsage(50)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        sut.performPrimaryAction()
        XCTAssertEqual(presenter.appliedMessages.last, .some(nil))

        dismissalStore.setActedSnapshot(nil)
        sut.refresh()

        XCTAssertTrue(presenter.appliedMessages.last??.title.contains("50%") ?? false)
    }

    /// The upsell is not a switch: the user is still blocked, so the message stays up.
    func test_performPrimaryAction_keepsTheMessageWhenTheActionIsTheUpsell() {
        limitsProvider.limits = DuckAiUsageSnapshot(
            notice: DuckAiUsageNotice(id: .freeReached,
                                      window: .daily,
                                      percentUsed: 100,
                                      resetsAt: now.addingTimeInterval(172_800),
                                      reached: true,
                                      dismissible: false),
            cta: DuckAiUsageCta(id: .subscribe),
            signature: "snapshot-free-reached"
        )
        sut.refresh()

        sut.footerVisibilityChanged(isVisible: true)
        sut.performPrimaryAction()

        XCTAssertEqual(presenter.appliedMessages.last??.primaryAction?.title, "Subscribe")
    }

    func test_performPrimaryAction_doesNothingWithoutAMessage() {
        var received: [DuckAiUsageAction] = []
        viewModel.onAction = { received.append($0) }

        sut.footerVisibilityChanged(isVisible: true)
        sut.performPrimaryAction()

        XCTAssertTrue(received.isEmpty)
    }

    // MARK: - High-usage model notice

    func test_refresh_presentsTheHighUsageNoticeWhenThereIsNoWarning() {
        selectedModel = (id: "claude-opus-4-8", shortName: "Opus 4.8")
        limitsProvider.limits = .noData

        sut.refresh()

        XCTAssertTrue(presenter.appliedMessages.last??.title.contains("Opus 4.8") ?? false)
    }

    func test_refresh_prefersTheUsageWarningOverTheNotice() {
        selectedModel = (id: "claude-opus-4-8", shortName: "Opus 4.8")
        limitsProvider.limits = weeklyUsage(50)

        sut.refresh()

        XCTAssertTrue(presenter.appliedMessages.last??.title.contains("50%") ?? false)
    }

    // MARK: - Create Image model switch notice

    func test_showModelSwitchNotice_presentsTheNotice() {
        sut.showModelSwitchNotice(modelSwitchNotice())

        XCTAssertEqual(presenter.appliedMessages.last??.icon, .modelSwitch)
        XCTAssertEqual(presenter.appliedMessages.last??.title, "Now using 5.6 Luna")
    }

    func test_showModelSwitchNotice_replacesUsageWarning() {
        limitsProvider.limits = weeklyUsage(50)
        sut.refresh()

        sut.showModelSwitchNotice(modelSwitchNotice())

        XCTAssertEqual(presenter.appliedMessages.last??.icon, .modelSwitch)
    }

    func test_clearModelSwitchNotice_handsTheSlotBackToTheUsageWarning() {
        limitsProvider.limits = weeklyUsage(50)
        sut.refresh()
        sut.showModelSwitchNotice(modelSwitchNotice())

        sut.clearModelSwitchNotice()

        XCTAssertTrue(presenter.appliedMessages.last??.title.contains("50%") ?? false)
    }

    func test_refresh_presentsNothingForAModelThatIsNotHighUsage() {
        selectedModel = (id: "gpt-5.4-mini", shortName: "5.4 mini")
        limitsProvider.limits = .noData

        sut.refresh()

        XCTAssertTrue(presenter.appliedMessages.isEmpty)
    }

    /// Re-read per refresh, so switching onto a high-usage model mid-session surfaces the notice.
    func test_refresh_picksUpAModelChange() {
        limitsProvider.limits = .noData
        sut.refresh()

        selectedModel = (id: "claude-opus-4-8", shortName: "Opus 4.8")
        sut.refresh()

        XCTAssertTrue(presenter.appliedMessages.last??.title.contains("Opus 4.8") ?? false)
    }

    func test_dismissCurrent_keepsTheNoticeHiddenOnTheNextRefresh() {
        selectedModel = (id: "claude-opus-4-8", shortName: "Opus 4.8")
        limitsProvider.limits = .noData
        sut.refresh()

        sut.footerVisibilityChanged(isVisible: true)
        sut.dismissCurrent()
        sut.refresh()

        XCTAssertEqual(presenter.appliedMessages.last, .some(nil))
    }

    func test_clearModelSwitchNotice_hidesTheFooterWhenThereIsNoWarningBehindIt() {
        sut.showModelSwitchNotice(modelSwitchNotice())

        sut.clearModelSwitchNotice()

        XCTAssertEqual(presenter.appliedMessages.last, .some(nil))
    }

    /// Called on every tools refresh, so it has to be free when there is nothing to clear.
    func test_clearModelSwitchNotice_doesNothingWhenNoNoticeIsStored() {
        limitsProvider.limits = weeklyUsage(50)
        sut.refresh()

        sut.clearModelSwitchNotice()

        XCTAssertEqual(presenter.appliedMessages.count, 1)
        XCTAssertEqual(animationCount, 1)
    }

    /// The usage-warning dismissal is persisted. Routing the notice's close button into it would
    /// silently retire a limit warning the user never saw.
    func test_dismissCurrent_whileTheNoticeIsVisible_doesNotDismissTheUsageWarning() {
        limitsProvider.limits = weeklyUsage(50)
        sut.refresh()
        sut.showModelSwitchNotice(modelSwitchNotice())

        sut.footerVisibilityChanged(isVisible: true)
        sut.dismissCurrent()

        XCTAssertNil(sut.currentMessage)
        limitsProvider.limits = .noData
        sut.refresh()
        limitsProvider.limits = weeklyUsage(50)
        sut.refresh()
        XCTAssertTrue(sut.currentMessage?.title.contains("50%") == true)
    }

    func test_dismissCurrent_whileTheNoticeIsVisible_dropsTheNoticeForGood() {
        sut.showModelSwitchNotice(modelSwitchNotice())
        sut.footerVisibilityChanged(isVisible: true)
        sut.dismissCurrent()

        sut.refresh()

        XCTAssertEqual(presenter.appliedMessages.last, .some(nil))
    }

    /// The two dismissals are separate records: closing the warning must not also spend the notice's.
    func test_dismissCurrent_dismissesTheWarningWithoutSpendingTheNoticesDismissal() {
        selectedModel = (id: "claude-opus-4-8", shortName: "Opus 4.8")
        limitsProvider.limits = weeklyUsage(50)
        sut.refresh()

        sut.footerVisibilityChanged(isVisible: true)
        sut.dismissCurrent()
        sut.refresh()

        XCTAssertNil(sut.currentMessage)
        selectedModel = (nil, nil)
        sut.refresh()
        selectedModel = (id: "claude-opus-4-8", shortName: "Opus 4.8")
        sut.refresh()
        XCTAssertTrue(sut.currentMessage?.title.contains("Opus 4.8") == true)
    }

    // MARK: - Measurement

    /// The card is resolved while the input is still collapsed and revealed inside the expand
    /// animation, so resolving a message is not yet an appearance.
    func test_refresh_reportsNoImpressionUntilTheCardIsOnScreen() {
        limitsProvider.limits = weeklyUsage(75)

        sut.refresh()

        XCTAssertTrue(measurementFiring.events.isEmpty)
    }

    func test_footerVisibilityChanged_reportsAnImpressionForTheVisibleMessage() {
        limitsProvider.limits = weeklyUsage(75)
        sut.refresh()

        sut.footerVisibilityChanged(isVisible: true)

        XCTAssertEqual(measurementFiring.events, [.shown(approachingExposure(percentBucket: 75))])
    }

    func test_footerVisibilityChanged_reportsTheNoticesModelWhenTheNoticeIsVisible() {
        selectedModel = (id: "claude-opus-4-8", shortName: "Opus 4.8")
        limitsProvider.limits = .noData
        sut.refresh()

        sut.footerVisibilityChanged(isVisible: true)

        XCTAssertEqual(measurementFiring.events,
                       [.shown(DuckAiUsageWarningExposure(kind: .highUsageModelNotice, modelId: "claude-opus-4-8"))])
    }

    func test_dismissCurrent_reportsADismissal() {
        limitsProvider.limits = weeklyUsage(75)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)

        sut.dismissCurrent()

        XCTAssertEqual(measurementFiring.events.last, .dismissed(approachingExposure(percentBucket: 75)))
    }

    /// Acting on the message retires it internally, which is not the user closing it.
    func test_performPrimaryAction_reportsTheCTATapAndNoDismissal() {
        limitsProvider.limits = weeklyUsage(75)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)

        sut.performPrimaryAction()

        XCTAssertEqual(measurementFiring.events,
                       [.shown(approachingExposure(percentBucket: 75)),
                        .switchModelTapped(approachingExposure(percentBucket: 75))])
    }

    func test_performPrimaryAction_reportsTheUpsellCTAWhenTheBlockedStateOffersTheSubscription() {
        limitsProvider.limits = weeklyReachedWithUpsell()
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)

        sut.performPrimaryAction()

        XCTAssertEqual(measurementFiring.events.last,
                       .upsellTapped(DuckAiUsageWarningExposure(kind: .limitReached, window: .weekly)))
    }

    func test_performPrimaryAction_reportsTheWeeklyLimitCTAWhenTheDailyLimitOffersTheHandOff() {
        limitsProvider.limits = dailyReachedWithWeeklyHandOff()
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)

        sut.performPrimaryAction()

        XCTAssertEqual(measurementFiring.events.last,
                       .weeklyLimitTapped(DuckAiUsageWarningExposure(kind: .limitReached, window: .daily)))
    }

    func test_recordPromptSubmitted_reportsAgainstTheWarningTheUserSaw() {
        limitsProvider.limits = weeklyUsage(75)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)

        sut.recordPromptSubmitted()

        XCTAssertEqual(measurementFiring.events.last, .promptSubmitted(approachingExposure(percentBucket: 75)))
    }

    func test_userSwitchedModel_reportsAgainstTheWarningTheUserSaw() {
        limitsProvider.limits = weeklyUsage(75)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)

        sut.userSwitchedModel(from: "gpt-5.4", to: "gpt-5.4-mini")

        XCTAssertEqual(measurementFiring.events.last, .modelSwitched(approachingExposure(percentBucket: 75)))
    }

    /// The pixel is about what the user did, not whether it settled the message.
    func test_userSwitchedModel_reportsASwitchThatLeavesTheMessageUp() {
        limitsProvider.limits = weeklyUsage(75)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)

        sut.userSwitchedModel(from: "gpt-5.4", to: "claude-opus")

        XCTAssertEqual(measurementFiring.events.last, .modelSwitched(approachingExposure(percentBucket: 75)))
    }

    func test_resetForPoseChange_endsTheExposureWithNoFollowThrough() {
        limitsProvider.limits = weeklyUsage(75)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)

        sut.resetForPoseChange()

        XCTAssertEqual(measurementFiring.events.last, .abandoned(approachingExposure(percentBucket: 75)))
    }

    func test_setSuppressed_endsTheExposure() {
        limitsProvider.limits = weeklyUsage(75)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)

        sut.setSuppressed(true)

        XCTAssertEqual(measurementFiring.events.last, .abandoned(approachingExposure(percentBucket: 75)))
    }

    /// The notice carries no action, so the existing CTA guard already filters it out.
    func test_performPrimaryAction_whileTheNoticeIsVisible_doesNothing() {
        var received: [DuckAiUsageAction] = []
        viewModel.onAction = { received.append($0) }
        limitsProvider.limits = weeklyUsage(50)
        sut.refresh()
        sut.showModelSwitchNotice(modelSwitchNotice())

        sut.footerVisibilityChanged(isVisible: true)
        sut.performPrimaryAction()

        XCTAssertTrue(received.isEmpty)
    }

    func test_setSuppressed_hidesTheNoticeToo() {
        sut.showModelSwitchNotice(modelSwitchNotice())

        sut.setSuppressed(true)

        XCTAssertEqual(presenter.appliedMessages.last, .some(nil))
    }

    /// A pose change is not a dismissal — collapsing and expanding must not eat the notice.
    /// The count matters: had the reset dropped the notice, `refresh` would resolve to nil, no-op on
    /// the unchanged comparison, and leave the first apply as `last` — passing for the wrong reason.
    func test_resetForPoseChange_keepsTheNoticeForTheNextRefresh() {
        sut.showModelSwitchNotice(modelSwitchNotice())
        sut.resetForPoseChange()

        sut.refresh()

        XCTAssertEqual(presenter.appliedMessages.count, 2)
        XCTAssertEqual(presenter.appliedMessages.last??.icon, .modelSwitch)
        XCTAssertEqual(sut.currentMessage?.icon, .modelSwitch)
    }

    /// The switch card is not one of the three usage-warning states, so it carries no exposure.
    func test_footerVisibilityChanged_doesNotReportHiddenUsageImpression() {
        limitsProvider.limits = weeklyUsage(75)
        sut.refresh()
        sut.showModelSwitchNotice(modelSwitchNotice())

        sut.footerVisibilityChanged(isVisible: true)

        XCTAssertTrue(measurementFiring.events.isEmpty)
    }

    /// The warning's exposure outlives its card. Closing the switch card must not spend it as a
    /// dismissal the user never made.
    func test_dismissCurrent_whileTheNoticeIsVisible_reportsNoDismissal() {
        limitsProvider.limits = weeklyUsage(75)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        sut.showModelSwitchNotice(modelSwitchNotice())

        sut.footerVisibilityChanged(isVisible: true)
        sut.dismissCurrent()

        XCTAssertEqual(measurementFiring.events, [.shown(approachingExposure(percentBucket: 75))])
    }

    // MARK: - Create Image pixels

    func test_createImagePixels_whenTheUserClosesTheNotice_reportsTheDismissal() {
        sut.showModelSwitchNotice(modelSwitchNotice())

        sut.footerVisibilityChanged(isVisible: true)
        sut.dismissCurrent()

        XCTAssertEqual(createImagePixelFiring.noticeDismissedCount, 1)
    }

    func test_whenSharedFilesMovedTheModel_thenTheNoticeHasNoReasonAndClosingItReportsNothing() {
        sut.showModelSwitchNotice(modelSwitchNotice(reason: .sharedFiles))

        sut.footerVisibilityChanged(isVisible: true)
        XCTAssertEqual(sut.currentMessages.first?.message.title, "Now using 5.6 Luna")
        XCTAssertNil(sut.currentMessages.first?.message.subtitle)
        sut.dismissCurrent()

        XCTAssertTrue(createImagePixelFiring.isEmpty)
    }

    func test_whenSharedFilesMovedOffAZeroProviderVisibilityModel_thenTheNoticeSaysSo() {
        sut.showModelSwitchNotice(CreateImageModelSwitchNotice(previousModel: model(shortName: "Gemma", provider: .oss),
                                                               newModel: model(shortName: "5.6 Luna", provider: .openAI),
                                                               reason: .sharedFiles))

        sut.footerVisibilityChanged(isVisible: true)

        XCTAssertEqual(sut.currentMessages.first?.message.subtitle,
                       "Gemma can't read these files. Zero Provider Visibility won't apply until you switch back.")
    }

    func test_createImagePixels_whenTheNoticeIsClearedAutomatically_reportsNothing() {
        sut.showModelSwitchNotice(modelSwitchNotice())

        sut.clearModelSwitchNotice()

        XCTAssertTrue(createImagePixelFiring.isEmpty)
    }

    func test_createImagePixels_whenThePoseChangesWhileTheNoticeIsStored_reportsNothing() {
        sut.showModelSwitchNotice(modelSwitchNotice())

        sut.resetForPoseChange()

        XCTAssertTrue(createImagePixelFiring.isEmpty)
    }

    func test_createImagePixels_whenTheInputIsSuppressedWhileTheNoticeIsStored_reportsNothing() {
        sut.showModelSwitchNotice(modelSwitchNotice())

        sut.setSuppressed(true)

        XCTAssertTrue(createImagePixelFiring.isEmpty)
    }

    func test_createImagePixels_whenTheUserClosesAUsageWarning_reportsNothing() {
        limitsProvider.limits = weeklyUsage(50)
        sut.refresh()

        sut.footerVisibilityChanged(isVisible: true)
        sut.dismissCurrent()

        XCTAssertTrue(createImagePixelFiring.isEmpty)
    }

    func test_createImagePixels_whenTheNoticeAndThenTheWarningAreClosed_reportsOneDismissal() {
        limitsProvider.limits = weeklyUsage(50)
        sut.refresh()
        sut.showModelSwitchNotice(modelSwitchNotice())

        sut.footerVisibilityChanged(isVisible: true)
        sut.dismissCurrent()
        limitsProvider.limits = .noData
        sut.refresh()
        limitsProvider.limits = weeklyUsage(50)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        sut.dismissCurrent()

        XCTAssertEqual(createImagePixelFiring.noticeDismissedCount, 1)
    }

    func test_createImagePixels_whenThePrimaryActionRunsWhileTheNoticeIsVisible_reportsNothing() {
        sut.showModelSwitchNotice(modelSwitchNotice())

        sut.footerVisibilityChanged(isVisible: true)
        sut.performPrimaryAction()

        XCTAssertTrue(createImagePixelFiring.isEmpty)
    }

    func testUnavailablePurchaseRetainsBothTrialVariantsAndInputBlocking() {
        allowsSubscriptionUpsell = false
        limitsProvider.limits = weeklyReachedWithUpsell()
        for trialEligible in [true, false] {
            isTrialEligible = trialEligible
            sut.refresh()

            XCTAssertNotNil(sut.currentMessage)
            XCTAssertNil(sut.currentMessage?.primaryAction)
            XCTAssertEqual(sut.currentMessage?.title, UserText.utiDuckAIWarningsWeeklyLimitReached)
            XCTAssertNotNil(sut.currentMessage?.subtitle)
            XCTAssertNil(presenter.appliedMessages.last??.primaryAction)
            XCTAssertEqual(reportedBlocks, [true])
        }
    }

    func testPurchaseAvailabilityRefreshRemovesAndRestoresActionWithoutRetiringCard() throws {
        limitsProvider.limits = weeklyReachedWithUpsell()
        for trialEligible in [true, false] {
            isTrialEligible = trialEligible
            allowsSubscriptionUpsell = true
            sut.refresh()
            let original = try XCTUnwrap(sut.currentMessage)
            XCTAssertEqual(original.primaryAction?.title,
                           trialEligible ? UserText.utiDuckAIWarningsTryForFree : UserText.utiDuckAIWarningsSubscribe)

            allowsSubscriptionUpsell = false
            sut.refresh()
            XCTAssertNil(presenter.appliedMessages.last??.primaryAction)
            XCTAssertEqual(sut.currentMessage?.title, original.title)
            XCTAssertEqual(sut.currentMessage?.subtitle, original.subtitle)

            allowsSubscriptionUpsell = true
            sut.refresh()
            XCTAssertEqual(sut.currentMessage, original)
            XCTAssertEqual(presenter.appliedMessages.last ?? nil, original)
            XCTAssertEqual(reportedBlocks, [true])
        }
    }

    func testUnavailablePurchaseCannotExecuteOrMeasureHiddenOrStaleAction() {
        limitsProvider.limits = weeklyReachedWithUpsell()
        var actions: [DuckAiUsageAction] = []
        viewModel.onAction = { actions.append($0) }
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        let eventsBeforeTap = measurementFiring.events

        allowsSubscriptionUpsell = false
        sut.performPrimaryAction()
        sut.refresh()
        sut.performPrimaryAction()

        XCTAssertTrue(actions.isEmpty)
        XCTAssertEqual(measurementFiring.events, eventsBeforeTap)
        XCTAssertNil(sut.currentMessage?.primaryAction)
        XCTAssertEqual(reportedBlocks, [true])
    }

    func testUnavailablePurchasePreservesOtherFooterActions() {
        allowsSubscriptionUpsell = false
        var actions: [DuckAiUsageAction] = []
        viewModel.onAction = { actions.append($0) }
        limitsProvider.limits = weeklyUsage(75)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        XCTAssertNotNil(sut.currentMessage?.primaryAction)
        sut.performPrimaryAction()
        XCTAssertEqual(actions.count, 1)

        limitsProvider.limits = dailyReachedWithWeeklyHandOff()
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        XCTAssertEqual(sut.currentMessage?.primaryAction?.title, UserText.utiDuckAIWarningsStartUsingWeeklyLimit)
        sut.performPrimaryAction()
        XCTAssertEqual(actions.count, 2)
    }

    func testTermsStackAbovePrivacyAndAcceptOnlyAfterReturningToVisibleInput() {
        privacyKind = .image
        sut = makeSUT(viewModel: nil, termsOfServiceStore: termsStore)
        sut.refresh()
        XCTAssertEqual(sut.currentMessages.map(\.id), [.termsConsent, .attachmentPrivacy])
        sut.footerVisibilityChanged(isVisible: true)
        sut.footerVisibilityChanged(isVisible: false)
        sut.acceptTermsIfDisclaimerShown()
        XCTAssertFalse(termsStore.hasAccepted)
        sut.footerVisibilityChanged(isVisible: true)
        XCTAssertTrue(privacyDisplayStore.hasShown)
        sut.acceptTermsIfDisclaimerShown()
        XCTAssertTrue(termsStore.hasAccepted)
        XCTAssertEqual(sut.currentMessages.map(\.id), [.attachmentPrivacy])
    }

    func test_refresh_presentsTheTermsOfServiceUntilTheyAreAccepted() {
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)

        sut.refresh()

        XCTAssertEqual(presenter.appliedMessages.last, UTIFooterMessageMapper().termsOfServiceMessage())
    }

    func test_setTermsOfServiceSendButton_namesTheButtonTheUserWillTap() {
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        sut.refresh()

        sut.setTermsOfServiceSendButton(.create)
        XCTAssertEqual(presenter.appliedMessages.last, UTIFooterMessageMapper().termsOfServiceMessage(sendButton: .create))

        sut.setTermsOfServiceSendButton(.ask)
        XCTAssertEqual(presenter.appliedMessages.last, UTIFooterMessageMapper().termsOfServiceMessage(sendButton: .ask))
    }

    func test_setTermsOfServiceSendButton_keepsTheDisclaimerOnScreenForTheAcceptingTap() {
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)

        sut.setTermsOfServiceSendButton(.create)

        XCTAssertTrue(sut.isTermsOfServiceVisible)
        XCTAssertTrue(sut.acceptTermsIfDisclaimerShown())
    }

    func test_refresh_presentsNothingOnceTheTermsAreAccepted() {
        termsStore.recordWebReport()
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)

        sut.refresh()

        XCTAssertTrue(presenter.appliedMessages.isEmpty)
    }

    /// The disclaimer is its own feature: usage warnings being off must not take it away.
    func test_refresh_presentsTheTermsOfServiceWithoutUsageWarnings() {
        sut = makeSUT(viewModel: nil, termsOfServiceStore: termsStore)

        sut.refresh()

        XCTAssertEqual(presenter.appliedMessages.last, UTIFooterMessageMapper().termsOfServiceMessage())
    }

    func test_refresh_termsOfServiceOutrankAnApproachingWarning() {
        limitsProvider.limits = weeklyUsage(50)
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)

        sut.refresh()

        XCTAssertEqual(presenter.appliedMessages.last, UTIFooterMessageMapper().termsOfServiceMessage())
    }

    func test_showModelSwitchNotice_doesNotReplaceTheTermsOfService() {
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        sut.refresh()

        sut.showModelSwitchNotice(modelSwitchNotice())

        XCTAssertEqual(presenter.appliedMessages.last, UTIFooterMessageMapper().termsOfServiceMessage())
    }

    /// A spent allowance blocks the send that would accept the terms, so its explanation has to show.
    func test_refresh_aSpentAllowanceOutranksTheTermsOfService() {
        limitsProvider.limits = weeklyReachedWithUpsell()
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)

        sut.refresh()

        XCTAssertTrue(presenter.appliedMessages.last??.title.contains("Weekly usage limit reached") ?? false)
    }

    /// A prompt handed over from the SERP waits behind the page's own card, so a native disclaimer would ask twice.
    func testWhenThePageShowsItsOwnTermsCardThenTheDisclaimerStaysHiddenUntilThePageDropsIt() {
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)

        sut.setTermsOfServiceShownOnPage(true)
        XCTAssertEqual(presenter.appliedMessages.last, .some(nil))
        XCTAssertFalse(sut.isTermsOfServiceApplicable)
        XCTAssertFalse(sut.isTermsOfServiceInEffect)

        sut.setTermsOfServiceShownOnPage(false)
        XCTAssertEqual(presenter.appliedMessages.last, UTIFooterMessageMapper().termsOfServiceMessage())
    }

    /// Ask can't accept terms the user never saw here; the prompt reaches the page's card instead.
    func testWhenThePageShowsItsOwnTermsCardThenAskAcceptsNothing() {
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        sut.setTermsOfServiceShownOnPage(true)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)

        XCTAssertFalse(sut.acceptTermsIfDisclaimerShown())
        XCTAssertFalse(termsStore.hasAccepted)
    }

    func test_setSuppressed_hidesTheTermsOfService() {
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        sut.refresh()

        sut.setSuppressed(true)

        XCTAssertEqual(presenter.appliedMessages.last, .some(nil))
    }

    /// A stray close must neither hide the terms nor spend the warning waiting behind them.
    func test_dismissCurrent_leavesTheTermsOfServiceAndTheWarningBehindThem() {
        limitsProvider.limits = weeklyUsage(50)
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        sut.refresh()

        sut.dismissCurrent()
        termsStore.recordWebReport()
        sut.refresh()

        XCTAssertTrue(presenter.appliedMessages.last??.title.contains("50%") ?? false)
    }

    func test_acceptTermsIfDisclaimerShown_acceptsWhenTheDisclaimerIsOnScreen() {
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)

        sut.acceptTermsIfDisclaimerShown()

        XCTAssertTrue(termsStore.hasAccepted)
        XCTAssertEqual(presenter.appliedMessages.last, .some(nil))
    }

    func test_acceptTermsIfDisclaimerShown_revealsTheWarningBehindTheTerms() {
        limitsProvider.limits = weeklyUsage(50)
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)

        sut.acceptTermsIfDisclaimerShown()

        XCTAssertTrue(presenter.appliedMessages.last??.title.contains("50%") ?? false)
    }

    /// Resolved but still waiting for the input to expand: the user hasn't seen it.
    func test_acceptTermsIfDisclaimerShown_acceptsNothingWhileTheCardIsOffScreen() {
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        sut.refresh()

        sut.acceptTermsIfDisclaimerShown()

        XCTAssertFalse(termsStore.hasAccepted)
    }

    /// Search mode hides the disclaimer, so a prompt sent from there leaves the web app its own card.
    func test_acceptTermsIfDisclaimerShown_acceptsNothingWhileSuppressed() {
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        sut.setSuppressed(true)

        sut.acceptTermsIfDisclaimerShown()

        XCTAssertFalse(termsStore.hasAccepted)
    }

    func test_acceptTermsIfDisclaimerShown_acceptsNothingWhenAnotherCardIsShowing() {
        limitsProvider.limits = weeklyReachedWithUpsell()
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)

        sut.acceptTermsIfDisclaimerShown()

        XCTAssertFalse(termsStore.hasAccepted)
    }

    func test_resetForPoseChange_bringsTheTermsOfServiceBackOnTheNextRefresh() {
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        sut.refresh()
        sut.resetForPoseChange()

        sut.refresh()

        XCTAssertEqual(presenter.appliedMessages.count, 2)
        XCTAssertEqual(presenter.appliedMessages.last, UTIFooterMessageMapper().termsOfServiceMessage())
    }

    // MARK: - Terms of Service visibility

    func testWhenTheTermsAreResolvedButNotOnScreenThenTheDisclaimerIsNotReportedShown() {
        var reported: [Bool] = []
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        sut.onTermsOfServiceVisibilityChanged = { reported.append($0) }

        sut.refresh()

        XCTAssertFalse(sut.isTermsOfServiceVisible)
        XCTAssertEqual(reported, [])
    }

    func testWhenTheTermsComeOnScreenThenTheDisclaimerIsReportedShown() {
        var reported: [Bool] = []
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        sut.onTermsOfServiceVisibilityChanged = { reported.append($0) }
        sut.refresh()

        sut.footerVisibilityChanged(isVisible: true)

        XCTAssertTrue(sut.isTermsOfServiceVisible)
        XCTAssertEqual(reported, [true])
    }

    func testWhenTermsAreAcceptedOnSendThenTheDisclaimerIsReportedHidden() {
        var reported: [Bool] = []
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        sut.onTermsOfServiceVisibilityChanged = { reported.append($0) }
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)

        sut.acceptTermsIfDisclaimerShown()

        XCTAssertFalse(sut.isTermsOfServiceVisible)
        XCTAssertEqual(reported, [true, false])
    }

    func testWhenThePoseResetsThenTheDisclaimerIsReportedHidden() {
        var reported: [Bool] = []
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        sut.onTermsOfServiceVisibilityChanged = { reported.append($0) }
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)

        sut.resetForPoseChange()

        XCTAssertFalse(sut.isTermsOfServiceVisible)
        XCTAssertEqual(reported, [true, false])
    }

    func testWhenSearchModeSuppressesTheFooterThenTheDisclaimerIsReportedHidden() {
        var reported: [Bool] = []
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        sut.onTermsOfServiceVisibilityChanged = { reported.append($0) }
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)

        sut.setSuppressed(true)

        XCTAssertFalse(sut.isTermsOfServiceVisible)
        XCTAssertEqual(reported, [true, false])
    }

    func testWhenOnlyAnotherCardIsOnScreenThenTheDisclaimerIsNotReportedShown() {
        var reported: [Bool] = []
        privacyKind = .image
        sut.onTermsOfServiceVisibilityChanged = { reported.append($0) }
        sut.refresh()

        sut.footerVisibilityChanged(isVisible: true)

        XCTAssertFalse(sut.isTermsOfServiceVisible)
        XCTAssertEqual(reported, [])
    }

    func testVisibleMatchesThePreviousRuleForEveryCombinationOfTheEarlierMessages() {
        let earlierIDs: [UTIFooterItem.ID] = [
            .termsConsent,
            .outOfUsage,
            .attachmentPrivacy,
            .modelSwitch,
            .usageWarning,
            .highUsage,
            .defaultModelNudge,
            .multiTabPromotion,
        ]
        let message = UTIFooterMessageMapper().attachmentPrivacyMessage()
        for mask in 0..<(1 << earlierIDs.count) {
            let items = earlierIDs.enumerated()
                .filter { mask & (1 << $0.offset) != 0 }
                .map { UTIFooterItem(id: $0.element, message: message) }
            for isEditing in [false, true] {
                XCTAssertEqual(UTIFooterItem.visible(from: items.reversed(), isEditing: isEditing).map(\.id),
                               previousVisibleIDs(from: items.map(\.id), isEditing: isEditing),
                               "\(items.map(\.id)) editing: \(isEditing)")
            }
        }
    }

    func testPromptTooLongShowsAloneOverTheTermsAndTheTermsReturnWhenItClears() {
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        sut.refresh()
        XCTAssertEqual(sut.currentMessages.map(\.id), [.termsConsent])

        sut.setPromptTooLong(overLimit)
        XCTAssertEqual(sut.currentMessages.map(\.id), [.promptTooLong])
        XCTAssertEqual(presenter.appliedStacks.last?.map(\.id), [.promptTooLong])

        sut.setPromptTooLong(nil)
        XCTAssertEqual(sut.currentMessages.map(\.id), [.termsConsent])
        XCTAssertEqual(presenter.appliedStacks.last?.map(\.id), [.termsConsent])
    }

    func testPromptTooLongHidesTermsAndPrivacyAndBothReturnStackedWithPrivacyStillPresented() {
        privacyKind = .image
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        sut.refresh()
        sut.footerVisibilityChanged(isVisible: true)
        XCTAssertEqual(sut.currentMessages.map(\.id), [.termsConsent, .attachmentPrivacy])

        sut.setPromptTooLong(overLimit)
        sut.footerVisibilityChanged(isVisible: true)
        XCTAssertEqual(sut.currentMessages.map(\.id), [.promptTooLong])

        sut.setPromptTooLong(nil)
        sut.footerVisibilityChanged(isVisible: true)
        XCTAssertEqual(sut.currentMessages.map(\.id), [.termsConsent, .attachmentPrivacy])
        XCTAssertEqual(privacyEvents, [.shown])
    }

    func testOutOfUsageStaysAndThePromptTooLongErrorWaitsBehindIt() {
        limitsProvider.limits = weeklyReached()
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        sut.refresh()

        sut.setPromptTooLong(overLimit)

        XCTAssertEqual(sut.currentMessages.map(\.id), [.outOfUsage])
    }

    func testEditingShowsThePromptTooLongErrorAndNothingOnceItClears() {
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        sut.refresh()
        sut.setEditing(true)
        XCTAssertTrue(sut.currentMessages.isEmpty)

        sut.setPromptTooLong(overLimit)
        XCTAssertEqual(sut.currentMessages.map(\.id), [.promptTooLong])

        sut.setPromptTooLong(nil)
        XCTAssertTrue(sut.currentMessages.isEmpty)
        XCTAssertEqual(presenter.appliedStacks.last?.map(\.id), [])
    }

    func testEditingWithOutOfUsageShowsNothingEvenOverTheLimit() {
        limitsProvider.limits = weeklyReached()
        sut.refresh()
        sut.setEditing(true)

        sut.setPromptTooLong(overLimit)

        XCTAssertTrue(sut.currentMessages.isEmpty)
    }

    func testTemporaryErrorNeverReplacesRequiredButOutranksActionAndInformational() {
        let message = UTIFooterMessageMapper().promptTooLongMessage(count: 2, limit: 1)
        let temporary: (UTIFooterItem) -> UTIFooterItem.MessageType = { $0.id == .promptTooLong ? .error(.temporary) : $0.type }
        func visibleIDs(_ ids: [UTIFooterItem.ID]) -> [UTIFooterItem.ID] {
            UTIFooterItem.visible(from: ids.map { UTIFooterItem(id: $0, message: message) },
                                  isEditing: false, type: temporary).map(\.id)
        }

        XCTAssertEqual(visibleIDs([.promptTooLong, .termsConsent]), [.termsConsent])
        XCTAssertEqual(visibleIDs([.promptTooLong]), [.promptTooLong])
        XCTAssertEqual(visibleIDs([.multiTabPromotion, .modelSwitch, .promptTooLong]), [.promptTooLong])
    }

    func testCountChangeWhileOverTheLimitUpdatesOnlyTheCount() {
        sut.showModelSwitchNotice(modelSwitchNotice())
        sut.footerVisibilityChanged(isVisible: true)
        sut.setPromptTooLong(overLimit)
        let appliedBefore = presenter.appliedStacks.count

        sut.setPromptTooLong(AIChatPromptLength(count: 16_900, limit: 16_000))
        sut.setPromptTooLong(AIChatPromptLength(count: 16_900, limit: 16_000))

        XCTAssertEqual(presenter.appliedStacks.count, appliedBefore + 1)
        XCTAssertEqual(sut.currentMessages.map(\.id), [.promptTooLong])
        XCTAssertEqual(sut.currentMessage?.title, "Please try a shorter message. 16900/16000")
    }

    func testTermsStayInEffectWhileThePromptTooLongErrorHidesThem() {
        var reported: [(isVisible: Bool, isInEffect: Bool)] = []
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        let onScreenPresenter = OnScreenFooterPresenter(controller: sut)
        sut.presenter = onScreenPresenter
        sut.onTermsOfServiceVisibilityChanged = { [unowned self] in reported.append(($0, sut.isTermsOfServiceInEffect)) }
        sut.refresh()

        sut.setPromptTooLong(overLimit)
        XCTAssertEqual(sut.currentMessages.map(\.id), [.promptTooLong])
        XCTAssertTrue(sut.isTermsOfServiceInEffect)

        sut.setPromptTooLong(nil)
        XCTAssertEqual(sut.currentMessages.map(\.id), [.termsConsent])
        XCTAssertEqual(reported.map(\.isVisible), [true, false, true])
        XCTAssertEqual(reported.map(\.isInEffect), [true, true, true])
        XCTAssertFalse(termsStore.hasAccepted)
    }

    func testTermsAcceptedElsewhereWhileHiddenByTheErrorLeaveTermsMode() {
        var reported: [Bool] = []
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        sut.refresh()
        sut.setPromptTooLong(overLimit)
        sut.footerVisibilityChanged(isVisible: true)
        sut.onTermsOfServiceVisibilityChanged = { reported.append($0) }

        termsStore.recordWebReport()
        sut.refresh()

        XCTAssertFalse(sut.isTermsOfServiceInEffect)
        XCTAssertEqual(reported, [false])
    }

    func testTermsAreNotInEffectWhileTheFooterIsOffScreen() {
        sut = makeSUT(viewModel: viewModel, termsOfServiceStore: termsStore)
        sut.refresh()
        sut.setPromptTooLong(overLimit)

        XCTAssertTrue(sut.isTermsOfServiceApplicable)
        XCTAssertFalse(sut.isTermsOfServiceInEffect)
    }

    private var overLimit: AIChatPromptLength {
        AIChatPromptLength(count: 16_800, limit: 16_000)
    }

    private func previousVisibleIDs(from ids: [UTIFooterItem.ID], isEditing: Bool) -> [UTIFooterItem.ID] {
        guard !isEditing else { return [] }
        let ordered = ids.sorted { $0.rawValue < $1.rawValue }
        let required = ordered.filter { [.termsConsent, .outOfUsage, .attachmentPrivacy].contains($0) }
        return required.isEmpty ? Array(ordered.prefix(1)) : Array(required.prefix(2))
    }

    private var termsStore: DuckAiTermsOfServiceStore {
        DuckAiTermsOfServiceStore(keyValueStore: termsUserDefaults)
    }

    // MARK: - Helpers

    private func approachingExposure(percentBucket: Int) -> DuckAiUsageWarningExposure {
        DuckAiUsageWarningExposure(kind: .approaching, window: .weekly, percentBucket: percentBucket)
    }

    private func makeNoticeSource() -> UTIFooterHighUsageNoticeSource {
        UTIFooterHighUsageNoticeSource(dismissalStore: InMemoryDuckAiHighUsageNoticeDismissalStore(),
                                       modelProvider: { [unowned self] in selectedModel })
    }

    private func modelSwitchNotice(previousShortName: String = "Mistral",
                                   newShortName: String = "5.6 Luna",
                                   reason: CreateImageModelSwitchNotice.Reason = .imageCreation) -> CreateImageModelSwitchNotice {
        CreateImageModelSwitchNotice(
            previousModel: model(shortName: previousShortName, provider: .mistral),
            newModel: model(shortName: newShortName, provider: .openAI),
            reason: reason
        )
    }

    private func model(shortName: String, provider: AIChatModel.ModelProvider) -> AIChatModel {
        AIChatModel(id: shortName.lowercased(),
                    name: shortName,
                    shortName: shortName,
                    provider: provider,
                    supportsImageUpload: false,
                    entityHasAccess: true)
    }

    private func makeViewModel() -> DuckAiUsageWarningViewModel {
        DuckAiUsageWarningViewModel(
            snapshotProvider: limitsProvider,
            dismissalStore: dismissalStore,
            modelSuggester: StubCheaperModelSuggester(),
            selectedModelId: { nil },
            isTrialEligible: { [unowned self] in isTrialEligible },
            dateProvider: { [unowned self] in now }
        )
    }

    /// An approaching notice with a cheaper-model CTA — what the footer shows most of the time.
    private func weeklyUsage(_ percent: Int, signature: String? = nil) -> DuckAiUsageSnapshot {
        DuckAiUsageSnapshot(
            notice: DuckAiUsageNotice(id: .approaching,
                                      window: .weekly,
                                      percentUsed: percent,
                                      resetsAt: now.addingTimeInterval(172_800),
                                      reached: false,
                                      dismissible: true),
            cta: DuckAiUsageCta(id: .switchToCheaper,
                                target: .init(modelId: "gpt-5.4-mini", modelIds: ["gpt-5.4-mini"])),
            signature: signature ?? "snapshot-\(percent)"
        )
    }

    /// A blocked state whose only offer is the subscription upsell.
    private func weeklyReachedWithUpsell() -> DuckAiUsageSnapshot {
        DuckAiUsageSnapshot(
            notice: DuckAiUsageNotice(id: .weeklyReached,
                                      window: .weekly,
                                      percentUsed: 100,
                                      resetsAt: now.addingTimeInterval(172_800),
                                      reached: true,
                                      dismissible: false),
            cta: DuckAiUsageCta(id: .subscribe),
            signature: "snapshot-reached-upsell"
        )
    }

    /// The blocked state the screenshot shows: a spent daily allowance whose only offer is the
    /// weekly hand-off.
    private func dailyReachedWithWeeklyHandOff() -> DuckAiUsageSnapshot {
        DuckAiUsageSnapshot(
            notice: DuckAiUsageNotice(id: .dailyReached,
                                      window: .daily,
                                      percentUsed: 100,
                                      resetsAt: now.addingTimeInterval(18_000),
                                      reached: true,
                                      dismissible: false),
            cta: DuckAiUsageCta(id: .bypassWeekly,
                                putEntries: [DuckAiNativeStorageEntry(key: "usageLimits", value: "{}")]),
            signature: "snapshot-daily-reached"
        )
    }

    private func weeklyReached() -> DuckAiUsageSnapshot {
        DuckAiUsageSnapshot(
            notice: DuckAiUsageNotice(id: .weeklyReached,
                                      window: .weekly,
                                      percentUsed: 100,
                                      resetsAt: now.addingTimeInterval(172_800),
                                      reached: true,
                                      dismissible: false),
            cta: nil,
            signature: "snapshot-reached"
        )
    }
}

// MARK: - Test doubles

private final class FooterPromotionFeature: AIChatContextualAttachMoreTabsFeatureProviding {
    var state: AIChatContextualAttachMoreTabsState { .available(maximumTabAttachmentCount: 3) }
    var isPromotionAvailable = true

    func isDrawerPromoAvailable(isCurrentDisplay: Bool) -> Bool { isPromotionAvailable }
    func recordDrawerPromoDisplay() { }
    func dismissDrawerPromo() { isPromotionAvailable = false }
    func recordTabAttachment() { isPromotionAvailable = false }
}

private final class StubUsageLimitsProvider: DuckAiUsageSnapshotProviding {
    var limits: DuckAiUsageSnapshot = .noData
    var readCount = 0

    func currentSnapshot() -> DuckAiUsageSnapshot {
        readCount += 1
        return limits
    }
}

private struct StubCheaperModelSuggester: DuckAiModelSuggesting {
    func resolve(_ cta: DuckAiUsageCta) -> DuckAiModelSuggestionOutcome {
        .suggestion(DuckAiModelSuggestion(modelId: "gpt-5.4-mini", modelShortName: "5.4 mini"))
    }
}

private final class RecordingUsageWarningPixelFiring: DuckAiUsageWarningPixelFiring {
    private(set) var events: [DuckAiUsageWarningMeasurementEvent] = []

    func fire(_ event: DuckAiUsageWarningMeasurementEvent) {
        events.append(event)
    }
}

@MainActor
private final class SpyUTIFooterPresenter: UTIFooterPresenting {
    private(set) var appliedMessages: [UTIFooterMessage?] = []
    private(set) var pendingClearCount = 0

    private(set) var appliedStacks: [[UTIFooterItem]] = []

    func applyFooterMessages(_ messages: [UTIFooterItem]) {
        appliedStacks.append(messages)
        appliedMessages.append(messages.first?.message)
    }

    func clearPendingFooterMessage() {
        pendingClearCount += 1
    }
}

private final class PrivacyDisplayStore: UTIAttachmentPrivacyNoticeDisplayStoring {
    var hasShown = false
    func markShown() { hasShown = true }
    func reset() { hasShown = false }
}

@MainActor
private final class OnScreenFooterPresenter: UTIFooterPresenting {
    private unowned let controller: UTIFooterController

    init(controller: UTIFooterController) {
        self.controller = controller
    }

    func applyFooterMessages(_ messages: [UTIFooterItem]) {
        controller.footerVisibilityChanged(visible: messages.map(\.id))
    }

    func clearPendingFooterMessage() {}
}

@MainActor
private extension UTIFooterController {
    func dismissCurrent() {
        guard let id = currentMessages.first?.id else { return }
        dismiss(id)
    }

    func footerVisibilityChanged(isVisible: Bool) {
        footerVisibilityChanged(visible: isVisible ? currentMessages.map(\.id) : [])
    }

    func performPrimaryAction() {
        guard let id = currentMessages.first?.id else { return }
        performPrimaryAction(id)
    }
}

@MainActor
final class UTIFooterControllerVoiceUnavailableTests: XCTestCase {

    private var scheduledHides: [(delay: TimeInterval, work: DispatchWorkItem)] = []
    private var sut: UTIFooterController!

    override func setUp() {
        super.setUp()
        scheduledHides = []
        sut = UTIFooterController(viewModel: nil,
                                  createImagePixelFiring: MockCreateImagePixelFiring(),
                                  animator: { $0() },
                                  scheduleVoiceUnavailableHide: { [unowned self] in scheduledHides.append(($0, $1)) })
    }

    override func tearDown() {
        sut = nil
        scheduledHides = []
        super.tearDown()
    }

    private var shownIDs: [UTIFooterItem.ID] { sut.currentMessages.map(\.id) }

    func testAShownReasonHidesOnItsOwnAfterFourSeconds() {
        sut.showVoiceUnavailable("Unavailable in chats with files")

        XCTAssertEqual(shownIDs, [.voiceUnavailable])
        XCTAssertEqual(scheduledHides.map(\.delay), [4])

        scheduledHides.last?.work.perform()

        XCTAssertTrue(shownIDs.isEmpty)
    }

    func testAnotherTapWhileShownKeepsItUpForTheFullTimeAgain() {
        sut.showVoiceUnavailable("Unavailable in chats with files")
        sut.showVoiceUnavailable("Unavailable in chats with files")

        XCTAssertEqual(scheduledHides.count, 2)
        XCTAssertTrue(scheduledHides[0].work.isCancelled, "The first hide no longer applies")
        XCTAssertEqual(shownIDs, [.voiceUnavailable])

        scheduledHides[1].work.perform()

        XCTAssertTrue(shownIDs.isEmpty)
    }

    func testHidingEarlyCancelsThePendingHide() {
        sut.showVoiceUnavailable("Unavailable in chats with files")

        sut.syncVoiceUnavailable(nil)

        XCTAssertTrue(shownIDs.isEmpty)
        XCTAssertTrue(scheduledHides[0].work.isCancelled)
    }

    func testATapAfterItHidRestoresIt() {
        sut.showVoiceUnavailable("Unavailable in chats with files")
        scheduledHides[0].work.perform()

        sut.showVoiceUnavailable("Unavailable in chats with files")

        XCTAssertEqual(shownIDs, [.voiceUnavailable])
    }

    func testSharedFilesNotAttachedShowsAsATemporaryErrorAndHidesOnItsOwn() {
        sut.showSharedFilesNotAttached()

        XCTAssertEqual(shownIDs, [.sharedFilesNotAttached])
        XCTAssertEqual(sut.currentMessages.first?.message.title, "Couldn’t attach files")
        XCTAssertEqual(scheduledHides.map(\.delay), [4])

        scheduledHides.last?.work.perform()

        XCTAssertTrue(shownIDs.isEmpty)
    }

    func testSharedFilesMessageStartsItsTimeOnlyOnceItShows() {
        sut.showVoiceUnavailable("Unavailable in chats with files")
        sut.showSharedFilesNotAttached()

        XCTAssertEqual(shownIDs, [.voiceUnavailable])
        XCTAssertEqual(scheduledHides.count, 1, "Only voice's reason is on screen and counting down")

        scheduledHides[0].work.perform()

        XCTAssertEqual(shownIDs, [.sharedFilesNotAttached])
        XCTAssertEqual(scheduledHides.map(\.delay), [4, 4])

        scheduledHides[1].work.perform()

        XCTAssertTrue(shownIDs.isEmpty)
    }

    func testClearingVoiceLeavesTheSharedFilesMessage() {
        sut.showSharedFilesNotAttached()

        sut.syncVoiceUnavailable(nil)

        XCTAssertEqual(shownIDs, [.sharedFilesNotAttached])
    }
}

@MainActor
final class UTIFooterControllerLongPressAttachmentFailureTests: XCTestCase {

    private var scheduledHides: [(delay: TimeInterval, work: DispatchWorkItem)] = []
    private var termsUserDefaults: UserDefaults!
    private var termsSuiteName: String { String(describing: self) + ".terms" }
    private var sut: UTIFooterController!

    override func setUp() {
        super.setUp()
        scheduledHides = []
        termsUserDefaults = UserDefaults(suiteName: termsSuiteName)
        termsUserDefaults.removePersistentDomain(forName: termsSuiteName)
        sut = makeSUT(termsOfServiceStore: nil)
    }

    override func tearDown() {
        termsUserDefaults.removePersistentDomain(forName: termsSuiteName)
        termsUserDefaults = nil
        sut = nil
        scheduledHides = []
        super.tearDown()
    }

    private func makeSUT(termsOfServiceStore: DuckAiTermsOfServiceStore?,
                         attachmentPrivacyNotice: UTIFooterAttachmentPrivacyNoticeSource? = nil) -> UTIFooterController {
        UTIFooterController(viewModel: nil,
                            termsOfServiceStore: termsOfServiceStore,
                            attachmentPrivacyNotice: attachmentPrivacyNotice,
                            createImagePixelFiring: MockCreateImagePixelFiring(),
                            animator: { $0() },
                            scheduleVoiceUnavailableHide: { [unowned self] in scheduledHides.append(($0, $1)) })
    }

    private var shownIDs: [UTIFooterItem.ID] { sut.currentMessages.map(\.id) }

    /// Raises the failure and reports what the view then puts on screen, as the input view does.
    private func showFailure(_ message: String = UserText.imageMenuAttachFailed) {
        sut.showLongPressAttachmentFailure(message)
        sut.footerVisibilityChanged(visible: shownIDs)
    }

    func testFailureIsATemporaryErrorWithoutCloseButton() {
        showFailure()

        XCTAssertEqual(shownIDs, [.longPressAttachmentFailure])
        XCTAssertEqual(sut.currentMessages.first?.type, .error(.temporary))
        XCTAssertEqual(sut.currentMessage?.title, UserText.imageMenuAttachFailed)
        XCTAssertEqual(sut.currentMessage?.isDismissible, false)
    }

    func testFailureHidesOnItsOwnAfterSixSeconds() {
        showFailure()

        XCTAssertEqual(scheduledHides.map(\.delay), [6])

        scheduledHides.last?.work.perform()

        XCTAssertTrue(shownIDs.isEmpty)
    }

    func testCloseRequestDoesNotEndTheFailure() {
        showFailure()

        sut.dismiss(.longPressAttachmentFailure)

        XCTAssertEqual(shownIDs, [.longPressAttachmentFailure])
    }

    func testNewestFailureReplacesTheShownOneAndRestartsTheTime() {
        showFailure(UserText.imageMenuAttachFailed)
        showFailure(UserText.linkMenuAttachmentFailed)

        XCTAssertEqual(sut.currentMessage?.title, UserText.linkMenuAttachmentFailed)
        XCTAssertEqual(scheduledHides.count, 2)
        XCTAssertTrue(scheduledHides[0].work.isCancelled, "The first hide no longer applies")

        scheduledHides[1].work.perform()

        XCTAssertTrue(shownIDs.isEmpty)
    }

    func testFailureStacksUnderTermsOfServiceWithoutReplacingIt() {
        sut = makeSUT(termsOfServiceStore: DuckAiTermsOfServiceStore(keyValueStore: termsUserDefaults))
        sut.refresh()
        sut.footerVisibilityChanged(visible: shownIDs)

        showFailure()

        XCTAssertEqual(shownIDs, [.termsConsent, .longPressAttachmentFailure])
        XCTAssertEqual(sut.currentMessages.last?.message.isDismissible, false)
        XCTAssertEqual(scheduledHides.map(\.delay), [6], "The time starts once the error is on screen")

        scheduledHides[0].work.perform()

        XCTAssertEqual(shownIDs, [.termsConsent])
    }

    func testFailureDoesNotShowWhenTermsAndPrivacyFillTheFooter() {
        var privacyKind: UTIAttachmentPrivacyKind? = .image
        let privacyDisplayStore = PrivacyDisplayStore()
        sut = makeSUT(termsOfServiceStore: DuckAiTermsOfServiceStore(keyValueStore: termsUserDefaults),
                      attachmentPrivacyNotice: UTIFooterAttachmentPrivacyNoticeSource(attachmentKind: { privacyKind },
                                                                                      isEnabled: { true },
                                                                                      displayStore: privacyDisplayStore))
        sut.refresh()
        sut.footerVisibilityChanged(visible: shownIDs)
        XCTAssertEqual(shownIDs, [.termsConsent, .attachmentPrivacy])

        showFailure()

        XCTAssertEqual(shownIDs, [.termsConsent, .attachmentPrivacy], "Required notices keep both rows")
        XCTAssertTrue(scheduledHides.isEmpty)

        privacyKind = nil
        sut.refresh()

        XCTAssertEqual(shownIDs, [.termsConsent], "The failure must not wait and show up later")
    }

    func testPrivacyNoticeThatArrivesUnderAShownFailureIsNotPushedOut() {
        var privacyKind: UTIAttachmentPrivacyKind?
        let privacyDisplayStore = PrivacyDisplayStore()
        sut = makeSUT(termsOfServiceStore: DuckAiTermsOfServiceStore(keyValueStore: termsUserDefaults),
                      attachmentPrivacyNotice: UTIFooterAttachmentPrivacyNoticeSource(attachmentKind: { privacyKind },
                                                                                      isEnabled: { true },
                                                                                      displayStore: privacyDisplayStore))
        sut.refresh()
        sut.footerVisibilityChanged(visible: shownIDs)
        showFailure()
        XCTAssertEqual(shownIDs, [.termsConsent, .longPressAttachmentFailure])

        privacyKind = .file
        sut.refresh()
        sut.footerVisibilityChanged(visible: shownIDs)

        XCTAssertEqual(shownIDs, [.termsConsent, .attachmentPrivacy])
        XCTAssertTrue(privacyDisplayStore.hasShown)

        scheduledHides[0].work.perform()

        XCTAssertEqual(shownIDs, [.termsConsent, .attachmentPrivacy], "The privacy notice shows only once, so it must stay")
    }

    func testTimeStartsOnlyOnceTheErrorIsOnScreen() {
        sut.showLongPressAttachmentFailure(UserText.imageMenuAttachFailed)

        XCTAssertEqual(shownIDs, [.longPressAttachmentFailure])
        XCTAssertTrue(scheduledHides.isEmpty, "A collapsed input draws no footer, so the time must not run yet")

        sut.footerVisibilityChanged(visible: [.longPressAttachmentFailure])

        XCTAssertEqual(scheduledHides.map(\.delay), [6])
    }

    func testFailureRaisedWhileEditingAPromptWaitsUntilEditingEnds() {
        sut.setEditing(true)

        showFailure()

        XCTAssertTrue(shownIDs.isEmpty)
        XCTAssertTrue(scheduledHides.isEmpty, "A hidden error must not run out unseen")

        sut.setEditing(false)
        sut.footerVisibilityChanged(visible: shownIDs)

        XCTAssertEqual(shownIDs, [.longPressAttachmentFailure])
        XCTAssertEqual(scheduledHides.map(\.delay), [6])

        scheduledHides[0].work.perform()

        XCTAssertTrue(shownIDs.isEmpty)
    }

    func testClearingTheFailureCancelsItsHide() {
        showFailure()

        sut.clearLongPressAttachmentFailure()

        XCTAssertTrue(shownIDs.isEmpty)
        XCTAssertTrue(scheduledHides[0].work.isCancelled)
    }
}
