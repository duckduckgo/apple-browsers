//
//  SelectionToolbarPlacementTests.swift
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
import Testing
@testable import DuckDuckGo_Privacy_Browser

@Suite("Selection toolbar placement")
struct SelectionToolbarPlacementTests {

    private static let toolbar = CGSize(width: 200, height: 40)
    private static let viewport = CGSize(width: 800, height: 600)

    // Device pixels per CSS pixel over device pixels per point: the page's zoom.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        (devicePixelRatio: 1.0, backingScaleFactor: 1.0, zoom: 1.0),
        (devicePixelRatio: 2.0, backingScaleFactor: 2.0, zoom: 1.0),
        (devicePixelRatio: 3.0, backingScaleFactor: 2.0, zoom: 1.5),
    ])
    func convertsCSSPixelsToPoints(devicePixelRatio: Double, backingScaleFactor: Double, zoom: Double) {
        let points = SelectionToolbarPlacement.rectInPoints(SelectionRect(left: 10, top: 20, right: 110, bottom: 40),
                                                            devicePixelRatio: devicePixelRatio, backingScaleFactor: backingScaleFactor)

        #expect(points == CGRect(x: 10 * zoom, y: 20 * zoom, width: 100 * zoom, height: 20 * zoom))
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        // Above the selection
        (selection: CGRect(x: 300, y: 320, width: 100, height: 20), expected: CGPoint(x: 300, y: 272)),
        // Below a selection at the top
        (selection: CGRect(x: 20, y: 10, width: 100, height: 20), expected: CGPoint(x: 20, y: 38)),
        // Floating near the bottom over a selection that runs past it
        (selection: CGRect(x: 500, y: 300, width: 100, height: 600), expected: CGPoint(x: 500, y: 522)),
        // Pulled back from the right edge
        (selection: CGRect(x: 700, y: 300, width: 100, height: 20), expected: CGPoint(x: 592, y: 252)),
    ])
    func placesTheToolbar(selection: CGRect, expected: CGPoint) {
        let position = SelectionToolbarPlacement.position(of: selection, toolbar: Self.toolbar, viewport: Self.viewport)

        #expect(position.topLeft == expected)
        #expect(position.isVisible)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        // Scrolled above
        CGRect(x: 10, y: -100, width: 100, height: 80),
        // Scrolled below
        CGRect(x: 10, y: 700, width: 100, height: 20),
    ])
    func hidesTheToolbar_WhileTheSelectionIsOutOfView(selection: CGRect) {
        #expect(!SelectionToolbarPlacement.position(of: selection, toolbar: Self.toolbar, viewport: Self.viewport).isVisible)
    }

    // Scrolled up until the toolbar no longer fits above it: it goes rather than jumping below the text.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        // Above, still fits
        (side: SelectionToolbarSide.above, top: CGFloat(300), expectedVisible: true, expectedTop: CGFloat(252)),
        // Above, no longer fits
        (side: .above, top: 40, expectedVisible: false, expectedTop: 8),
        // Below, kept though above fits again
        (side: .below, top: 40, expectedVisible: true, expectedTop: 68),
        // Below, no longer fits
        (side: .below, top: 560, expectedVisible: false, expectedTop: 552),
    ])
    func keepsTheSideItTook_AsThePageMovesTheSelection(side: SelectionToolbarSide, top: CGFloat, expectedVisible: Bool, expectedTop: CGFloat) {
        let position = SelectionToolbarPlacement.position(of: CGRect(x: 10, y: top, width: 100, height: 20),
                                                          toolbar: Self.toolbar, viewport: Self.viewport, keeping: side)

        #expect(position.topLeft.y == expectedTop)
        #expect(position.isVisible == expectedVisible)
        #expect(position.side == side)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        // Room above
        (top: CGFloat(300), expected: SelectionToolbarSide.above),
        // At the top
        (top: 10, expected: .below),
        // Running past the bottom
        (top: 590, expected: .overSelection),
    ])
    func picksASide_ForANewSelection(top: CGFloat, expected: SelectionToolbarSide) {
        let position = SelectionToolbarPlacement.position(of: CGRect(x: 10, y: top, width: 100, height: 20),
                                                          toolbar: Self.toolbar, viewport: Self.viewport)

        #expect(position.side == expected)
    }
}

@Suite("Selection toolbar menu placement")
struct SelectionMenuPlacementTests {

    private static let menu = CGSize(width: 240, height: 300)
    /// Screen coordinates: origin at the bottom-left, y up.
    private static let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func opensBelowTheAnchor_WhenThereIsRoom() {
        let anchor = CGRect(x: 100, y: 600, width: 120, height: 28)

        let frame = SelectionMenuPlacement.below(menu: Self.menu, anchor: anchor, offset: CGVector(dx: -3, dy: 4), in: Self.screen)

        #expect(frame == CGRect(x: 97, y: 600 - 4 - 300, width: 240, height: 300))
    }

    // Flipped, it keeps the same gap from the anchor's other edge, so it never covers the anchor.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func opensAboveTheAnchorClearOfIt_WithoutRoomBelow() {
        let anchor = CGRect(x: 100, y: 200, width: 120, height: 28)

        let frame = SelectionMenuPlacement.below(menu: Self.menu, anchor: anchor, offset: CGVector(dx: -3, dy: 4), in: Self.screen)

        #expect(frame == CGRect(x: 97, y: 228 + 4, width: 240, height: 300))
        #expect(!frame.intersects(anchor))
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func staysOnTheScreen_NearItsRightEdge() {
        let anchor = CGRect(x: 1300, y: 600, width: 120, height: 28)

        let frame = SelectionMenuPlacement.below(menu: Self.menu, anchor: anchor, offset: CGVector(dx: 0, dy: 4), in: Self.screen)

        #expect(frame.maxX == Self.screen.maxX)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func opensRightOfTheAnchor_WhenThereIsRoom() {
        let anchor = CGRect(x: 100, y: 600, width: 120, height: 30)

        let frame = SelectionMenuPlacement.beside(menu: Self.menu, anchor: anchor, offset: CGVector(dx: 5, dy: -4), in: Self.screen)

        #expect(frame == CGRect(x: 225, y: 630 + 4 - 300, width: 240, height: 300))
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func opensLeftOfTheAnchorClearOfIt_WithoutRoomOnTheRight() {
        let anchor = CGRect(x: 1250, y: 600, width: 120, height: 30)

        let frame = SelectionMenuPlacement.beside(menu: Self.menu, anchor: anchor, offset: CGVector(dx: 5, dy: -4), in: Self.screen)

        #expect(frame.maxX == anchor.minX - 5)
        #expect(!frame.intersects(anchor))
    }
}
