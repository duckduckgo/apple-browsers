//
//  SelectionToolbarSelection.swift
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

/// A finished selection the page reported, with the actions native picked for it.
struct SelectionToolbarSelection: Equatable, Sendable {
    /// Without the text the user can't see; the actions run on this.
    let text: String
    let editable: Bool
    /// A primary language subtag, or `nil` when the page didn't say.
    let sourceLanguage: String?
    /// In display order. Ask isn't among them.
    let actions: [SelectionAction]
    /// In CSS pixels of the page's viewport.
    let rect: SelectionRect
    /// The page's device pixels per CSS pixel, which takes in both zoom and display scale.
    let devicePixelRatio: Double
    let maxVisibleActions: Int
    let selectionType: SelectionType?
    /// The page that reported it. The tab's URL moves on as soon as a navigation starts, while the selection stays
    /// until the new page commits.
    let pageURL: URL?
    /// The page's id for the selection, the same while it reports the same selection again. `nil` when the page sent none.
    let selectionID: Int?

    /// The same selection where the page moved it.
    func moved(to rect: SelectionRect, devicePixelRatio: Double) -> SelectionToolbarSelection {
        SelectionToolbarSelection(text: text, editable: editable, sourceLanguage: sourceLanguage, actions: actions, rect: rect,
                                  devicePixelRatio: devicePixelRatio, maxVisibleActions: maxVisibleActions, selectionType: selectionType,
                                  pageURL: pageURL, selectionID: selectionID)
    }

    /// Whether `other` would show the same toolbar, wherever it is.
    func offersSame(as other: SelectionToolbarSelection) -> Bool {
        text == other.text
            && editable == other.editable
            && sourceLanguage == other.sourceLanguage
            && actions == other.actions
            && maxVisibleActions == other.maxVisibleActions
            && selectionType == other.selectionType
    }
}

/// The selection a context menu opened on, as the page reported it, with the actions that fit it.
struct SelectionMenuActionsReport: Equatable, Sendable {
    /// Empty when the page has no selection, which leaves the menu's Duck.ai items empty.
    let text: String
    let sourceLanguage: String?
    let actions: [SelectionAction]
    let selectionType: SelectionType?
    let editable: Bool
    /// The `SelectedTextKey` of the browser's own text for the selection, which the menu pairs the report with.
    let selectedTextKey: String?
}

/// What the page reported about its selection, or what the user did with the toolbar for it.
enum SelectionToolsEvent: Equatable, Sendable {
    /// `forContextMenu`: the selection a context menu opened on. The toolbar shows for it, collapsed, once the menu closes.
    case toolbarRequested(SelectionToolbarSelection, forContextMenu: Bool)
    /// The page scrolled or resized. `occluded`: the page covers the selection, as a sticky header does.
    case moved(SelectionRect, devicePixelRatio: Double, occluded: Bool)
    case cleared
    case menuActionsReported(SelectionMenuActionsReport)
    /// The user closed the toolbar. Sent by the tab, as a pinned tab can be selected in several windows at once.
    case dismissed
}
