//
//  WebExtensionPopupArrowColorMatcher.swift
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
import WebKit

@MainActor
protocol WebExtensionPopupArrowColorMatcherProtocol: AnyObject {
    func start(popover: NSPopover, webView: WKWebView, anchor: NSView)
    func stop()
}

/// Paints an extension popup's arrow in the colour of the popup's top edge under it.
///
/// The arrow takes the colour only when every pixel of that edge is the same opaque colour. Under a gradient,
/// an image, transparency or a failed read, it keeps the system colour. The edge is read again a few times a
/// second while the popup is open, so the arrow follows the page as it loads and changes.
@MainActor
final class WebExtensionPopupArrowColorMatcher: WebExtensionPopupArrowColorMatcherProtocol {
    private enum Constants {
        static let sampleInterval: TimeInterval = 0.25
        static let sampleSize = NSSize(width: 24, height: 2)
        static let channelTolerance = 2
    }

    private weak var popover: NSPopover?
    private weak var webView: WKWebView?
    private weak var anchor: NSView?
    private var timer: Timer?
    private var isSampling = false

    nonisolated init() {}

    func start(popover: NSPopover, webView: WKWebView, anchor: NSView) {
        stop()
        self.popover = popover
        self.webView = webView
        self.anchor = anchor
        popover.attachBackgroundView()
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: Constants.sampleInterval, repeats: true) { [weak self] _ in
            MainActor.assumeMainThread { self?.sample() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        popover?.backgroundColor = nil
        popover = nil
        webView = nil
        anchor = nil
        isSampling = false
    }

    /// The colour of the image when all of its pixels are the same opaque colour, give or take rounding.
    func uniformColor(of image: CGImage) -> NSColor? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0, let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }

        let first = Array(pixels[0..<4])
        guard first[3] == 255 else { return nil }
        for offset in stride(from: 4, to: pixels.count, by: 4) {
            for channel in 0..<4 where abs(Int(pixels[offset + channel]) - Int(first[channel])) > Constants.channelTolerance {
                return nil
            }
        }
        return NSColor(
            srgbRed: CGFloat(first[0]) / 255,
            green: CGFloat(first[1]) / 255,
            blue: CGFloat(first[2]) / 255,
            alpha: 1
        )
    }

    private func sample() {
        guard !isSampling, let popover, popover.isShown, let webView else { return }
        guard let rect = sampleRect(in: webView) else {
            popover.backgroundColor = nil
            return
        }
        isSampling = true
        let configuration = WKSnapshotConfiguration()
        configuration.rect = rect
        configuration.afterScreenUpdates = false
        webView.takeSnapshot(with: configuration) { [weak self, weak popover] image, _ in
            MainActor.assumeMainThread {
                guard let self, let popover, popover === self.popover else { return }
                self.isSampling = false
                let cgImage = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                popover.backgroundColor = cgImage.flatMap(self.uniformColor(of:))
            }
        }
    }

    /// A strip along the popup's top edge, centred under the arrow.
    private func sampleRect(in webView: WKWebView) -> NSRect? {
        guard let anchor, let anchorWindow = anchor.window, let popupWindow = webView.window else { return nil }
        let anchorMidPoint = anchor.convert(NSPoint(x: anchor.bounds.midX, y: anchor.bounds.midY), to: nil)
        let screenPoint = anchorWindow.convertPoint(toScreen: anchorMidPoint)
        let windowPoint = popupWindow.convertPoint(fromScreen: screenPoint)
        let arrowX = webView.convert(windowPoint, from: nil).x
        let size = Constants.sampleSize
        guard webView.bounds.width >= size.width, webView.bounds.height >= size.height else { return nil }
        let x = min(max(arrowX - size.width / 2, 0), webView.bounds.width - size.width)
        let y = webView.isFlipped ? 0 : webView.bounds.height - size.height
        return NSRect(origin: NSPoint(x: x, y: y), size: size)
    }
}
