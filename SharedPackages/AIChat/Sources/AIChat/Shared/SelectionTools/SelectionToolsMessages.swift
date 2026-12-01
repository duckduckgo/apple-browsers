//
//  SelectionToolsMessages.swift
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

/// The notifications the content-scope-scripts `selectionTools` feature sends.
/// See `injected/docs/selection-tools.md` in content-scope-scripts.
public enum SelectionToolsMessage: String, CaseIterable {
    case selectionChanged
    case selectionMoved
    case selectionCleared
    case contextMenuOpened

    public static let featureName = "selectionTools"
    /// The subscription native pushes a `SelectionToolsPageConfig` to.
    public static let configChanged = "selectionToolsConfigChanged"
}

/// What the selection tools may do, everywhere or on one page.
public enum SelectionToolsAvailability: Equatable, Sendable {
    /// The flag or Duck.ai is off, or the page is one of DuckDuckGo's own.
    case unavailable
    /// The user hid the toolbar; the context menu's Duck.ai items still use the page's reports.
    case contextMenuOnly
    case toolbar

    public var pageConfig: SelectionToolsPageConfig {
        SelectionToolsPageConfig(self)
    }
}

/// What a page hears of the availability. The actions stay native's.
public struct SelectionToolsPageConfig: Encodable, Equatable, Sendable {
    public let enabled: Bool
    public let showToolbar: Bool

    init(_ availability: SelectionToolsAvailability) {
        enabled = availability != .unavailable
        showToolbar = availability == .toolbar
    }
}

/// A rectangle in CSS pixels of the page's viewport.
public struct SelectionRect: Decodable, Equatable, Sendable {
    public let left: Double
    public let top: Double
    public let right: Double
    public let bottom: Double

    public init(left: Double, top: Double, right: Double, bottom: Double) {
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
    }

    /// Whether the page sent a rectangle that can be placed: finite, and not inside out.
    public var isValid: Bool {
        [left, top, right, bottom].allSatisfy(\.isFinite) && right >= left && bottom >= top
    }
}

/// The page's report of a selection, for `selectionChanged` and `contextMenuOpened`.
///
/// The page script shares the page's world, so every field is checked here: anything malformed reads as missing.
public struct SelectionReport: Decodable, Equatable, Sendable {
    /// Empty when a context menu opened without a selection.
    public let text: String
    public let editable: Bool
    public let selectionType: SelectionType?
    /// A primary language subtag, so only a language tag gets through to Translate.
    public let language: String?
    /// Missing when no toolbar would show for the selection.
    public let rect: SelectionRect?
    public let devicePixelRatio: Double?
    /// Only on `contextMenuOpened`.
    public let selectedTextKey: String?

    private enum CodingKeys: String, CodingKey {
        case text, editable, selectionType, language, rect, devicePixelRatio, selectedTextKey
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
        editable = try container.decodeIfPresent(Bool.self, forKey: .editable) ?? false
        selectionType = try container.decodeIfPresent(String.self, forKey: .selectionType).flatMap(SelectionType.init(parsing:))
        language = SelectionActionRanking.primaryLanguage(try container.decodeIfPresent(String.self, forKey: .language))
        rect = try container.decodeIfPresent(SelectionRect.self, forKey: .rect).flatMap { $0.isValid ? $0 : nil }
        devicePixelRatio = try container.decodeIfPresent(Double.self, forKey: .devicePixelRatio).flatMap(Self.validScale)
        selectedTextKey = try container.decodeIfPresent(String.self, forKey: .selectedTextKey).flatMap { SelectedTextKey.isWellFormed($0) ? $0 : nil }
    }

    /// The page's device pixels per CSS pixel, which takes in both zoom and display scale.
    static func validScale(_ value: Double) -> Double? {
        value.isFinite && value > 0 ? value : nil
    }
}

/// The reported selection's new place after the page scrolled or resized. Decoding fails for one that can't be placed.
public struct SelectionMovedReport: Decodable, Equatable, Sendable {
    public let rect: SelectionRect
    public let devicePixelRatio: Double
    /// The page covers the selection with something of its own, such as a sticky header.
    public let occluded: Bool

    private enum CodingKeys: String, CodingKey {
        case rect, devicePixelRatio, occluded
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rect = try container.decode(SelectionRect.self, forKey: .rect)
        guard rect.isValid,
              let scale = SelectionReport.validScale(try container.decode(Double.self, forKey: .devicePixelRatio)) else {
            throw DecodingError.dataCorrupted(.init(codingPath: container.codingPath, debugDescription: "A selection that can't be placed"))
        }
        self.rect = rect
        devicePixelRatio = scale
        occluded = try container.decodeIfPresent(Bool.self, forKey: .occluded) ?? false
    }
}
