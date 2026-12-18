//
//  IPadOmnibarUsageWarningControllerTests.swift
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
import Combine
import XCTest
@testable import DuckDuckGo

@MainActor
final class IPadOmnibarUsageWarningControllerTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var limitsProvider: StubLimitsProvider!
    private var snapshotUpdates: PassthroughSubject<Void, Never>!
    private var switchedModels: [String] = []
    private var purchaseFlowsPresented = 0
    private var writtenEntries: [[DuckAiNativeStorageEntry]] = []
    private var blockChanges: [Bool] = []
    private var sut: IPadOmnibarUsageWarningController!

    override func setUp() {
        super.setUp()
        limitsProvider = StubLimitsProvider()
        snapshotUpdates = PassthroughSubject()
        switchedModels = []
        purchaseFlowsPresented = 0
        writtenEntries = []
        blockChanges = []
        sut = makeSUT(viewModel: makeViewModel())
        sut.onInputBlockChanged = { [unowned self] in blockChanges.append($0) }
    }

    func testWhenUsageWarningsAreOffThenThereIsNoController() {
        XCTAssertNil(makeSUT(viewModel: nil))
    }

    func testWhenTheInputIsClosedThenNoCardShows() {
        limitsProvider.limits = approaching(percent: 90)

        sut.refresh()

        XCTAssertTrue(sut.messages.isEmpty)
    }

    func testWhenTheInputOpensNearTheLimitThenTheUsageCardShows() {
        limitsProvider.limits = approaching(percent: 90)

        sut.setActive(true)

        XCTAssertEqual(sut.messages.map(\.id), [.usageWarning])
        XCTAssertEqual(sut.messages.first?.message.primaryAction?.title, "Switch Model")
    }

    func testWhenTheInputClosesThenTheCardGoes() {
        limitsProvider.limits = approaching(percent: 90)
        sut.setActive(true)

        sut.setActive(false)

        XCTAssertTrue(sut.messages.isEmpty)
    }

    func testWhenWebWritesNewUsageWhileTheInputIsOpenThenTheCardAppears() {
        sut.setActive(true)
        XCTAssertTrue(sut.messages.isEmpty)

        let cardChanged = expectation(description: "card changed")
        sut.onMessagesChanged = { cardChanged.fulfill() }
        limitsProvider.limits = approaching(percent: 90)
        snapshotUpdates.send()

        wait(for: [cardChanged], timeout: 5)
        XCTAssertEqual(sut.messages.map(\.id), [.usageWarning])
    }

    func testWhenSwitchModelIsTappedThenTheSuggestedModelIsSelectedAndTheCardGoes() {
        limitsProvider.limits = approaching(percent: 90)
        sut.setActive(true)
        sut.visibilityChanged(visible: [.usageWarning])

        sut.performPrimaryAction(.usageWarning)

        XCTAssertEqual(switchedModels, ["gpt-5.4-mini"])
        XCTAssertTrue(sut.messages.isEmpty)
    }

    func testWhenTheCardIsDismissedThenItGoes() {
        limitsProvider.limits = approaching(percent: 90)
        sut.setActive(true)
        sut.visibilityChanged(visible: [.usageWarning])

        sut.dismiss(.usageWarning)

        XCTAssertTrue(sut.messages.isEmpty)
        XCTAssertTrue(switchedModels.isEmpty)
    }

    func testWhenTheLimitIsReachedThenTheInputIsBlockedUntilItCloses() {
        limitsProvider.limits = reachedWithSubscribe()

        sut.setActive(true)

        XCTAssertEqual(sut.messages.map(\.id), [.outOfUsage])
        XCTAssertTrue(sut.isInputBlocked)

        sut.setActive(false)

        XCTAssertFalse(sut.isInputBlocked)
        XCTAssertEqual(blockChanges, [true, false])
    }

    func testWhenSubscribeIsTappedAtTheLimitThenThePurchaseFlowOpens() {
        limitsProvider.limits = reachedWithSubscribe()
        sut.setActive(true)
        sut.visibilityChanged(visible: [.outOfUsage])

        sut.performPrimaryAction(.outOfUsage)

        XCTAssertEqual(purchaseFlowsPresented, 1)
        XCTAssertTrue(switchedModels.isEmpty)
    }

    // MARK: - Helpers

    private func makeSUT(viewModel: DuckAiUsageWarningViewModel?) -> IPadOmnibarUsageWarningController? {
        IPadOmnibarUsageWarningController(
            viewModel: viewModel,
            highUsageNotice: UTIFooterHighUsageNoticeSource(dismissalStore: InMemoryDuckAiHighUsageNoticeDismissalStore(),
                                                            modelProvider: { (nil, nil) }),
            snapshotUpdates: snapshotUpdates.eraseToAnyPublisher(),
            actions: .init(
                switchModel: { [unowned self] in switchedModels.append($0) },
                presentPurchaseFlow: { [unowned self] in purchaseFlowsPresented += 1 },
                writeUsageEntries: { [unowned self] in writtenEntries.append($0) }
            ),
            allowsSubscriptionUpsell: { true },
            pixelFiring: UTIPixelFiring(pixelKit: { nil })
        )
    }

    private func makeViewModel() -> DuckAiUsageWarningViewModel {
        DuckAiUsageWarningViewModel(
            snapshotProvider: limitsProvider,
            dismissalStore: InMemoryDuckAiUsageWarningDismissalStore(),
            modelSuggester: StubSuggester(),
            selectedModelId: { nil },
            isTrialEligible: { false },
            dateProvider: { [unowned self] in now }
        )
    }

    private func approaching(percent: Int) -> DuckAiUsageSnapshot {
        DuckAiUsageSnapshot(
            notice: DuckAiUsageNotice(id: .approaching,
                                      window: .daily,
                                      percentUsed: percent,
                                      resetsAt: now.addingTimeInterval(18_000),
                                      reached: false,
                                      dismissible: true),
            cta: DuckAiUsageCta(id: .switchToCheaper,
                                target: .init(modelId: "gpt-5.4-mini", modelIds: ["gpt-5.4-mini"])),
            signature: "approaching-\(percent)"
        )
    }

    private func reachedWithSubscribe() -> DuckAiUsageSnapshot {
        DuckAiUsageSnapshot(
            notice: DuckAiUsageNotice(id: .freeReached,
                                      window: .daily,
                                      percentUsed: 100,
                                      resetsAt: now.addingTimeInterval(18_000),
                                      reached: true,
                                      dismissible: false),
            cta: DuckAiUsageCta(id: .subscribe),
            signature: "reached-subscribe"
        )
    }
}

private final class StubLimitsProvider: DuckAiUsageSnapshotProviding {
    var limits: DuckAiUsageSnapshot = .noData

    func currentSnapshot() -> DuckAiUsageSnapshot { limits }
}

private struct StubSuggester: DuckAiModelSuggesting {
    func resolve(_ cta: DuckAiUsageCta) -> DuckAiModelSuggestionOutcome {
        .suggestion(DuckAiModelSuggestion(modelId: "gpt-5.4-mini", modelShortName: "5.4 mini"))
    }
}
