//
//  SnapshotColorNormalizationTests.swift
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

#if os(iOS)
import SnapshotTesting
@testable import SnapshotTestingSupport
import Testing
import UIKit

@Suite("Snapshot Color Normalization Tests")
struct SnapshotColorNormalizationTests {

    private let strategy = Snapshotting<UIImage, UIImage>.image(precision: 0.9999, perceptualPrecision: 0.98, scale: 3)

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func rawComparisonFailsForExtendedRangeRendering() throws {
        let reference = try displayP3Reference()
        let rendering = try extendedRangeRendering()

        #expect(strategy.diffing.diffV2(reference, rendering) != nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func normalizedComparisonPassesForExtendedRangeRendering() throws {
        let normalized = strategy.normalizedToSRGB
        let reference = try displayP3Reference()
        let rendering = try #require(snapshot(of: try extendedRangeRendering(), as: normalized))

        #expect(normalized.diffing.diffV2(normalized.diffing.fromData(strategy.diffing.toData(reference)), rendering) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func normalizedComparisonStillFailsForVisibleChange() throws {
        let normalized = strategy.normalizedToSRGB
        let reference = try displayP3Reference()
        let rendering = try #require(snapshot(of: try extendedRangeRendering(changedGreen: 0.2, changedSide: 10), as: normalized))

        #expect(normalized.diffing.diffV2(normalized.diffing.fromData(strategy.diffing.toData(reference)), rendering) != nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func normalizedImageIsEightBitSRGB() throws {
        let image = try extendedRangeRendering().normalizedToSRGB()
        let cgImage = try #require(image.cgImage)

        #expect(cgImage.bitsPerComponent == 8)
        #expect(cgImage.colorSpace?.name == CGColorSpace.sRGB)
        #expect(!cgImage.bitmapInfo.contains(.floatComponents))
        #expect(image.scale == 3)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func normalizedImageHasTightlyPackedRows() throws {
        let image = try extendedRangeRendering(side: 1_170).normalizedToSRGB()
        let cgImage = try #require(image.cgImage)

        #expect(cgImage.bytesPerRow == cgImage.width * 4)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func eightBitSRGBImageIsNotRedrawn() throws {
        let image = try extendedRangeRendering().normalizedToSRGB()

        #expect(image.normalizedToSRGB() === image)
    }

    private func displayP3Reference() throws -> UIImage {
        try makeImage(
            colorSpace: CGColorSpace.displayP3,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue,
            changedGreen: nil,
            changedSide: 0,
            side: 100
        )
    }

    private func extendedRangeRendering(changedGreen: CGFloat = 0.8 + 1 / 255, changedSide: Int = 1, side: Int = 100) throws -> UIImage {
        try makeImage(
            colorSpace: CGColorSpace.extendedSRGB,
            bitmapInfo: CGBitmapInfo.floatComponents.rawValue
                | CGImageByteOrderInfo.order16Little.rawValue
                | CGImageAlphaInfo.premultipliedLast.rawValue,
            changedGreen: changedGreen,
            changedSide: changedSide,
            side: side
        )
    }

    private func makeImage(colorSpace name: CFString, bitmapInfo: UInt32, changedGreen: CGFloat?, changedSide: Int, side: Int) throws -> UIImage {
        let colorSpace = try #require(CGColorSpace(name: name))
        let context = try #require(CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 16,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ))

        context.setFillColor(CGColor(srgbRed: 0.2, green: 0.8, blue: 0.3, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        if let changedGreen {
            context.setFillColor(CGColor(srgbRed: 0.2, green: changedGreen, blue: 0.3, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: changedSide, height: changedSide))
        }

        let cgImage = try #require(context.makeImage())
        return UIImage(cgImage: cgImage, scale: 3, orientation: .up)
    }

    private func snapshot(of image: UIImage, as snapshotting: Snapshotting<UIImage, UIImage>) -> UIImage? {
        var result: UIImage?
        snapshotting.snapshot(image).run { result = $0 }
        return result
    }
}
#endif
