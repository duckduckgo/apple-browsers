//
//  TabDrop.swift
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

import AppKit

/// How the tab bar and the tab sidebar read a drop, and when a dragged tab leaves for a new window.
enum TabDrop {

    enum Payload: Equatable {
        /// A link or a file.
        case url(URL)
        case text
        /// A tab dragged within the app.
        case tab
    }

    /// A link or file first, then text, then a tab.
    static func payload(of info: NSDraggingInfo) -> Payload? {
        let pasteboard = info.draggingPasteboard
        if let url = pasteboard.url {
            return .url(url)
        }
        if pasteboard.availableType(from: [.string]) != nil {
            return .text
        }
        if carriesTab(pasteboard), case .private = info.draggingSourceOperationMask {
            return .tab
        }
        return nil
    }

    static func carriesTab(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.types == [TabBarViewItemPasteboardWriter.utiInternalType]
    }

    static let edgeDistance: CGFloat = 10
    static let farDistance: CGFloat = 100

    /// Dropped more than `edgeDistance` past one of `edges`, or more than `farDistance` from `frame`.
    static func opensNewWindow(droppedAt point: NSPoint, outside frame: NSRect, pastEdges edges: [NSRectEdge]) -> Bool {
        let isPastEdge = edges.contains { edge in
            switch edge {
            case .minX: point.x < frame.minX - edgeDistance
            case .maxX: point.x > frame.maxX + edgeDistance
            case .minY: point.y < frame.minY - edgeDistance
            case .maxY: point.y > frame.maxY + edgeDistance
            @unknown default: false
            }
        }
        return isPastEdge || !point.isNearRect(frame, allowedDistance: farDistance)
    }
}
