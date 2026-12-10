//
//  UTIFooterMessageMapper.swift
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

/// The card's copy. `DuckAiUsageWarning` has already decided what to say and what to offer; the
/// module's own `messagePreview` is debug-log-only, so the user-facing strings come from here.
struct UTIFooterMessageMapper {

    private let resetDescriber: UTIFooterResetDescriber

    init(resetDescriber: UTIFooterResetDescriber = UTIFooterResetDescriber()) {
        self.resetDescriber = resetDescriber
    }

    /// Required, so it carries no close button: sending the prompt is what retires it.
    func termsOfServiceMessage(sendButton: DuckAiTermsOfServiceSendButton = .ask) -> UTIFooterMessage {
        let linkText = UserText.duckAITermsOfServiceDisclaimerLink
        return UTIFooterMessage(
            icon: .shield,
            title: String(format: sendButton.disclaimerFormat, linkText),
            subtitle: nil,
            primaryAction: nil,
            isDismissible: false,
            link: UTIFooterMessage.Link(text: linkText, url: Self.privacyTermsURL)
        )
    }

    static let privacyTermsURL = URL(string: "https://duckduckgo.com/duckai/privacy-terms")!

    /// Create Image says why the model moved. A share's files need no reason, as they're in the input, unless the move
    /// gave up Zero Provider Visibility.
    func message(for notice: CreateImageModelSwitchNotice) -> UTIFooterMessage {
        let subtitleFormat: String?
        switch notice.reason {
        case .imageCreation:
            subtitleFormat = notice.previousModelHasExtraPrivacyProtections
                ? UserText.utiCreateImageModelSwitchPrivacyPreservingSubtitle
                : UserText.utiCreateImageModelSwitchSubtitle
        case .sharedFiles:
            subtitleFormat = notice.previousModelHasExtraPrivacyProtections
                ? UserText.duckAIShareModelSwitchPrivacyPreservingSubtitle
                : nil
        }

        return UTIFooterMessage(
            icon: .modelSwitch,
            title: String(format: UserText.utiCreateImageModelSwitchTitle, notice.newModelShortName),
            subtitle: subtitleFormat.map { String(format: $0, notice.previousModelShortName) },
            primaryAction: nil,
            isDismissible: true,
            link: nil
        )
    }

    func attachmentPrivacyMessage(format: String = UserText.aiChatAttachmentPrivacyNoticeFormat,
                                  learnMoreText: String = UserText.aiChatAttachmentPrivacyNoticeLearnMore) -> UTIFooterMessage {
        UTIFooterMessage(
            icon: .info,
            title: String(format: format, learnMoreText),
            subtitle: nil,
            primaryAction: nil,
            isDismissible: false,
            link: URL(string: Self.attachmentPrivacyLearnMoreURL).map {
                .init(text: learnMoreText, url: $0)
            }
        )
    }

    func promptTooLongMessage(count: Int, limit: Int) -> UTIFooterMessage {
        UTIFooterMessage(
            icon: .alert,
            title: PromptLengthText.format(UserText.aiChatPromptTooLongFormat, count, limit),
            subtitle: nil,
            primaryAction: nil,
            isDismissible: false,
            titleStyle: .error
        )
    }

    /// The link opens Duck.ai Settings in the page the input sits on; the URL only gives the card its link run.
    func defaultModelNudgeMessage(format: String = UserText.aiChatDefaultModelNudgeFormat,
                                  settingsText: String = UserText.aiChatDefaultModelNudgeSettings) -> UTIFooterMessage {
        UTIFooterMessage(
            icon: .info,
            title: String(format: format, settingsText),
            subtitle: nil,
            primaryAction: nil,
            isDismissible: true,
            link: .init(text: settingsText, url: Self.duckAISettingsURL)
        )
    }

    static let duckAISettingsURL = AIChatURLParameters.settingsOpenURL(from: URL(string: "https://duck.ai")!)

    /// Why voice can't continue this chat.
    func voiceUnavailableMessage(_ reason: String) -> UTIFooterMessage {
        temporaryErrorMessage(reason)
    }

    func temporaryErrorMessage(_ title: String) -> UTIFooterMessage {
        UTIFooterMessage(icon: .alert, title: title, subtitle: nil, primaryAction: nil, isDismissible: false, titleStyle: .error)
    }

    func multiTabPromotionMessage(title: String = UserText.aiChatMultiTabPromotion) -> UTIFooterMessage {
        let emphasizedText = title.range(of: "·").map {
            String(title[..<$0.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        } ?? ""

        return UTIFooterMessage(
            icon: .gift,
            title: title,
            subtitle: nil,
            primaryAction: nil,
            isDismissible: true,
            titleFormatting: .init(emphasizedText: emphasizedText,
                                   attachmentPlaceholder: "{attachment}",
                                   attachmentAccessibilityLabel: UserText.aiChatMultiTabPromotionAttachment)
        )
    }

    private static let attachmentPrivacyLearnMoreURL = "https://duckduckgo.com/duckduckgo-help-pages/duckai/ai-chat-privacy#how-we-moderate-uploaded-images-and-files"

    func message(for warning: DuckAiUsageWarning, allowsSubscriptionUpsell: Bool = true) -> UTIFooterMessage {
        UTIFooterMessage(
            icon: Self.icon(for: warning),
            title: Self.title(for: warning),
            subtitle: String(format: UserText.utiDuckAIWarningsResetsIn, resetDescriber.describe(warning.resetsIn)),
            primaryAction: Self.primaryAction(for: warning, allowsSubscriptionUpsell: allowsSubscriptionUpsell),
            isDismissible: warning.isDismissible && !warning.blocksInput,
            link: nil
        )
    }

    func message(for notice: DuckAiHighUsageModelNotice) -> UTIFooterMessage {
        UTIFooterMessage(
            icon: .info,
            title: String(format: UserText.utiDuckAIWarningsHighUsageModel, notice.modelShortName),
            subtitle: nil,
            primaryAction: nil,
            isDismissible: true,
            link: nil
        )
    }

    /// The ring tracks the real percentage; a reached limit reads as an alert rather than a full ring.
    private static func icon(for warning: DuckAiUsageWarning) -> UTIFooterMessage.Icon {
        switch warning.message {
        case .approaching:
            return .usageRing(progress: Double(warning.percent) / 100, severity: warning.severity)
        case .freeReached, .dailyReached, .weeklyReached, .weeklyReachedDegraded:
            return .alert
        }
    }

    private static func title(for warning: DuckAiUsageWarning) -> String {
        switch warning.message {
        case .approaching:
            switch warning.window {
            case .daily: return String(format: UserText.utiDuckAIWarningsDailyUsageTitle, warning.percent)
            case .weekly: return String(format: UserText.utiDuckAIWarningsWeeklyUsageTitle, warning.percent)
            }
        case .dailyReached:
            return UserText.utiDuckAIWarningsDailyLimitReached
        case .weeklyReached:
            return UserText.utiDuckAIWarningsWeeklyLimitReached
        case .weeklyReachedDegraded:
            return UserText.utiDuckAIWarningsAdvancedModelsLimitReached
        case .freeReached:
            // One id whichever window ran out, so the window picks the noun.
            switch warning.window {
            case .daily: return UserText.utiDuckAIWarningsDailyLimitReached
            case .weekly: return UserText.utiDuckAIWarningsWeeklyLimitReached
            }
        }
    }

    private static func primaryAction(for warning: DuckAiUsageWarning, allowsSubscriptionUpsell: Bool) -> UTIFooterMessage.PrimaryAction? {
        if case .tryForFree = warning.action, !allowsSubscriptionUpsell { return nil }
        guard let title = actionTitle(for: warning.action) else { return nil }
        return UTIFooterMessage.PrimaryAction(title: title)
    }

    /// `nil` hides the button, which is also how a switch with nothing to switch to renders.
    private static func actionTitle(for action: DuckAiUsageAction?) -> String? {
        switch action {
        case .none:
            return nil
        case .switchToModel, .switchToFreeModel:
            return UserText.utiDuckAIWarningsSwitch
        case .tryForFree(let isTrialEligible):
            return isTrialEligible ? UserText.utiDuckAIWarningsTryForFree : UserText.utiDuckAIWarningsSubscribe
        case .startUsingWeeklyLimit:
            return UserText.utiDuckAIWarningsStartUsingWeeklyLimit
        }
    }
}

/// Writes character counts in the locale's digits without grouping separators, as the design writes them (16000, not 16,000).
enum PromptLengthText {
    static func number(_ value: Int, locale: Locale = .current) -> String {
        value.formatted(.number.grouping(.never).locale(locale))
    }

    /// Fills a `%1$d`/`%2$d` format with the count and the limit.
    static func format(_ format: String, _ count: Int, _ limit: Int, locale: Locale = .current) -> String {
        let objectFormat = positional(format).replacingOccurrences(of: "%1$d", with: "%1$@").replacingOccurrences(of: "%2$d", with: "%2$@")
        return String(format: objectFormat, number(count, locale: locale), number(limit, locale: locale))
    }

    /// A translation may use plain `%d`s; numbers them in order so the first is the count and the second the limit.
    static func positional(_ format: String) -> String {
        var result = format
        for index in 1...2 {
            guard let range = result.range(of: "(?<!%)%d", options: .regularExpression) else { break }
            result.replaceSubrange(range, with: "%\(index)$d")
        }
        return result
    }
}
