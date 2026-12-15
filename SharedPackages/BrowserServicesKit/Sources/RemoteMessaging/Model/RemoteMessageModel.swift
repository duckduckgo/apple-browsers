//
//  RemoteMessageModel.swift
//
//  Copyright © 2022 DuckDuckGo. All rights reserved.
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

public enum MessageTrigger: String, Codable, Sendable {
    case afterIdle = "after_idle"
}

/// Controls which messages are returned based on their `displayConditions.trigger` value.
public enum TriggerFilter: Equatable, Sendable {
    /// Matches every message regardless of trigger (used by prefetch and cleanup paths).
    case any
    /// Matches only messages that have no trigger (i.e. `displayConditions` is nil or its `trigger` is nil).
    case noTrigger
    /// Matches only messages whose trigger equals the associated value.
    case specific(MessageTrigger)

    func matches(_ trigger: MessageTrigger?) -> Bool {
        switch self {
        case .any: return true
        case .noTrigger: return trigger == nil
        case .specific(let required): return trigger == required
        }
    }
}

public struct DisplayConditions: Codable, Equatable, Sendable {
    public let trigger: MessageTrigger?
    public let dismissAfterDaysShown: Int?
    public let maxImpressions: Int?

    public init(trigger: MessageTrigger? = nil, dismissAfterDaysShown: Int? = nil, maxImpressions: Int? = nil) {
        self.trigger = trigger
        self.dismissAfterDaysShown = dismissAfterDaysShown
        self.maxImpressions = maxImpressions
    }
}

public struct RemoteMessageModel: Equatable, Codable, Sendable {

    public let id: String
    /// Specify the surface area where the message will be displayed. E.g. new tab page, dedicated tab or modal.
    public let surfaces: RemoteMessageSurfaceType
    public var content: RemoteMessageModelType?
    public let matchingRules: [Int]
    public let exclusionRules: [Int]
    public let isMetricsEnabled: Bool
    public let displayConditions: DisplayConditions?

    public init(id: String,
                surfaces: RemoteMessageSurfaceType,
                content: RemoteMessageModelType?,
                matchingRules: [Int],
                exclusionRules: [Int],
                isMetricsEnabled: Bool,
                displayConditions: DisplayConditions? = nil) {
        self.id = id
        self.surfaces = surfaces
        self.content = content
        self.matchingRules = matchingRules
        self.exclusionRules = exclusionRules
        self.isMetricsEnabled = isMetricsEnabled
        self.displayConditions = displayConditions
    }

    enum CodingKeys: CodingKey {
        case id
        case surfaces
        case content
        case matchingRules
        case exclusionRules
        case isMetricsEnabled
        case displayConditions
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.surfaces = try container.decodeIfPresent(RemoteMessageSurfaceType.self, forKey: .surfaces) ?? .newTabPage
        self.content = try container.decodeIfPresent(RemoteMessageModelType.self, forKey: .content)
        self.matchingRules = try container.decode([Int].self, forKey: .matchingRules)
        self.exclusionRules = try container.decode([Int].self, forKey: .exclusionRules)
        self.isMetricsEnabled = try container.decodeIfPresent(Bool.self, forKey: .isMetricsEnabled) ?? true
        self.displayConditions = try container.decodeIfPresent(DisplayConditions.self, forKey: .displayConditions)
    }

    mutating func localizeContent(translation: RemoteMessageResponse.JsonContentTranslation) {
        guard let content = content else {
            return
        }

        switch content {
        case .small(let titleText, let descriptionText):
            self.content = .small(titleText: translation.titleText ?? titleText,
                                  descriptionText: translation.descriptionText ?? descriptionText)
        case .medium(let titleText, let descriptionText, let placeholder, let imageUrl):
            self.content = .medium(titleText: translation.titleText ?? titleText,
                                   descriptionText: translation.descriptionText ?? descriptionText,
                                   placeholder: placeholder,
                                   imageUrl: imageUrl)
        case .bigSingleAction(let titleText, let descriptionText, let placeholder, let imageUrl, let primaryActionText, let primaryAction):
            self.content = .bigSingleAction(titleText: translation.titleText ?? titleText,
                                            descriptionText: translation.descriptionText ?? descriptionText,
                                            placeholder: placeholder,
                                            imageUrl: imageUrl,
                                            primaryActionText: translation.primaryActionText ?? primaryActionText,
                                            primaryAction: primaryAction)
        case .bigTwoAction(let titleText, let descriptionText, let placeholder, let imageUrl, let primaryActionText, let primaryAction,
                           let secondaryActionText, let secondaryAction):
            self.content = .bigTwoAction(titleText: translation.titleText ?? titleText,
                                         descriptionText: translation.descriptionText ?? descriptionText,
                                         placeholder: placeholder,
                                         imageUrl: imageUrl,
                                         primaryActionText: translation.primaryActionText ?? primaryActionText,
                                         primaryAction: primaryAction,
                                         secondaryActionText: translation.secondaryActionText ?? secondaryActionText,
                                         secondaryAction: secondaryAction)
        case .promoSingleAction(let titleText, let descriptionText, let placeholder, let imageUrl, let actionText, let action):
            self.content = .promoSingleAction(titleText: translation.titleText ?? titleText,
                                            descriptionText: translation.descriptionText ?? descriptionText,
                                            placeholder: placeholder,
                                              imageUrl: imageUrl,
                                            actionText: translation.primaryActionText ?? actionText,
                                            action: action)

        case .cardsList(let titleText, let placeholder, let imageUrl, let items, let primaryActionText, let primaryAction):

            let translatedItems: [RemoteMessageModelType.ListItem] = items.map { item in
                guard let translatedItem = translation.listItems?[item.id] else {
                    return item
                }

                let translatedItemType: RemoteMessageModelType.ListItem.ListItemType
                switch item.type {
                case let .featuredTwoLinesSingleActionItem(titleText, descriptionText, placeholderImage, imageUrl, primaryActionText, primaryAction):
                    translatedItemType = .featuredTwoLinesSingleActionItem(
                        titleText: translatedItem.titleText ?? titleText,
                        descriptionText: translatedItem.descriptionText ?? descriptionText,
                        placeholderImage: placeholderImage,
                        imageUrl: imageUrl,
                        primaryActionText: translatedItem.primaryActionText ?? primaryActionText,
                        primaryAction: primaryAction
                    )
                case let .twoLinesItem(titleText, descriptionText, placeholderImage, imageUrl, action):
                    translatedItemType = .twoLinesItem(
                        titleText: translatedItem.titleText ?? titleText,
                        descriptionText: translatedItem.descriptionText ?? descriptionText,
                        placeholderImage: placeholderImage,
                        imageUrl: imageUrl,
                        action: action
                    )
                case let .titledSection(titleText, itemIDs):
                    translatedItemType = .titledSection(
                        titleText: translatedItem.titleText ?? titleText,
                        itemIDs: itemIDs
                    )
                }

                return RemoteMessageModelType.ListItem(
                    id: item.id,
                    type: translatedItemType,
                    matchingRules: item.matchingRules,
                    exclusionRules: item.exclusionRules
                )
            }

            self.content = .cardsList(
                titleText: translation.titleText ?? titleText,
                placeholder: placeholder,
                imageUrl: imageUrl,
                items: translatedItems,
                primaryActionText: translation.primaryActionText ?? primaryActionText,
                primaryAction: primaryAction
            )
        }
    }
}

public struct RemoteMessageSurfaceType: OptionSet, Codable, Hashable, Equatable, Sendable {
    public var rawValue: Int16

    public init(rawValue: Int16) {
        self.rawValue = rawValue
    }

    /// Used to show a remote message as widgets in the browser new tab page.
    public static let newTabPage = RemoteMessageSurfaceType(rawValue: 1 << 0)
    /// Used to show a remote message in a modal prompt.
    public static let modal = RemoteMessageSurfaceType(rawValue: 1 << 1)
    /// Used to show a remote message in a dedicated tab.
    public static let dedicatedTab = RemoteMessageSurfaceType(rawValue: 1 << 2)
    /// Used to show a remote message in the tab bar of the browser.
    public static let tabBar = RemoteMessageSurfaceType(rawValue: 1 << 3)

    public static let allCases: RemoteMessageSurfaceType = [.newTabPage, .modal, .dedicatedTab, .tabBar]
}

public enum RemoteMessageModelType: Codable, Equatable, Sendable {
    case small(titleText: String,
               descriptionText: String)
    case medium(titleText: String,
                descriptionText: String,
                placeholder: RemotePlaceholder,
                imageUrl: URL?)
    case bigSingleAction(titleText: String,
                         descriptionText: String,
                         placeholder: RemotePlaceholder, imageUrl: URL?,
                         primaryActionText: String, primaryAction: RemoteAction)
    case bigTwoAction(titleText: String,
                      descriptionText: String,
                      placeholder: RemotePlaceholder,
                      imageUrl: URL?,
                      primaryActionText: String,
                      primaryAction: RemoteAction,
                      secondaryActionText: String,
                      secondaryAction: RemoteAction)
    case promoSingleAction(titleText: String,
                           descriptionText: String,
                           placeholder: RemotePlaceholder,
                           imageUrl: URL?,
                           actionText: String,
                           action: RemoteAction)
    case cardsList(titleText: String,
                   placeholder: RemotePlaceholder?,
                   imageUrl: URL?,
                   items: [ListItem],
                   primaryActionText: String,
                   primaryAction: RemoteAction)
}

extension RemoteMessageModelType {

    var listItems: [ListItem]? {
        switch self {
        case .small, .medium, .bigSingleAction, .bigTwoAction, .promoSingleAction:
            return nil
        case let .cardsList(_, _, _, items, _, _):
            return items
        }
    }

    /// Returns the remote image URL if present for this message type.
    public var imageUrl: URL? {
        switch self {
        case .small:
            return nil
        case .medium(_, _, _, let imageUrl),
             .bigSingleAction(_, _, _, let imageUrl, _, _),
             .bigTwoAction(_, _, _, let imageUrl, _, _, _, _),
             .promoSingleAction(_, _, _, let imageUrl, _, _),
             .cardsList(_, _, let imageUrl, _, _, _):
            return imageUrl
        }
    }

    /// All remote image URLs referenced by this message: the header URL plus, for
    /// `cardsList` messages, every per-item `imageUrl` in document order. Used by callers
    /// (e.g. prefetchers) that need to warm the image cache for the whole message.
    public var allImageUrls: [URL] {
        var urls: [URL] = []
        if let headerUrl = imageUrl {
            urls.append(headerUrl)
        }
        if case let .cardsList(_, _, _, items, _, _) = self {
            urls.append(contentsOf: items.compactMap(\.type.imageUrl))
        }
        return urls
    }
}

extension RemoteMessageModelType.ListItem.ListItemType {
    /// The remote image URL associated with this list item, or nil for types that don't
    /// support per-item images (`titledSection`).
    var imageUrl: URL? {
        switch self {
        case .titledSection:
            return nil
        case let .twoLinesItem(_, _, _, imageUrl, _),
             let .featuredTwoLinesSingleActionItem(_, _, _, imageUrl, _, _):
            return imageUrl
        }
    }
}

public extension RemoteMessageModelType {

    struct ListItem: Codable, Equatable, Sendable {
        public let id: String
        public let type: ListItemType
        public let matchingRules: [Int]
        public let exclusionRules: [Int]

        public init(id: String, type: ListItemType, matchingRules: [Int], exclusionRules: [Int]) {
            self.id = id
            self.type = type
            self.matchingRules = matchingRules
            self.exclusionRules = exclusionRules
        }
    }
}

public extension RemoteMessageModelType.ListItem {

    enum ListItemType: Codable, Equatable, Sendable {
        /// Represents a featured two-line card with an icon, title, description, and optional action with title.
        /// - Parameters:
        ///   - titleText: The main title of the card (required, translatable)
        ///   - descriptionText: Supporting description text (required, translatable)
        ///   - placeholderImage: Local placeholder image, shown when no remote image is available or while one loads
        ///   - imageUrl: Optional remote image URL. When present, takes precedence over `placeholderImage`
        ///   - primaryActionText: Optional title for the action triggered when the card is tapped
        ///   - primaryAction: Optional action triggered when the card is tapped
        case featuredTwoLinesSingleActionItem(titleText: String, descriptionText: String, placeholderImage: RemotePlaceholder, imageUrl: URL?, primaryActionText: String?, primaryAction: RemoteAction?)

        /// Represents a standard two-line card with an icon, title, description, and optional action.
        /// - Parameters:
        ///   - titleText: The main title of the card (required, translatable)
        ///   - descriptionText: Supporting description text (required, translatable)
        ///   - placeholderImage: Local placeholder image, shown when no remote image is available or while one loads
        ///   - imageUrl: Optional remote image URL. When present, takes precedence over `placeholderImage`
        ///   - action: Optional action triggered when the card is tapped
        case twoLinesItem(titleText: String, descriptionText: String, placeholderImage: RemotePlaceholder, imageUrl: URL?, action: RemoteAction?)

        /// Represents a section header with a title and an array of item IDs belonging to this section.
        /// - Parameters:
        ///   - titleText: The section header text (required, translatable)
        ///   - itemIDs: Array of item IDs that belong to this section. Used to determine if the section should be displayed after filtering.
        case titledSection(titleText: String, itemIDs: [String])

        var isFeaturedItem: Bool {
            switch self {
            case .featuredTwoLinesSingleActionItem:
                return true
            case .titledSection, .twoLinesItem:
                return false
            }
        }
    }

}

public enum NavigationTarget: String, Codable, Equatable, Sendable {
    case duckAISettings = "duckai.settings"
    case settings
    case settingsGeneral = "settings.general"
    case feedback
    case sync
    case importPasswords = "import.passwords"
    case appearance
    case personalInformationRemoval = "pir.main"
    case softwareUpdate
    case subscriptionSettings = "subscription.settings"
}

public enum RemoteAction: Codable, Equatable, Sendable {
    case share(value: String, title: String?)
    /// Used to open a URL from a browser tab.
    case url(value: String)
    /// Used to open a URL from an embedded web view.
    case urlInContext(value: String)
    case survey(value: String)
    case appStore
    case dismiss
    case navigation(value: NavigationTarget)
}

public enum RemotePlaceholder: String, Codable, CaseIterable, Sendable {
    case announce = "RemoteMessageAnnouncement"
    case ddgAnnounce = "RemoteMessageDDGAnnouncement"
    case criticalUpdate = "RemoteMessageCriticalAppUpdate"
    case appUpdate = "RemoteMessageAppUpdate"
    case macComputer = "RemoteMessageMacComputer"
    case newForMacAndWindows = "RemoteMessageNewForMacAndWindows"
    case macAndWindows = "RemoteMessageForMacAndWindows"
    case privacyShield = "RemoteMessagePrivacyShield"
    case aiChat = "RemoteDuckAi"
    case visualDesignUpdate = "RemoteVisualDesignUpdate"
    case imageAI = "RemoteImageAI"
    case radar = "RemoteMessageRadar"
    case radarCheckGreen = "RemoteRadar"
    case radarCheckPurple = "RemoteMessageRadarCheck"
    case keyImport = "RemoteKeyImport"
    case mobileCustomization = "RemoteMobileCustomization"
    case pir = "RemoteMessagePIR"
    case subscription = "RemoteMessageSubscription"
    case veryCriticalUpdate = "RemoteMessageVeryCriticalUpdate"
    case newTabOptions = "RemoteMessageNewTabOptions"
    case splitBarMobile = "RemoteMessageSplitBarMobile"
    case youtubeNew = "RemoteMessageYoutubeNew" // macOS only
}
