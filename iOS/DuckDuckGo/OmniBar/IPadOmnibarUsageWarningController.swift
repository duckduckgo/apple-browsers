//
//  IPadOmnibarUsageWarningController.swift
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
import Foundation

/// The Duck.ai usage cards under the iPad address bar's Duck.ai input. The iPhone input's footer logic
/// decides what shows; the bar applies the actions to its own model picker.
@MainActor
final class IPadOmnibarUsageWarningController: UTIFooterPresenting {

    struct Actions {
        let switchModel: (String) -> Void
        let presentPurchaseFlow: () -> Void
        let writeUsageEntries: ([DuckAiNativeStorageEntry]) -> Void
    }

    var onMessagesChanged: (() -> Void)?
    var onInputBlockChanged: ((Bool) -> Void)?

    private(set) var messages: [UTIFooterItem] = []
    private(set) var isInputBlocked = false

    private let footerController: UTIFooterController
    private var snapshotUpdates: AnyCancellable?

    /// `nil` while usage warnings are off, as for the iPhone input.
    init?(viewModel: DuckAiUsageWarningViewModel?,
          highUsageNotice: UTIFooterHighUsageNoticeSource,
          snapshotUpdates: AnyPublisher<Void, Never>?,
          actions: Actions,
          allowsSubscriptionUpsell: @escaping () -> Bool,
          pixelFiring: UTIPixelFiring = .live) {
        guard let viewModel else { return nil }
        let makeMeasurement = {
            DuckAiUsageWarningMeasurement(pixelFiring: DuckAiUsageWarningPixelAdapter(firing: pixelFiring, surface: { .addressBar }))
        }
        footerController = UTIFooterController(viewModel: viewModel,
                                               highUsageNotice: highUsageNotice,
                                               measurement: makeMeasurement(),
                                               highUsageMeasurement: makeMeasurement(),
                                               createImagePixelFiring: CreateImagePixelAdapter(firing: pixelFiring, surface: { .addressBar }),
                                               allowsSubscriptionUpsell: allowsSubscriptionUpsell,
                                               animator: { $0() })
        viewModel.onAction = { action in
            switch action {
            case .switchToModel(let suggestion), .switchToFreeModel(let suggestion):
                actions.switchModel(suggestion.modelId)
            case .tryForFree:
                actions.presentPurchaseFlow()
            case .startUsingWeeklyLimit(let entries):
                // No chat is bound to the bar, so web picks the entry up when the prompt opens one.
                actions.writeUsageEntries(entries)
            }
        }
        footerController.presenter = self
        footerController.onInputBlockChanged = { [weak self] blocked in
            self?.isInputBlocked = blocked
            self?.onInputBlockChanged?(blocked)
        }
        footerController.setSuppressed(true)
        self.snapshotUpdates = snapshotUpdates?
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.footerController.refresh() }
    }

    /// Cards show only while the bar's Duck.ai input is open.
    func setActive(_ active: Bool) {
        if active { footerController.refresh() }
        footerController.setSuppressed(!active)
    }

    func refresh() {
        footerController.refresh()
    }

    func performPrimaryAction(_ id: UTIFooterItem.ID) {
        footerController.performPrimaryAction(id)
    }

    func dismiss(_ id: UTIFooterItem.ID) {
        footerController.dismiss(id)
    }

    func visibilityChanged(visible ids: [UTIFooterItem.ID]) {
        footerController.footerVisibilityChanged(visible: ids)
    }

    func userSwitchedModel(from previousModelId: String?, to modelId: String) {
        footerController.userSwitchedModel(from: previousModelId, to: modelId)
    }

    func recordPromptSubmitted() {
        footerController.recordPromptSubmitted()
    }

    // MARK: - UTIFooterPresenting

    func applyFooterMessages(_ messages: [UTIFooterItem]) {
        self.messages = messages
        onMessagesChanged?()
    }

    func clearPendingFooterMessage() {
        messages = []
        onMessagesChanged?()
    }
}
