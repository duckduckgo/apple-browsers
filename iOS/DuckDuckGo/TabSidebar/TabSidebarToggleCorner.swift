//
//  TabSidebarToggleCorner.swift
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

import UIKit

/// Places the tabs sidebar's buttons in the window's corners, as Safari does. The toggle centres on the rail's favicon
/// axis, its glyph's visible top as far below the top edge as its visible side is from the leading edge. New Tab's
/// circle nests in the bottom-leading corner.
struct TabSidebarToggleCorner: Equatable {

    /// Transparent space inside the glyph's image before its visible edges.
    struct GlyphInsets: Equatable {
        var leading: CGFloat
        var top: CGFloat
    }

    /// The favicons' axis: half the rail's width from the window's leading edge.
    let centerX: CGFloat
    let glyphSize: CGFloat
    let glyphInsets: GlyphInsets

    init(compactWidth: CGFloat, glyphSize: CGFloat, glyphInsets: GlyphInsets) {
        centerX = compactWidth / 2
        self.glyphSize = glyphSize
        self.glyphInsets = glyphInsets
    }

    /// The visible glyph's distance from the window's leading edge, and the one it keeps from the top.
    var glyphGap: CGFloat {
        centerX - glyphSize / 2 + glyphInsets.leading
    }

    /// The toggle's centre below the top edge (the display's, or the status bar's bottom where one sits above).
    var centerY: CGFloat {
        glyphGap - glyphInsets.top + glyphSize / 2
    }

    /// New Tab's centre, from the window's bottom-leading corner. Concentric with a corner large enough to hold the
    /// circle with room to spare (the circle's gap to the edge is `R - r` all round); otherwise on the favicon axis,
    /// as far from the bottom as from the side.
    static func newTabButtonCenter(windowCornerRadius: CGFloat, buttonRadius: CGFloat, compactWidth: CGFloat) -> (x: CGFloat, fromBottom: CGFloat) {
        if windowCornerRadius >= buttonRadius + minimumConcentricGap {
            return (windowCornerRadius, windowCornerRadius)
        }
        let axis = compactWidth / 2
        return (axis, axis)
    }

    static let minimumConcentricGap: CGFloat = 4

    /// The address bar row's extra top padding that centres it on the toggle; negative moves it up.
    func rowPadding(rowHeight: CGFloat, rowTopAtRest: CGFloat, topEdge: CGFloat) -> CGFloat {
        topEdge + centerY - rowHeight / 2 - rowTopAtRest
    }

    /// Measures the transparent margins of an icon's image to its visible edges, in points.
    static func glyphInsets(of image: UIImage) -> GlyphInsets {
        guard let cgImage = image.cgImage else { return GlyphInsets(leading: 0, top: 0) }
        // Redrawn into a known RGBA layout: asset images come in several pixel formats.
        let width = cgImage.width
        let height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return GlyphInsets(leading: 0, top: 0) }
        // Half opacity: antialiasing's faint fringe isn't the edge the eye sees.
        func isVisible(row: Int, column: Int) -> Bool {
            pixels[(row * width + column) * 4 + 3] >= 128
        }
        let rows = 0..<height
        let columns = 0..<width
        let firstColumn = columns.first { column in rows.contains { isVisible(row: $0, column: column) } } ?? 0
        let firstRow = rows.first { row in columns.contains { isVisible(row: row, column: $0) } } ?? 0
        return GlyphInsets(leading: CGFloat(firstColumn) / image.scale, top: CGFloat(firstRow) / image.scale)
    }
}
