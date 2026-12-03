//
//  TabSidebarToggleCornerTests.swift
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

import Testing
import UIKit
@testable import DuckDuckGo

@Suite("Tab sidebar toggle corner")
struct TabSidebarToggleCornerTests {

    @available(iOS 16, macOS 13, *)
    @Test("The toggle centres on the rail's favicon axis", .timeLimit(.minutes(1)))
    func faviconAxis() {
        let corner = TabSidebarToggleCorner(compactWidth: 60, glyphSize: 24, glyphInsets: .init(leading: 2, top: 3))

        #expect(corner.centerX == 30)
        // Visible glyph from the side: 30 - 12 + 2.
        #expect(corner.glyphGap == 20)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The glyph's visible top sits as far from the top as its visible side from the edge", .timeLimit(.minutes(1)))
    func evenCorner() {
        let corner = TabSidebarToggleCorner(compactWidth: 60, glyphSize: 24, glyphInsets: .init(leading: 2, top: 3))

        let glyphVisibleTop = corner.centerY - 12 + 3
        #expect(glyphVisibleTop == corner.glyphGap)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The row's padding centres it on the toggle, measured from the top edge", .timeLimit(.minutes(1)))
    func rowPadding() {
        let corner = TabSidebarToggleCorner(compactWidth: 60, glyphSize: 24, glyphInsets: .init(leading: 0, top: 0))

        // Toggle centre at 30 below the edge; a 60pt row resting at the edge has its centre there already.
        #expect(corner.rowPadding(rowHeight: 60, rowTopAtRest: 0, topEdge: 0) == 0)
        // Below a 24pt status bar, a 52pt row resting under it moves down 4.
        #expect(corner.rowPadding(rowHeight: 52, rowTopAtRest: 24, topEdge: 24) == 4)
        // A row resting lower than it needs to moves up.
        #expect(corner.rowPadding(rowHeight: 52, rowTopAtRest: 20, topEdge: 0) == -16)
    }

    @available(iOS 16, macOS 13, *)
    @Test("New Tab nests concentrically in a large window corner", .timeLimit(.minutes(1)))
    func newTabConcentric() {
        let center = TabSidebarToggleCorner.newTabButtonCenter(windowCornerRadius: 55, buttonRadius: 22, compactWidth: 60)

        // The circle keeps R - r = 33 from both edges, all round the curve.
        #expect(center.x == 55)
        #expect(center.fromBottom == 55)
    }

    @available(iOS 16, macOS 13, *)
    @Test("New Tab stays on the favicon axis in a small window corner", .timeLimit(.minutes(1)))
    func newTabSmallCorner() {
        // 25 < 22 + 4: too tight to nest.
        let center = TabSidebarToggleCorner.newTabButtonCenter(windowCornerRadius: 25, buttonRadius: 22, compactWidth: 60)

        // Axis at 30: the circle is 8 from the side and 8 from the bottom.
        #expect(center.x == 30)
        #expect(center.fromBottom == 30)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Measures an icon's margins to its visible edges", .timeLimit(.minutes(1)))
    func measuresGlyph() {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24), format: format).image { context in
            // An antialiasing fringe, which doesn't count as the visible edge.
            UIColor.black.withAlphaComponent(0.2).setFill()
            context.fill(CGRect(x: 1, y: 2, width: 22, height: 20))
            UIColor.black.setFill()
            context.fill(CGRect(x: 2, y: 3, width: 20, height: 18))
        }

        #expect(TabSidebarToggleCorner.glyphInsets(of: image) == .init(leading: 2, top: 3))
    }
}
