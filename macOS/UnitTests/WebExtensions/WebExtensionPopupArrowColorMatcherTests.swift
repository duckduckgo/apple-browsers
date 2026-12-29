//
//  WebExtensionPopupArrowColorMatcherTests.swift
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
import XCTest
@testable import DuckDuckGo_Privacy_Browser

@MainActor
final class WebExtensionPopupArrowColorMatcherTests: XCTestCase {

    func testWhenEdgeIsOneOpaqueColorThenArrowTakesIt() throws {
        let matcher = WebExtensionPopupArrowColorMatcher()
        let image = try strip(left: (30, 30, 32, 255), right: (31, 30, 32, 255))

        let color = matcher.uniformColor(of: image)

        let rgb = try XCTUnwrap(color?.usingColorSpace(.sRGB))
        XCTAssertEqual(rgb.redComponent * 255, 30, accuracy: 0.5)
        XCTAssertEqual(rgb.greenComponent * 255, 30, accuracy: 0.5)
        XCTAssertEqual(rgb.blueComponent * 255, 32, accuracy: 0.5)
    }

    func testWhenEdgeIsMixedOrTransparentThenArrowKeepsSystemColor() throws {
        let matcher = WebExtensionPopupArrowColorMatcher()
        let twoColors = try strip(left: (30, 30, 32, 255), right: (240, 240, 240, 255))
        let transparent = try strip(left: (0, 0, 0, 0), right: (0, 0, 0, 0))

        let colors = [matcher.uniformColor(of: twoColors), matcher.uniformColor(of: transparent)]

        XCTAssertEqual(colors, [nil, nil])
    }

    /// A 24x2 image whose left half and right half are the given premultiplied RGBA colours.
    private func strip(left: (UInt8, UInt8, UInt8, UInt8), right: (UInt8, UInt8, UInt8, UInt8)) throws -> CGImage {
        let width = 24
        let height = 2
        var pixels = [UInt8]()
        for _ in 0..<height {
            for x in 0..<width {
                let color = x < width / 2 ? left : right
                pixels += [color.0, color.1, color.2, color.3]
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
        return try XCTUnwrap(CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ))
    }
}
