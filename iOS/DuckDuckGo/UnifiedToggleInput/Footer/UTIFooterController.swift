//
//  UTIFooterController.swift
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
import Foundation
import UIKit
import os.log

@MainActor
protocol UTIFooterPresenting: AnyObject {
    func applyFooterMessages(_ messages: [UTIFooterItem])
    func clearPendingFooterMessage()
}

@MainActor
final class UTIFooterController {
    typealias Animator = (_ changes: @escaping () -> Void) -> Void

    weak var presenter: UTIFooterPresenting?
    var onInputBlockChanged: ((Bool) -> Void)?
    /// The disclaimer on screen means the next Ask tap accepts the terms.
    var onTermsOfServiceVisibilityChanged: ((Bool) -> Void)?
    var onAttachmentPrivacyEvent: ((AttachmentPrivacyPixel.Action, UTIAttachmentPrivacyKind) -> Void)?
    var onMessagesChanged: (() -> Void)?
    /// The nudge's Settings link, already recorded and closed by the time this runs.
    var onOpenDefaultModelSettings: ((UTIDefaultModelNudgeSettingsRoute) -> Void)?

    private let termsOfServiceStore: DuckAiTermsOfServiceStore?
    private let viewModel: DuckAiUsageWarningViewModel?
    private let highUsageNotice: UTIFooterHighUsageNoticeSource?
    private let attachmentPrivacyNotice: UTIFooterAttachmentPrivacyNoticeSource?
    private let multiTabPromotion: UTIFooterMultiTabPromotionSource?
    private let defaultModelNudge: UTIFooterDefaultModelNudgeSource?
    private let mapper: UTIFooterMessageMapper
    private let measurement: DuckAiUsageWarningMeasurement
    private let highUsageMeasurement: DuckAiUsageWarningMeasurement
    private let createImagePixelFiring: CreateImagePixelFiring
    private let animator: Animator
    private let allowsSubscriptionUpsell: () -> Bool
    private let isAttachmentErrorEnabled: () -> Bool
    let attachmentErrors: UTIAttachmentErrorSlot

    private var isSuppressed = false
    private var isEditing = false
    private var isInputBlocked = false
    private var actedOnMessage: UTIFooterMessage?
    private var modelSwitchNotice: CreateImageModelSwitchNotice?
    private var termsOfServiceSendButton: DuckAiTermsOfServiceSendButton = .ask
    private var isTermsOfServiceShownOnPage = false
    private var promptOverLimit: AIChatPromptLength?
    private var voiceUnavailableReason: String?
    private var longPressAttachmentFailure: String?
    private var longPressAttachmentFailureHide: DispatchWorkItem?
    static let voiceUnavailableDisplayDuration: TimeInterval = 4
    private let scheduleVoiceUnavailableHide: (TimeInterval, DispatchWorkItem) -> Void
    private var voiceUnavailableHide: DispatchWorkItem?
    private var sharedFilesNotAttached: String?
    private var sharedFilesNotAttachedHide: DispatchWorkItem?
    private var visibleIDs: Set<UTIFooterItem.ID> = []
    private var reportedTermsOfServiceState = (isVisible: false, isInEffect: false)
    private var retainedMessageIDs: Set<UTIFooterItem.ID>?
    private var applicableIDs: Set<UTIFooterItem.ID> = []
    private var applicableHighUsageModelID: String?
    private var applicableWarning: DuckAiUsageWarning?
    private var isDismissing = false
    private(set) var currentMessages: [UTIFooterItem] = []
    var currentMessage: UTIFooterMessage? { currentMessages.first?.message }
    var isTermsOfServiceVisible: Bool { visibleIDs.contains(.termsConsent) }
    var isTermsOfServiceApplicable: Bool {
        termsOfServiceStore?.hasAccepted == false && !isTermsOfServiceShownOnPage && viewModel?.warning?.blocksInput != true
    }
    var isTermsOfServiceInEffect: Bool {
        isTermsOfServiceVisible
            || (isTermsOfServiceApplicable && !isEditing && visibleIDs.contains { $0.type == .error(.persistent) })
    }
    /// Unaccepted with the feature on, so the disclaimer returns whenever the input is open in Duck.ai mode.
    var isTermsOfServicePending: Bool { termsOfServiceStore?.hasAccepted == false }

    init(viewModel: DuckAiUsageWarningViewModel?,
         termsOfServiceStore: DuckAiTermsOfServiceStore? = nil,
         highUsageNotice: UTIFooterHighUsageNoticeSource? = nil,
         attachmentPrivacyNotice: UTIFooterAttachmentPrivacyNoticeSource? = nil,
         multiTabPromotion: UTIFooterMultiTabPromotionSource? = nil,
         defaultModelNudge: UTIFooterDefaultModelNudgeSource? = nil,
         mapper: UTIFooterMessageMapper = UTIFooterMessageMapper(),
         measurement: DuckAiUsageWarningMeasurement = DuckAiUsageWarningMeasurement(),
         highUsageMeasurement: DuckAiUsageWarningMeasurement = DuckAiUsageWarningMeasurement(),
         createImagePixelFiring: CreateImagePixelFiring,
         allowsSubscriptionUpsell: @escaping () -> Bool = { true },
         isAttachmentErrorEnabled: @escaping () -> Bool = { false },
         animator: Animator? = nil,
         scheduleVoiceUnavailableHide: @escaping (TimeInterval, DispatchWorkItem) -> Void = {
             DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1)
         }) {
        self.scheduleVoiceUnavailableHide = scheduleVoiceUnavailableHide
        self.termsOfServiceStore = termsOfServiceStore
        self.viewModel = viewModel
        self.highUsageNotice = highUsageNotice
        self.attachmentPrivacyNotice = attachmentPrivacyNotice
        self.multiTabPromotion = multiTabPromotion
        self.defaultModelNudge = defaultModelNudge
        self.mapper = mapper
        self.measurement = measurement
        self.highUsageMeasurement = highUsageMeasurement
        self.createImagePixelFiring = createImagePixelFiring
        self.animator = animator ?? Self.springAnimator
        self.allowsSubscriptionUpsell = allowsSubscriptionUpsell
        self.isAttachmentErrorEnabled = isAttachmentErrorEnabled
        self.attachmentErrors = UTIAttachmentErrorSlot(schedule: scheduleVoiceUnavailableHide)
        attachmentErrors.onChange = { [weak self] in
            self?.releaseWaitingMessages()
            self?.applyCurrentState()
        }
    }

    func refresh() {
        viewModel?.refresh()
        highUsageNotice?.refresh()
        applyCurrentState()
    }

    func refreshMultiTabPromotion() {
        guard multiTabPromotion?.isPresented == true || applicableIDs.contains(.multiTabPromotion) else { return }
        applyCurrentState()
    }

    /// Whether the nudge applies follows chat state the footer isn't told about, such as the first prompt landing.
    func refreshDefaultModelNudge() {
        guard defaultModelNudge != nil else { return }
        applyCurrentState()
    }

    /// The input moved to another tab, page or new chat, so a nudge shown in the previous one stays there.
    func defaultModelNudgeLeftChat() {
        guard let defaultModelNudge else { return }
        defaultModelNudge.leaveChat()
        applyCurrentState()
    }

    func refreshAttachmentError() {
        applyCurrentState()
    }

    func resetForPoseChange() {
        releaseWaitingMessages()
        measurement.inputSessionEnded()
        highUsageMeasurement.inputSessionEnded()
        viewModel?.clear()
        highUsageNotice?.clear()
        attachmentPrivacyNotice?.clear()
        voiceUnavailableReason = nil
        voiceUnavailableHide?.cancel()
        voiceUnavailableHide = nil
        sharedFilesNotAttached = nil
        sharedFilesNotAttachedHide?.cancel()
        sharedFilesNotAttachedHide = nil
        longPressAttachmentFailure = nil
        longPressAttachmentFailureHide?.cancel()
        longPressAttachmentFailureHide = nil
        attachmentErrors.dropTemporary()
        currentMessages = []
        applicableIDs = []
        applicableHighUsageModelID = nil
        applicableWarning = nil
        visibleIDs = []
        updateInputBlock()
        reportTermsOfServiceStateIfChanged()
        presenter?.clearPendingFooterMessage()
    }

    func setSuppressed(_ suppressed: Bool) {
        guard isSuppressed != suppressed else { return }
        releaseWaitingMessages()
        isSuppressed = suppressed
        if suppressed {
            measurement.inputSessionEnded()
            highUsageMeasurement.inputSessionEnded()
        }
        applyCurrentState()
    }

    func setEditing(_ editing: Bool) {
        guard isEditing != editing else { return }
        releaseWaitingMessages()
        isEditing = editing
        applyCurrentState()
    }

    func showModelSwitchNotice(_ notice: CreateImageModelSwitchNotice) {
        releaseWaitingMessages()
        modelSwitchNotice = notice
        applyCurrentState()
    }

    func clearModelSwitchNotice(reason: CreateImageModelSwitchNotice.Reason? = nil) {
        guard let notice = modelSwitchNotice, reason == nil || notice.reason == reason else { return }
        modelSwitchNotice = nil
        applyCurrentState()
    }

    /// The disclaimer names the button the user will tap, which reads "Create" while Create Image is selected.
    func setTermsOfServiceSendButton(_ sendButton: DuckAiTermsOfServiceSendButton) {
        guard termsOfServiceSendButton != sendButton else { return }
        termsOfServiceSendButton = sendButton
        applyCurrentState()
    }


    /// The page's own card already asks for the terms, so the disclaimer would ask a second time.
    func setTermsOfServiceShownOnPage(_ shown: Bool) {
        guard isTermsOfServiceShownOnPage != shown else { return }
        isTermsOfServiceShownOnPage = shown
        applyCurrentState()
    }

    func setPromptTooLong(_ overLimit: AIChatPromptLength?) {
        guard promptOverLimit != overLimit else { return }
        if (promptOverLimit == nil) != (overLimit == nil) { releaseWaitingMessages() }
        promptOverLimit = overLimit
        applyCurrentState()
    }

    /// A tap on greyed-out voice shows why it can't continue the chat for a few seconds. Another tap while it shows
    /// keeps it up for the full time again. Footer cards aren't announced on their own, and this one answers a tap,
    /// so VoiceOver reads it once when it appears.
    func showVoiceUnavailable(_ reason: String) {
        restartVoiceUnavailableHide()
        guard voiceUnavailableReason != reason else { return }
        releaseWaitingMessages()
        voiceUnavailableReason = reason
        applyCurrentState()
        UIAccessibility.post(notification: .announcement, argument: reason)
    }

    private func restartVoiceUnavailableHide() {
        voiceUnavailableHide?.cancel()
        let hide = DispatchWorkItem { [weak self] in self?.syncVoiceUnavailable(nil) }
        voiceUnavailableHide = hide
        scheduleVoiceUnavailableHide(Self.voiceUnavailableDisplayDuration, hide)
    }

    func clearSharedFilesModelSwitchNotice(ifNotUsing modelShortName: String?) {
        guard let notice = modelSwitchNotice, notice.reason == .sharedFiles, notice.newModelShortName != modelShortName else { return }
        modelSwitchNotice = nil
        applyCurrentState()
    }

    func clearSharedFilesNotAttached() {
        sharedFilesNotAttachedHide?.cancel()
        sharedFilesNotAttachedHide = nil
        guard sharedFilesNotAttached != nil else { return }
        sharedFilesNotAttached = nil
        applyCurrentState()
    }

    func showSharedFilesNotAttached() {
        let message = UserText.aiChatShareFilesNotAttached
        sharedFilesNotAttachedHide?.cancel()
        sharedFilesNotAttachedHide = nil
        if sharedFilesNotAttached != message {
            releaseWaitingMessages()
            sharedFilesNotAttached = message
            applyCurrentState()
        }
        startSharedFilesNotAttachedHideIfShown()
    }

    private func startSharedFilesNotAttachedHideIfShown() {
        guard sharedFilesNotAttached != nil, sharedFilesNotAttachedHide == nil,
              currentMessages.contains(where: { $0.id == .sharedFilesNotAttached }) else { return }
        let hide = DispatchWorkItem { [weak self] in
            guard let self, sharedFilesNotAttached != nil else { return }
            sharedFilesNotAttached = nil
            sharedFilesNotAttachedHide = nil
            applyCurrentState()
        }
        sharedFilesNotAttachedHide = hide
        scheduleVoiceUnavailableHide(Self.voiceUnavailableDisplayDuration, hide)
    }

    func syncVoiceUnavailable(_ reason: String?) {
        guard voiceUnavailableReason != nil, voiceUnavailableReason != reason else { return }
        voiceUnavailableReason = reason
        if reason == nil {
            voiceUnavailableHide?.cancel()
            voiceUnavailableHide = nil
        }
        applyCurrentState()
    }

    /// A temporary error: nothing was attached, so it ends on its own and the newest failure restarts the time.
    /// It never replaces a required notice: it stacks under one, and it does not show when two fill the footer.
    /// The time starts once the error is on screen, so it does not run out while hidden.
    func showLongPressAttachmentFailure(_ message: String) {
        guard requiredNoticeCount() < 2 else {
            clearLongPressAttachmentFailure()
            return
        }
        longPressAttachmentFailureHide?.cancel()
        longPressAttachmentFailureHide = nil
        if longPressAttachmentFailure != message {
            longPressAttachmentFailure = message
            applyCurrentState()
        }
        if visibleIDs.contains(.longPressAttachmentFailure) {
            startLongPressAttachmentFailureHide()
        }
    }

    private func startLongPressAttachmentFailureHide() {
        guard longPressAttachmentFailure != nil, longPressAttachmentFailureHide == nil else { return }
        let hide = DispatchWorkItem { [weak self] in self?.clearLongPressAttachmentFailure() }
        longPressAttachmentFailureHide = hide
        scheduleVoiceUnavailableHide(UTIAttachmentErrorSlot.temporaryDisplayDuration, hide)
    }

    func clearLongPressAttachmentFailure() {
        longPressAttachmentFailureHide?.cancel()
        longPressAttachmentFailureHide = nil
        guard longPressAttachmentFailure != nil else { return }
        longPressAttachmentFailure = nil
        applyCurrentState()
    }

    func dismiss(_ id: UTIFooterItem.ID) {
        guard visibleIDs.contains(id), currentMessages.first(where: { $0.id == id })?.message.isDismissible == true else { return }
        beginDismissal()
        defer { finishDismissal() }
        switch id {
        case .termsConsent: return
        case .outOfUsage, .attachmentPrivacy, .promptTooLong, .voiceUnavailable, .sharedFilesNotAttached, .attachmentError,
             .longPressAttachmentFailure: return
        case .modelSwitch:
            if modelSwitchNotice?.reason == .imageCreation {
                createImagePixelFiring.modelSwitchNoticeDismissed()
            }
            modelSwitchNotice = nil
        case .usageWarning:
            measurement.warningDismissed()
            viewModel?.dismiss()
        case .multiTabPromotion:
            multiTabPromotion?.dismiss()
        case .defaultModelNudge:
            defaultModelNudge?.dismiss()
        case .highUsage:
            highUsageMeasurement.warningDismissed()
            highUsageNotice?.dismissCurrent()
        }
    }


    func footerVisibilityChanged(visible ids: [UTIFooterItem.ID]) {
        let next = Set(ids).intersection(currentMessages.map(\.id))
        let entered = next.subtracting(visibleIDs)
        visibleIDs = next
        if entered.contains(.multiTabPromotion) {
            multiTabPromotion?.recordDisplay()
        }
        if entered.contains(.defaultModelNudge) {
            defaultModelNudge?.recordDisplay()
        }
        if entered.contains(.sharedFilesNotAttached), let sharedFilesNotAttached {
            UIAccessibility.post(notification: .announcement, argument: sharedFilesNotAttached)
        }
        if entered.contains(.longPressAttachmentFailure), let longPressAttachmentFailure {
            startLongPressAttachmentFailureHide()
            UIAccessibility.post(notification: .announcement, argument: longPressAttachmentFailure)
        }
        if entered.contains(.attachmentPrivacy), attachmentPrivacyNotice?.recordDisplay() == true {
            if let kind = attachmentPrivacyNotice?.kind { onAttachmentPrivacyEvent?(.shown, kind) }
        }
        if !next.isDisjoint(with: [.usageWarning, .outOfUsage]), let warning = viewModel?.warning {
            measurement.cardBecameVisible(DuckAiUsageWarningExposure(warning: warning))
        }
        if next.contains(.highUsage), let notice = highUsageNotice?.notice {
            highUsageMeasurement.cardBecameVisible(DuckAiUsageWarningExposure(notice: notice))
        }
        applyCurrentState()
    }

    /// Call only for an Ask tap. Returns whether the terms are accepted afterwards, on this tap or an earlier one.
    @discardableResult
    func acceptTermsIfDisclaimerShown() -> Bool {
        guard let termsOfServiceStore else { return false }
        if visibleIDs.contains(.termsConsent) {
            termsOfServiceStore.recordAcceptedInNativeInput()
            Logger.aiChat.debug("[TermsOfService] Ask tapped with the disclaimer on screen: acceptance recorded")
            applyCurrentState()
        }
        return termsOfServiceStore.hasAccepted
    }

    func recordLinkTapped(_ id: UTIFooterItem.ID = .attachmentPrivacy) {
        guard id == .attachmentPrivacy, visibleIDs.contains(id), let kind = attachmentPrivacyNotice?.kind else { return }
        onAttachmentPrivacyEvent?(.learnMoreTapped, kind)
    }

    func recordPromptSubmitted() {
        multiTabPromotion?.recordPromptSubmitted()
        defaultModelNudge?.recordPromptSubmitted()
        measurement.promptSubmitted()
        highUsageMeasurement.promptSubmitted()
        modelSwitchNotice = nil
        applyCurrentState()
    }

    func userSwitchedModel(from previousModelId: String?, to modelId: String) {
        measurement.modelSwitched()
        highUsageMeasurement.modelSwitched()
        viewModel?.userSwitchedModel(from: previousModelId, to: modelId)
        highUsageNotice?.refresh()
        applyCurrentState()
    }


    /// Re-checks the nudge, so a tap that lands after the page went away neither records it nor opens anything.
    func openDefaultModelSettings() {
        guard visibleIDs.contains(.defaultModelNudge), let defaultModelNudge, defaultModelNudge.isPresented,
              let route = defaultModelNudge.settingsRoute else { return }
        beginDismissal()
        defer { finishDismissal() }
        defaultModelNudge.recordSettingsOpened()
        onOpenDefaultModelSettings?(route)
    }

    func performPrimaryAction(_ id: UTIFooterItem.ID) {
        if case .tryForFree = viewModel?.warning?.action, !allowsSubscriptionUpsell() {
            applyCurrentState()
            return
        }
        guard id == .usageWarning || id == .outOfUsage, visibleIDs.contains(id),
              let message = currentMessages.first(where: { $0.id == id })?.message,
              message.primaryAction != nil else { return }
        if id == .usageWarning { beginDismissal() }
        defer {
            if id == .usageWarning {
                finishDismissal()
            } else {
                applyCurrentState()
            }
        }
        if let cta = Self.cta(for: viewModel?.warning?.action) { measurement.ctaTapped(cta) }
        viewModel?.performAction()
        if viewModel?.hasActedOnCurrentNotice == true { actedOnMessage = message }
    }

    private static func cta(for action: DuckAiUsageAction?) -> DuckAiUsageWarningMeasurement.CTA? {
        switch action {
        case .switchToModel, .switchToFreeModel: return .switchModel
        case .tryForFree: return .upsell
        case .startUsingWeeklyLimit: return .weeklyLimit
        case .none: return nil
        }
    }

    private func beginDismissal() {
        retainedMessageIDs = Set(currentMessages.map(\.id))
        isDismissing = true
    }

    private func finishDismissal() {
        applyCurrentState()
        isDismissing = false
    }

    private func releaseWaitingMessages() {
        guard !isDismissing else { return }
        retainedMessageIDs = nil
    }

    private func applyCurrentState() {
        defer { reportTermsOfServiceStateIfChanged() }
        attachmentPrivacyNotice?.refresh()
        updateInputBlock()
        let applicable = applicableMessages()
        let nextIDs = Set(applicable.map(\.id))
        let endedVisibleMessage = !applicableIDs.subtracting(nextIDs).isDisjoint(with: currentMessages.map(\.id))
        let highUsageModelID = highUsageNotice?.notice?.modelId
        let warning = nextIDs.isDisjoint(with: [.usageWarning, .outOfUsage]) ? nil : viewModel?.warning
        let newWarning = warning != nil && (warning?.message != applicableWarning?.message || warning?.window != applicableWarning?.window)
        if !nextIDs.subtracting(applicableIDs).isEmpty || endedVisibleMessage || newWarning ||
            (highUsageModelID != nil && highUsageModelID != applicableHighUsageModelID) {
            releaseWaitingMessages()
        }
        applicableIDs = nextIDs
        applicableHighUsageModelID = highUsageModelID
        applicableWarning = warning
        let eligible = retainedMessageIDs.map { retained in applicable.filter { retained.contains($0.id) } } ?? applicable
        let messages = isSuppressed ? [] : UTIFooterItem.visible(from: eligible, isEditing: isEditing)
        guard messages != currentMessages else { return }
        currentMessages = messages
        visibleIDs.formIntersection(messages.map(\.id))
        startSharedFilesNotAttachedHideIfShown()
        onMessagesChanged?()
        let isPrivacyHiddenByError = nextIDs.contains(.attachmentPrivacy)
            && messages.contains { $0.type == .error(.persistent) }
        if !messages.contains(where: { $0.id == .attachmentPrivacy }) && !isPrivacyHiddenByError {
            attachmentPrivacyNotice?.endDisplay()
        }
        animator { [weak self] in self?.presenter?.applyFooterMessages(messages) }
    }

    private func reportTermsOfServiceStateIfChanged() {
        let state = (isVisible: isTermsOfServiceVisible, isInEffect: isTermsOfServiceInEffect)
        guard state != reportedTermsOfServiceState else { return }
        reportedTermsOfServiceState = state
        onTermsOfServiceVisibilityChanged?(state.isVisible)
    }

    private func updateInputBlock() {
        let blocked = !isSuppressed && !isEditing && viewModel?.warning?.blocksInput == true
        guard blocked != isInputBlocked else { return }
        isInputBlocked = blocked
        onInputBlockChanged?(blocked)
    }

    private func temporaryErrors() -> [UTIFooterItem] {
        var items: [UTIFooterItem] = []
        if let voiceUnavailableReason {
            items.append(.init(id: .voiceUnavailable, message: mapper.temporaryErrorMessage(voiceUnavailableReason)))
        }
        if let sharedFilesNotAttached {
            items.append(.init(id: .sharedFilesNotAttached, message: mapper.temporaryErrorMessage(sharedFilesNotAttached)))
        }
        if let longPressAttachmentFailure {
            items.append(.init(id: .longPressAttachmentFailure, message: mapper.temporaryErrorMessage(longPressAttachmentFailure)))
        }
        return items
    }

    private func applicableMessages() -> [UTIFooterItem] {
        var items: [UTIFooterItem] = []
        if isTermsOfServiceApplicable {
            items.append(.init(id: .termsConsent, message: mapper.termsOfServiceMessage(sendButton: termsOfServiceSendButton)))
        }
        if attachmentPrivacyNotice?.isPresented == true, viewModel?.warning?.blocksInput != true {
            items.append(.init(id: .attachmentPrivacy, message: mapper.attachmentPrivacyMessage()))
        }
        if let promptOverLimit {
            items.append(.init(id: .promptTooLong,
                               message: mapper.promptTooLongMessage(count: promptOverLimit.count, limit: promptOverLimit.limit)))
        }
        items += temporaryErrors()
        if let modelSwitchNotice {
            let type: UTIFooterItem.MessageType? = modelSwitchNotice.leavesExtraPrivacyProtections ? .required(blocksSend: false) : nil
            items.append(.init(id: .modelSwitch, message: mapper.message(for: modelSwitchNotice), type: type))
        }
        if let warning = viewModel?.warning {
            let message = mapper.message(for: warning, allowsSubscriptionUpsell: allowsSubscriptionUpsell())
            if viewModel?.hasActedOnCurrentNotice != true || message != actedOnMessage {
                items.append(.init(id: warning.blocksInput ? .outOfUsage : .usageWarning, message: message))
            }
        }
        if let notice = highUsageNotice?.notice { items.append(.init(id: .highUsage, message: mapper.message(for: notice))) }
        if defaultModelNudge?.isPresented == true {
            items.append(.init(id: .defaultModelNudge, message: mapper.defaultModelNudgeMessage()))
        }
        if multiTabPromotion?.isPresented == true {
            items.append(.init(id: .multiTabPromotion, message: mapper.multiTabPromotionMessage()))
        }
        return appendingAttachmentError(to: stackingLongPressAttachmentFailure(in: items))
    }

    /// The footer shows at most two required notices.
    private func requiredNoticeCount() -> Int {
        applicableMessages().filter { item in
            guard item.id != .longPressAttachmentFailure, case .required = item.type else { return false }
            return true
        }.count
    }

    /// The long-press failure stacks under a required notice instead of being hidden by it.
    /// It sorts after every required notice, so it is the one that drops when the footer is full.
    private func stackingLongPressAttachmentFailure(in items: [UTIFooterItem]) -> [UTIFooterItem] {
        guard items.contains(where: { if case .required = $0.type { true } else { false } }) else { return items }
        return items.map { item in
            guard item.id == .longPressAttachmentFailure else { return item }
            return UTIFooterItem(id: item.id, message: item.message, type: .required(blocksSend: false))
        }
    }

    private func appendingAttachmentError(to items: [UTIFooterItem]) -> [UTIFooterItem] {
        guard isAttachmentErrorEnabled(), let attachmentError = attachmentErrors.footerItem(stackingWith: items, mapper: mapper) else {
            return items
        }
        return items + [attachmentError]
    }

    static let springAnimator: Animator = { changes in
        animateWithSpring(changes)
    }

    static func animateWithSpring(_ changes: @escaping () -> Void, completion: ((Bool) -> Void)? = nil) {
        guard !UIAccessibility.isReduceMotionEnabled else {
            changes()
            completion?(true)
            return
        }
        UIView.animate(withDuration: 0.4, delay: 0, usingSpringWithDamping: 0.85,
                       initialSpringVelocity: 0, options: [.beginFromCurrentState, .allowUserInteraction],
                       animations: changes, completion: completion)
    }
}

// MARK: - Attachment privacy notice

/// Resolves the disclosure from valid attachments. It shows once per device: the first display sets
/// a persistent flag, and a display already on screen stays until it ends.
@MainActor
final class UTIFooterAttachmentPrivacyNoticeSource {

    private let attachmentKind: () -> UTIAttachmentPrivacyKind?
    private let isEnabled: () -> Bool
    private let displayStore: UTIAttachmentPrivacyNoticeDisplayStoring
    private var isDisplayed = false

    private(set) var isPresented = false
    private(set) var kind: UTIAttachmentPrivacyKind?

    init(attachmentKind: @escaping () -> UTIAttachmentPrivacyKind?,
         isEnabled: @escaping () -> Bool,
         displayStore: UTIAttachmentPrivacyNoticeDisplayStoring = UTIAttachmentPrivacyNoticeDisplayStore()) {
        self.attachmentKind = attachmentKind
        self.isEnabled = isEnabled
        self.displayStore = displayStore
    }

    func refresh() {
        kind = attachmentKind()
        let enabled = isEnabled()
        if !enabled || kind == nil { endDisplay() }
        isPresented = enabled && kind != nil && (isDisplayed || !displayStore.hasShown)
    }

    func recordDisplay() -> Bool {
        guard isPresented, !isDisplayed, !displayStore.hasShown else { return false }
        isDisplayed = true
        displayStore.markShown()
        return true
    }

    func endDisplay() {
        isDisplayed = false
    }

    func clear() {
        endDisplay()
        isPresented = false
    }
}

// MARK: - High-usage model notice

/// Applies the shared resolver to the selected model, and remembers dismissals per model.
@MainActor
final class UTIFooterHighUsageNoticeSource {

    private let resolver: DuckAIHighUsageModelNoticeResolver
    private let dismissalStore: DuckAiHighUsageNoticeDismissalStoring
    /// Re-read per refresh, so switching models mid-session is picked up.
    private let modelProvider: () -> (id: String?, shortName: String?)

    private(set) var notice: DuckAiHighUsageModelNotice?

    init(dismissalStore: DuckAiHighUsageNoticeDismissalStoring = DuckAiHighUsageNoticeDismissalStore(),
         modelProvider: @escaping () -> (id: String?, shortName: String?)) {
        self.dismissalStore = dismissalStore
        self.resolver = DuckAIHighUsageModelNoticeResolver(dismissalStore: dismissalStore)
        self.modelProvider = modelProvider
    }

    func refresh() {
        let model = modelProvider()
        switch resolver.resolve(modelId: model.id, modelShortName: model.shortName) {
        case .notice(let notice):
            self.notice = notice
            Logger.duckAIUsageWarnings.debug("[UsageWarnings] high-usage notice: model=\(notice.modelId, privacy: .public)")
        case .none(let reason):
            notice = nil
            Logger.duckAIUsageWarnings.debug("[UsageWarnings] high-usage notice: none — reason=\(reason.rawValue, privacy: .public)")
        }
    }

    func dismissCurrent() {
        guard let notice else { return }
        dismissalStore.setDismissed(modelId: notice.modelId)
        self.notice = nil
        Logger.duckAIUsageWarnings.debug("[UsageWarnings] high-usage notice dismissed: model=\(notice.modelId, privacy: .public)")
    }

    /// Teardown: drops the notice without recording a dismissal.
    func clear() {
        notice = nil
    }
}
