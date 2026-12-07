//
//  TabSidebarReorder.swift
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

import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

extension UTType {
    /// A dragged sidebar row; private, so its tab ID never drops into text fields or other apps.
    static let tabSidebarItem = UTType(exportedAs: "com.duckduckgo.tab-sidebar.item")
}

extension NSItemProvider {
    /// Carries a sidebar row's ID under the private drag type only.
    static func tabSidebarItem(_ id: TabSidebarItem.ID) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.tabSidebarItem.identifier, visibility: .all) { completion in
            completion(Data(id.utf8), nil)
            return nil
        }
        return provider
    }
}

/// Drop geometry from measured row frames, so rows of any height reorder correctly.
enum TabSidebarReorder {

    /// Insertion gap (0...rowCount) for a drop at `y`. `rowFrames` maps row index to frame and may omit rows a lazy stack hasn't laid out.
    static func insertionGap(atY y: CGFloat, rowFrames: [Int: CGRect], rowCount: Int) -> Int {
        let known = rowFrames.filter { $0.key >= 0 && $0.key < rowCount }.sorted { $0.key < $1.key }
        guard let last = known.last else { return rowCount }
        return known.first { y < $0.value.midY }?.key ?? last.key + 1
    }

    /// The moved row's index after removal and reinsertion at `gap`, or nil when the drop changes nothing.
    static func destinationIndex(movingFrom source: Int, toGap gap: Int, count: Int) -> Int? {
        guard source >= 0, source < count else { return nil }
        let clamped = min(max(gap, 0), count)
        let destination = clamped > source ? clamped - 1 : clamped
        return destination == source ? nil : destination
    }

    /// Centre line of the insertion indicator for `gap`, halfway into the spacing between rows.
    static func indicatorY(forGap gap: Int, rowFrames: [Int: CGRect], spacing: CGFloat) -> CGFloat? {
        if let below = rowFrames[gap] {
            return below.minY - spacing / 2
        }
        if let above = rowFrames[gap - 1] {
            return above.maxY + spacing / 2
        }
        return nil
    }
}

struct TabSidebarRowFramesKey: PreferenceKey {
    static var defaultValue: [TabSidebarItem.ID: CGRect] = [:]

    static func reduce(value: inout [TabSidebarItem.ID: CGRect], nextValue: () -> [TabSidebarItem.ID: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

struct TabSidebarDropDelegate: DropDelegate {
    let model: TabSidebarModel
    /// The section this drop target reorders; drags from the other section are refused.
    let items: [TabSidebarItem]
    let rowFrames: [TabSidebarItem.ID: CGRect]
    @Binding var draggingID: TabSidebarItem.ID?
    @Binding var gap: Int?

    func validateDrop(info: DropInfo) -> Bool {
        draggedItemID() != nil
    }

    func dropEntered(info: DropInfo) {
        gap = insertionGap(at: info.location)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        gap = insertionGap(at: info.location)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        gap = nil
    }

    func performDrop(info: DropInfo) -> Bool {
        defer {
            gap = nil
            draggingID = nil
        }
        guard let draggedID = draggedItemID() else { return false }
        model.drop(draggedID, atGap: insertionGap(at: info.location))
        return true
    }

    /// The row being dragged, if this drag is that row's.
    private func draggedItemID() -> TabSidebarItem.ID? {
        guard let draggingID, items.contains(where: { $0.id == draggingID }) else { return nil }
#if os(macOS)
        // A drag released outside the sidebar leaves draggingID set; trust it only while it's the drag in flight.
        let type = NSPasteboard.PasteboardType(UTType.tabSidebarItem.identifier)
        guard NSPasteboard(name: .drag).data(forType: type) == Data(draggingID.utf8) else {
            self.draggingID = nil
            return nil
        }
#endif
        return draggingID
    }

    private func insertionGap(at location: CGPoint) -> Int {
        TabSidebarReorder.insertionGap(atY: location.y, rowFrames: indexedFrames(), rowCount: items.count)
    }

    private func indexedFrames() -> [Int: CGRect] {
        Self.indexedFrames(rowFrames, tabs: items)
    }

    static func indexedFrames(_ frames: [TabSidebarItem.ID: CGRect], tabs: [TabSidebarItem]) -> [Int: CGRect] {
        var result: [Int: CGRect] = [:]
        for (index, tab) in tabs.enumerated() {
            if let frame = frames[tab.id] {
                result[index] = frame
            }
        }
        return result
    }
}
