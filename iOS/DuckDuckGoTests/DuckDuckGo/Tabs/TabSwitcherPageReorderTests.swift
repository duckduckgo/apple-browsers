//
//  TabSwitcherPageReorderTests.swift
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

import XCTest
import UIKit
@_spi(Testing) import PixelKit
@testable import DuckDuckGo

@MainActor
final class TabSwitcherPageReorderTests: XCTestCase {

    private var model: TabsModel!
    private var pixels: PixelKitMock!
    private var previews: MockTabPreviewsSource!
    private var page: TabSwitcherPageViewController!
    private var window: UIWindow!

    override func setUp() {
        super.setUp()
        let tabs = (0..<5).map { _ in Tab(desktop: false, fireTab: false) }
        model = TabsModel(tabs: tabs, currentIndex: 0, desktop: false)
        pixels = PixelKitMock()
        previews = MockTabPreviewsSource()
        page = TabSwitcherPageViewController(browsingMode: .normal,
                                             tabsModel: model,
                                             previewsSource: previews,
                                             tabSwitcherSettings: ReorderTestTabSwitcherSettings(),
                                             trackerCountViewModel: nil,
                                             isFireModeEnabled: false,
                                             duckAIGridContentProvider: nil,
                                             duckAIVoiceSessionTracker: nil,
                                             pixelFiring: pixels)
        // In a window, so the collection view keeps its cells across run loop passes.
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = page
        window.isHidden = false
        page.view.layoutIfNeeded()
    }

    override func tearDown() {
        window.isHidden = true
        window = nil
        page = nil
        pixels = nil
        previews = nil
        model = nil
        super.tearDown()
    }

    func testWhenTabIsDroppedOnEmptySpaceAfterLastTabThenItMovesToTheEnd() throws {
        let dragged = try XCTUnwrap(model.get(tabAt: 0))
        let lastTabFrame = try frameOfTab(at: 4)

        drag(from: 0, droppingAt: nil, location: CGPoint(x: page.collectionView.bounds.maxX - 1, y: lastTabFrame.midY))

        XCTAssertIdentical(model.get(tabAt: 4), dragged)
        XCTAssertTrue(pixels.actualFireCalls.isEmpty)
    }

    func testWhenTabIsDroppedOnEmptySpaceAfterLastTabWithProposedRowThenItMovesToTheEnd() throws {
        // On device UIKit proposes the row before the last tab while the finger is over the empty slot after it.
        let dragged = try XCTUnwrap(model.get(tabAt: 2))
        let lastTabFrame = try frameOfTab(at: 4)

        drag(from: 2, droppingAt: 3, location: CGPoint(x: page.collectionView.bounds.maxX - 1, y: lastTabFrame.midY))

        XCTAssertIdentical(model.get(tabAt: 4), dragged)
        XCTAssertTrue(pixels.actualFireCalls.isEmpty)
    }

    func testWhenTabIsDroppedBelowLastTabThenItMovesToTheEnd() throws {
        let dragged = try XCTUnwrap(model.get(tabAt: 1))
        let lastTabFrame = try frameOfTab(at: 4)

        drag(from: 1, droppingAt: 4, location: CGPoint(x: lastTabFrame.midX, y: lastTabFrame.maxY + 1))

        XCTAssertIdentical(model.get(tabAt: 4), dragged)
    }

    func testWhenTabIsDroppedOnEmptySpaceAboveFirstTabThenItMovesToTheStart() throws {
        let dragged = try XCTUnwrap(model.get(tabAt: 3))
        let firstTabFrame = try frameOfTab(at: 0)

        drag(from: 3, droppingAt: nil, location: CGPoint(x: firstTabFrame.midX, y: firstTabFrame.minY - 1))

        XCTAssertIdentical(model.get(tabAt: 0), dragged)
        XCTAssertTrue(pixels.actualFireCalls.isEmpty)
    }

    func testWhenTabIsDroppedAboveFirstTabWithProposedRowThenItMovesToTheStart() throws {
        // On iPad UIKit proposes row 1 while the finger is over the tracker count header.
        let dragged = try XCTUnwrap(model.get(tabAt: 4))
        let firstTabFrame = try frameOfTab(at: 0)

        drag(from: 4, droppingAt: 1, location: CGPoint(x: firstTabFrame.midX, y: firstTabFrame.minY - 1))

        XCTAssertIdentical(model.get(tabAt: 0), dragged)
    }

    func testWhenTabIsDroppedOnAnotherTabThenItMovesThere() throws {
        let dragged = try XCTUnwrap(model.get(tabAt: 0))

        drag(from: 0, droppingAt: 3, location: try frameOfTab(at: 3).center)

        XCTAssertIdentical(model.get(tabAt: 3), dragged)
        XCTAssertTrue(pixels.actualFireCalls.isEmpty)
    }

    func testWhenCurrentTabIsMovedThenOnlyItsCellShowsAsCurrent() throws {
        let current = try XCTUnwrap(model.get(tabAt: 0))

        drag(from: 0, droppingAt: 3, location: try frameOfTab(at: 3).center)
        waitForBatchUpdates()

        XCTAssertEqual(currentCells().map(\.tab), [current])
    }

    func testWhenTabIsMovedThenNoTabIsReconfigured() throws {
        // Reconfiguring a cell during the drop shows up as a flash: a reloaded cell crossfades from its old
        // snapshot, and a deleted cell fades out over the tab that took its slot.
        let requestsBeforeDrop = previews.previewRequestCount

        drag(from: 1, droppingAt: 3, location: try frameOfTab(at: 3).center)
        waitForBatchUpdates()

        XCTAssertEqual(previews.previewRequestCount, requestsBeforeDrop)
    }

    func testWhenCellComesOnScreenThenItShowsWhetherItsTabIsCurrent() throws {
        // A cell kept off screen misses border refreshes, e.g. after a keyboard selection and a drop.
        let collectionView = page.collectionView!
        let indexPath = IndexPath(row: 0, section: 0)
        let cell = try XCTUnwrap(collectionView.cellForItem(at: indexPath) as? TabViewCell)
        cell.isCurrent = false

        page.collectionView(collectionView, willDisplay: cell, forItemAt: indexPath)

        XCTAssertTrue(cell.isCurrent)
    }

    func testWhenTabIsDroppedInItsOwnSlotThenSamePositionPixelFires() throws {
        let order = model.tabs

        drag(from: 2, droppingAt: 2, location: try frameOfTab(at: 2).center)

        XCTAssertEqual(model.tabs, order)
        XCTAssertEqual(firedOutcomes(), ["same_position"])
    }

    func testWhenTabIsDroppedInItsOwnSlotThenSelectionFollowsTheModel() throws {
        let current = try XCTUnwrap(model.get(tabAt: 3))
        model.select(tab: current)

        drag(from: 2, droppingAt: 2, location: try frameOfTab(at: 2).center)
        page.collectionView.layoutIfNeeded()

        XCTAssertEqual(page.currentSelection, 3)
        XCTAssertEqual(currentCells().map(\.tab), [current])
    }

    func testWhenTabIsDroppedWithoutProposedRowThenItStaysAndSamePositionPixelFires() throws {
        let order = model.tabs
        let firstTabFrame = try frameOfTab(at: 0)
        let secondTabFrame = try frameOfTab(at: 1)

        drag(from: 3, droppingAt: nil, location: CGPoint(x: (firstTabFrame.maxX + secondTabFrame.minX) / 2, y: firstTabFrame.midY))

        XCTAssertEqual(model.tabs, order)
        XCTAssertEqual(firedOutcomes(), ["same_position"])
    }

    func testWhenTabIsDroppedInItsOwnSlotWhileViewLagsBehindModelThenViewReloads() throws {
        // The tabs publisher reloads the view asynchronously, so it still shows 5 tabs here.
        model.insert(tab: Tab(desktop: false, fireTab: false), placement: .atEnd, selectNewTab: true)

        drag(from: 2, droppingAt: 2, location: try frameOfTab(at: 2).center)

        XCTAssertEqual(page.currentSelection, 5)
        XCTAssertEqual(page.collectionView.numberOfItems(inSection: 0), 6)
    }

    func testWhenDragEndsWithoutDropThenCancelledPixelFires() throws {
        let order = model.tabs

        drag(from: 1, droppingAt: nil, location: try frameOfTab(at: 1).center, performsDrop: false)

        XCTAssertEqual(model.tabs, order)
        XCTAssertEqual(firedOutcomes(), ["cancelled"])
    }

    // MARK: - Helpers

    private func drag(from sourceRow: Int, droppingAt destinationRow: Int?, location: CGPoint, performsDrop: Bool = true) {
        let collectionView = page.collectionView!
        let source = IndexPath(row: sourceRow, section: 0)
        let session = ReorderTestDragDropSession(locationView: collectionView, point: location)
        session.items = page.collectionView(collectionView, itemsForBeginning: session, at: source)
        page.collectionView(collectionView, dragSessionWillBegin: session)
        if performsDrop, let dragItem = session.items.first {
            let drop = ReorderTestDrop(dragItem: dragItem,
                                       source: source,
                                       destination: destinationRow.map { IndexPath(row: $0, section: 0) },
                                       session: session)
            page.collectionView(collectionView, performDropWith: drop)
        }
        page.collectionView(collectionView, dragSessionDidEnd: session)
    }

    /// The move's batch update and the border refresh finish on later run loop passes.
    /// The layout pass is what the screen would do next; it builds any cells a reload discarded.
    private func waitForBatchUpdates() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        page.collectionView.layoutIfNeeded()
    }

    private func currentCells() -> [TabViewCell] {
        page.collectionView.visibleCells.compactMap { $0 as? TabViewCell }.filter(\.isCurrent)
    }

    private func frameOfTab(at row: Int) throws -> CGRect {
        try XCTUnwrap(page.collectionView.layoutAttributesForItem(at: IndexPath(row: row, section: 0))?.frame)
    }

    private func firedOutcomes() -> [String?] {
        pixels.actualFireCalls.map {
            XCTAssertEqual($0.pixel.name, "tab-switcher_reorder_unchanged")
            XCTAssertEqual($0.frequency, .dailyAndCount)
            return $0.pixel.parameters?["outcome"]
        }
    }
}

private extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}

private final class ReorderTestTabSwitcherSettings: TabSwitcherSettings {
    var isGridViewEnabled = true
    var hasSeenNewLayout = true
    var showTrackerCountInTabSwitcher = false
    var lastTrackerCountInTabSwitcher: Int64?
}

@MainActor
private final class ReorderTestDragDropSession: NSObject, UIDragSession, UIDropSession {
    var items: [UIDragItem] = []
    var localContext: Any?
    var localDragSession: UIDragSession? { self }
    var allowsMoveOperation: Bool { true }
    var isRestrictedToDraggingApplication: Bool { true }
    var progressIndicatorStyle: UIDropSessionProgressIndicatorStyle = .none
    var progress = Progress(totalUnitCount: 0)
    private let locationView: UIView
    private let point: CGPoint

    init(locationView: UIView, point: CGPoint) {
        self.locationView = locationView
        self.point = point
    }

    func location(in view: UIView) -> CGPoint { view.convert(point, from: locationView) }
    func hasItemsConforming(toTypeIdentifiers typeIdentifiers: [String]) -> Bool { false }
    func canLoadObjects(ofClass aClass: NSItemProviderReading.Type) -> Bool { false }
    func loadObjects(ofClass aClass: NSItemProviderReading.Type, completion: @escaping ([NSItemProviderReading]) -> Void) -> Progress {
        completion([])
        return progress
    }
}

@MainActor
private final class ReorderTestDrop: NSObject, UICollectionViewDropCoordinator, UICollectionViewDropItem, UIDragAnimating {
    var items: [UICollectionViewDropItem] { [self] }
    let dragItem: UIDragItem
    let sourceIndexPath: IndexPath?
    let destinationIndexPath: IndexPath?
    let previewSize = CGSize(width: 180, height: 209)
    let proposal = UICollectionViewDropProposal(operation: .move, intent: .insertAtDestinationIndexPath)
    let session: UIDropSession

    init(dragItem: UIDragItem, source: IndexPath, destination: IndexPath?, session: UIDropSession) {
        self.dragItem = dragItem
        sourceIndexPath = source
        destinationIndexPath = destination
        self.session = session
    }

    func addAnimations(_ animations: @escaping () -> Void) { animations() }
    func addCompletion(_ completion: @escaping (UIViewAnimatingPosition) -> Void) { completion(.end) }
    func drop(_ dragItem: UIDragItem, toItemAt indexPath: IndexPath) -> UIDragAnimating { self }
    func drop(_ dragItem: UIDragItem, intoItemAt indexPath: IndexPath, rect: CGRect) -> UIDragAnimating { self }
    func drop(_ dragItem: UIDragItem, to target: UIDragPreviewTarget) -> UIDragAnimating { self }
    func drop(_ dragItem: UIDragItem, to placeholder: UICollectionViewDropPlaceholder) -> UICollectionViewDropPlaceholderContext {
        fatalError("Placeholder drops are not used by these tests")
    }
}
