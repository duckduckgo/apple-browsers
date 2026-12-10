//
//  UTIFooterMessage.swift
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

struct CreateImageModelSwitchNotice: Equatable {

    /// What moved the model: selecting Create Image, or files shared to Ask Duck.ai that the selected model can't read.
    enum Reason: Equatable {
        case imageCreation
        case sharedFiles
    }

    let previousModelShortName: String
    let newModelShortName: String
    let previousModelHasExtraPrivacyProtections: Bool
    let newModelHasExtraPrivacyProtections: Bool
    let reason: Reason

    init(previousModel: AIChatModel, newModel: AIChatModel, reason: Reason = .imageCreation) {
        previousModelShortName = previousModel.shortName
        newModelShortName = newModel.shortName
        previousModelHasExtraPrivacyProtections = previousModel.provider == .oss
        newModelHasExtraPrivacyProtections = newModel.provider == .oss
        self.reason = reason
    }

    /// Files shared from a Zero Provider Visibility model moved the chat to one without it: a warning the user must see.
    var leavesExtraPrivacyProtections: Bool {
        reason == .sharedFiles && previousModelHasExtraPrivacyProtections && !newModelHasExtraPrivacyProtections
    }
}

struct UTIFooterItem: Equatable, Identifiable {
    enum ID: Int, CaseIterable {
        case termsConsent
        case outOfUsage
        case attachmentPrivacy
        case promptTooLong
        case voiceUnavailable
        case sharedFilesNotAttached
        case modelSwitch
        case usageWarning
        case highUsage
        case defaultModelNudge
        case multiTabPromotion

        var type: MessageType {
            switch self {
            case .termsConsent, .attachmentPrivacy: return .required(blocksSend: false)
            case .outOfUsage: return .required(blocksSend: true)
            case .promptTooLong: return .error(.persistent)
            case .voiceUnavailable, .sharedFilesNotAttached: return .error(.temporary)
            case .modelSwitch: return .action
            case .usageWarning, .highUsage, .defaultModelNudge, .multiTabPromotion: return .informational
            }
        }
    }

    enum ErrorDuration: Equatable {
        case persistent
        case temporary
    }

    enum MessageType: Equatable {
        case required(blocksSend: Bool)
        case error(ErrorDuration)
        case action
        case informational

        var rank: Int {
            switch self {
            case .required: return 0
            case .error: return 1
            case .action: return 2
            case .informational: return 3
            }
        }
    }

    let id: ID
    let message: UTIFooterMessage
    /// The ID's type, unless this message needs a stronger one, such as a model switch that leaves Zero Provider Visibility.
    let type: MessageType

    init(id: ID, message: UTIFooterMessage, type: MessageType? = nil) {
        self.id = id
        self.message = message
        self.type = type ?? id.type
    }

    static func visible(from items: [Self], isEditing: Bool) -> [Self] {
        visible(from: items, isEditing: isEditing, type: \.type)
    }

    static func visible(from items: [Self], isEditing: Bool, type: (Self) -> MessageType) -> [Self] {
        let ordered = items.sorted { (type($0).rank, $0.id.rawValue) < (type($1).rank, $1.id.rawValue) }
        let blocksSend = ordered.contains { type($0) == .required(blocksSend: true) }
        let persistentError = blocksSend ? nil : ordered.first { type($0) == .error(.persistent) }
        if let persistentError { return [persistentError] }
        guard !isEditing else { return [] }
        let required = ordered.filter { if case .required = type($0) { true } else { false } }
        guard !required.isEmpty else { return Array(ordered.prefix(1)) }
        // A required model switch is a privacy warning, so it shows even when two other required cards already do.
        return Array(required.prefix(2)) + required.dropFirst(2).filter { $0.id == .modelSwitch }
    }
}

struct UTIFooterMessage: Equatable {

    enum Icon: Equatable {
        case none
        case usageRing(progress: Double, severity: DuckAiUsageSeverity)
        case alert
        case info
        case modelSwitch
        case shield
        case gift
    }

    struct TitleFormatting: Equatable {
        let emphasizedText: String
        let attachmentPlaceholder: String
        let attachmentAccessibilityLabel: String
    }

    /// `.error` sets the title in the subtitle's size and in red, so it reads as the error line above its explanation.
    enum TitleStyle: Equatable {
        case standard
        case error
    }

    struct PrimaryAction: Equatable {
        let title: String
    }

    /// A tappable run within `title`. The card styles this substring and reports taps on it.
    struct Link: Equatable {
        let text: String
        let url: URL
    }

    let icon: Icon
    let title: String
    let subtitle: String?
    let primaryAction: PrimaryAction?
    let isDismissible: Bool
    let link: Link?
    let titleFormatting: TitleFormatting?
    let titleStyle: TitleStyle

    init(icon: Icon,
         title: String,
         subtitle: String?,
         primaryAction: PrimaryAction?,
         isDismissible: Bool,
         link: Link? = nil,
         titleFormatting: TitleFormatting? = nil,
         titleStyle: TitleStyle = .standard) {
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.primaryAction = primaryAction
        self.isDismissible = isDismissible
        self.link = link
        self.titleFormatting = titleFormatting
        self.titleStyle = titleStyle
    }
}

/// Localizes the interval the shared resolver already bucketed, so "Resets in" reads as
/// "2 days" rather than the module's unlocalized "2d".
struct UTIFooterResetDescriber {

    private let formatter: DateComponentsFormatter

    init(locale: Locale = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        let formatter = DateComponentsFormatter()
        formatter.calendar = calendar
        formatter.unitsStyle = .full
        formatter.allowedUnits = [.day, .hour]
        formatter.maximumUnitCount = 1
        self.formatter = formatter
    }

    /// Whole days or whole hours only: the interval arrives already rounded up, and web never
    /// counts a reset down in minutes.
    func describe(_ interval: DuckAiUsageResetInterval) -> String {
        switch interval {
        case .days(let days):
            return formatter.string(from: TimeInterval(max(1, days)) * Constants.secondsPerDay) ?? ""
        case .hours(let hours):
            return formatter.string(from: TimeInterval(max(1, hours)) * Constants.secondsPerHour) ?? ""
        }
    }

    private enum Constants {
        static let secondsPerHour: TimeInterval = 60 * 60
        static let secondsPerDay: TimeInterval = 24 * 60 * 60
    }
}
