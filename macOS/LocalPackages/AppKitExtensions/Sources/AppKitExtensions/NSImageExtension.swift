//
//  NSImageExtension.swift
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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
import Common
import FoundationExtensions

extension NSImage {

    public func pngData() -> Data? {
        guard let tiffRepresentation = self.tiffRepresentation,
              let bitmapImage = NSBitmapImageRep(data: tiffRepresentation) else {
            return nil
        }

        return bitmapImage.representation(using: .png, properties: [:])
    }

    public func jpegData() -> Data? {
        guard let tiffData = self.tiffRepresentation,
              let bitmapImage = NSBitmapImageRep(data: tiffData) else {
            return nil
        }

        return bitmapImage.representation(using: .jpeg, properties: [:])
    }

    /**
     * This function calculates image brightness using relative luminance formula.
     *
     * The image is downsammpled to 1x1 pixel, and that pixel's luminance is computed.

     * > Related links:
     * [Tech Design](https://app.asana.com/0/481882893211075/1208090992610433/f)
     */
    public func averageBrightness() -> CGFloat? {
        guard let tiffData = downsampledTo1x1Pixel()?.tiffRepresentation,
              let bitmapImage = NSBitmapImageRep(data: tiffData),
              let pixelData = bitmapImage.bitmapData else { return nil }

        return brightnessForPixel(x: 0, y: 0, in: pixelData, pixelsWide: bitmapImage.pixelsWide)
    }

    func brightnessForPixel(x: Int, y: Int, in pixelData: UnsafeMutablePointer<UInt8>, pixelsWide: Int) -> CGFloat {
        let pixelIndex = (y * pixelsWide + x) * 4

        //
        // Consult https://www.w3.org/WAI/GL/wiki/Relative_luminance for more information
        // about relative luminance formula and gamma correction.
        //
        // Consult https://almarklein.org/gamma.html for more information about
        // sRGB vs physical colors and to see why we're not applying inverse gamma correction
        // (because sRGB is linear to human perception, while physical color is linear
        // wrt the light intensity / number of photons).
        //
        let r = CGFloat(pixelData[pixelIndex]) / 255.0
        let g = CGFloat(pixelData[pixelIndex + 1]) / 255.0
        let b = CGFloat(pixelData[pixelIndex + 2]) / 255.0

        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    func downsampledTo1x1Pixel() -> NSImage? {
        let newSize = CGSize(width: 1, height: 1)

        guard let context = CGContext(
            data: nil,
            width: Int(newSize.width),
            height: Int(newSize.height),
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        context.interpolationQuality = .high

        // Draw the original image into the context
        guard let cgImage = self.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        context.draw(cgImage, in: CGRect(origin: .zero, size: newSize))

        // Create a CGImage from the context
        guard let downsampledCGImage = context.makeImage() else {
            return nil
        }

        return NSImage(cgImage: downsampledCGImage, size: NSSize(width: 1, height: 1))
    }

    /// Creates a new image with the specified padding around all edges
    public func withPadding(_ padding: CGFloat) -> NSImage {
        return withPadding(top: padding, bottom: padding, left: padding, right: padding)
    }

    /// Creates a new image with custom padding for each edge
    public func withPadding(top: CGFloat = 0, bottom: CGFloat = 0, left: CGFloat = 0, right: CGFloat = 0) -> NSImage {
        let newSize = CGSize(
            width: self.size.width + left + right,
            height: self.size.height + top + bottom
        )

        let paddedImage = NSImage(size: newSize, flipped: false) { _ in
            self.draw(at: CGPoint(x: left, y: bottom), from: .zero, operation: .sourceOver, fraction: 1.0)
            return true
        }

        // Preserve template status
        paddedImage.isTemplate = self.isTemplate

        return paddedImage
    }

    public func resized(to size: NSSize) -> NSImage {
        let image = NSImage(size: size)
        let targetRect = NSRect(x: 0, y: 0, width: size.width, height: size.height)
        let currentRect = NSRect(x: 0, y: 0, width: self.size.width, height: self.size.height)

        image.lockFocus()
        let graphicsContext = NSGraphicsContext.current
        graphicsContext?.imageInterpolation = .high
        self.draw(in: targetRect, from: currentRect, operation: .copy, fraction: 1)
        image.unlockFocus()

        return image
    }

    public func resizedToFaviconSize() -> NSImage {
        if size.width > NSSize.faviconSize.width ||
            size.height > NSSize.faviconSize.height {
            return resized(to: .faviconSize)
        }
        return self
    }

    public func withAlpha(_ alpha: CGFloat) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            self.draw(in: rect, from: .zero, operation: .sourceOver, fraction: alpha)
            return true
        }
    }

    public func tinted(with color: NSColor) -> NSImage {
        guard let image = self.copy() as? NSImage else {
            return self
        }

        image.lockFocus()

        color.set()
        let imageRect = NSRect(origin: .zero, size: image.size)
        imageRect.fill(using: .sourceAtop)

        image.unlockFocus()

        return image
    }

    public func ciImage(with size: NSSize?) -> CIImage {
        var rect = NSRect(origin: .zero, size: size ?? self.size)
        return CIImage(cgImage: self.cgImage(forProposedRect: &rect, context: nil, hints: nil)!)
    }
}
