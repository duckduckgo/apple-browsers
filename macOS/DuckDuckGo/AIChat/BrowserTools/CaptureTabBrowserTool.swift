//
//  CaptureTabBrowserTool.swift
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
import AppKit
import os.log
import WebKit

/// The on-screen web view a page-control tool acts on. Page control is native input, so the tab has to be the one
/// the window shows.
@MainActor
enum BrowserToolPageControlTarget {

    static func resolve(arguments: JSONValue?,
                        context: BrowserToolCallContext,
                        in windowControllersManager: WindowControllersManagerProtocol) -> Result<(tabID: TabIdentifier, webView: WKWebView), BrowserToolFailure> {
        switch BrowserToolTargetTab.resolve(tabIDArgument: arguments?["tabId"], context: context, in: windowControllersManager) {
        case .failure(let failure):
            Logger.aiChat.error("Page control: no target tab (\(failure.rawValue, privacy: .public))")
            return .failure(failure)
        case .resolved(let tabID, let collection):
            guard let tab = BrowserToolTargetTab.attachableTab(withID: tabID, in: collection) else {
                Logger.aiChat.error("Page control: the tab is not a web page the tools can act on")
                return .failure(.unavailable)
            }
            guard tab.webView.window != nil else {
                Logger.aiChat.error("Page control: the tab is not the one the window shows")
                return .failure(.unavailable)
            }
            return .success((tabID: tabID, webView: tab.webView as WKWebView))
        }
    }

    /// Maps a point in a `captureTab` image to the web view's window coordinates.
    static func windowPoint(imageX: Double, imageY: Double, scale: Double, in webView: WKWebView) -> NSPoint {
        let x = imageX * scale
        let y = imageY * scale
        let viewPoint = NSPoint(x: x, y: webView.isFlipped ? y : webView.bounds.height - y)
        return webView.convert(viewPoint, to: nil)
    }

    /// Image pixels per web view point: `captureTab` caps the image width, and `pageInput` uses the same cap.
    static func scale(for webView: WKWebView) -> Double {
        let width = webView.bounds.width
        guard width > 0 else { return 1 }
        return width / min(width, CaptureTabBrowserTool.maxImageWidth)
    }
}

/// Captures the visible part of a tab as a JPEG, so Duck.ai can see pages drawn on a canvas, such as Google Sheets.
/// `pageInput` takes its coordinates in this image's pixels.
@MainActor
final class CaptureTabBrowserTool: BrowserTool {

    static let maxImageWidth: CGFloat = 1280
    /// Leaves room under the 512 KB result limit for the JSON around the image.
    static let maxEncodedImageBytes = 450_000

    let name = ClientToolCapability.captureTab.name
    let permissionMode = BrowserToolPermissionMode.auto

    let inputSchema: JSONValue = [
        "type": "object",
        "properties": [
            "tabId": [
                "type": "string",
                "description": "Optional. Omit for the current tab. The tab must be the one the window shows."
            ]
        ]
    ]

    private let windowControllersManager: WindowControllersManagerProtocol

    init(windowControllersManager: WindowControllersManagerProtocol) {
        self.windowControllersManager = windowControllersManager
    }

    func execute(arguments: JSONValue?, context: BrowserToolCallContext) async -> BrowserToolResult {
        guard !context.isBurner else { return .failure(.unavailable) }
        let tabID: TabIdentifier
        let webView: WKWebView
        switch BrowserToolPageControlTarget.resolve(arguments: arguments, context: context, in: windowControllersManager) {
        case .failure(let failure): return .failure(failure)
        case .success(let target):
            tabID = target.tabID
            webView = target.webView
        }

        let pointWidth = min(webView.bounds.width, Self.maxImageWidth)
        guard pointWidth > 0, webView.bounds.height > 0 else {
            Logger.aiChat.error("captureTab: the web view has no size: \(webView.bounds.debugDescription, privacy: .public)")
            return .failure(.unavailable)
        }
        guard let snapshot = await Self.snapshot(of: webView, width: pointWidth) else { return .failure(.unavailable) }
        guard !Task.isCancelled else { return .failure(.cancelled) }

        let pixelWidth = Int(pointWidth.rounded())
        let pixelHeight = Int((snapshot.size.height * pointWidth / max(snapshot.size.width, 1)).rounded())
        guard let data = Self.jpeg(from: snapshot, pixelWidth: pixelWidth, pixelHeight: pixelHeight) else {
            Logger.aiChat.error("captureTab: JPEG encoding failed or stayed over the size limit at \(pixelWidth)x\(pixelHeight)")
            return .failure(.unavailable)
        }
        Logger.aiChat.debug("captureTab: \(pixelWidth)x\(pixelHeight), \(data.count) bytes of JPEG")

        return .success([
            "tabId": .string(tabID),
            "width": .int(pixelWidth),
            "height": .int(pixelHeight),
            "image": .string("data:image/jpeg;base64," + data.base64EncodedString())
        ])
    }

    /// WebKit's snapshot can fail in some window states, so a failed attempt is retried with simpler settings.
    private static func snapshot(of webView: WKWebView, width: CGFloat) async -> NSImage? {
        let attempts: [(afterScreenUpdates: Bool, width: CGFloat?)] = [(true, width), (false, width), (false, nil)]
        for attempt in attempts {
            let configuration = WKSnapshotConfiguration()
            configuration.afterScreenUpdates = attempt.afterScreenUpdates
            if let width = attempt.width {
                configuration.snapshotWidth = NSNumber(value: Double(width))
            }
            do {
                return try await webView.takeSnapshot(configuration: configuration)
            } catch {
                Logger.aiChat.error("captureTab: snapshot failed (afterScreenUpdates \(attempt.afterScreenUpdates), width \(attempt.width.map { "\($0)" } ?? "full", privacy: .public)): \(String(describing: error), privacy: .public)")
            }
        }
        return nil
    }

    /// Drawn at one pixel per snapshot point, so image coordinates scale to the web view by width alone. The bitmap is
    /// opaque: JPEG has no alpha channel.
    private static func jpeg(from image: NSImage, pixelWidth: Int, pixelHeight: Int) -> Data? {
        guard pixelWidth > 0, pixelHeight > 0,
              let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let context = CGContext(data: nil, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            Logger.aiChat.error("captureTab: can't draw the snapshot into a \(pixelWidth)x\(pixelHeight) bitmap")
            return nil
        }
        let bounds = CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight)
        context.setFillColor(NSColor.white.cgColor)
        context.fill(bounds)
        context.interpolationQuality = .high
        context.draw(source, in: bounds)
        guard let scaled = context.makeImage() else { return nil }
        let bitmap = NSBitmapImageRep(cgImage: scaled)

        // Base64 grows the bytes by a third; lower the quality until it fits.
        for quality in [0.7, 0.5, 0.35, 0.2] {
            guard let data = bitmap.representation(using: .jpeg, properties: [.compressionFactor: quality]) else { return nil }
            if data.count * 4 / 3 <= maxEncodedImageBytes { return data }
        }
        return nil
    }
}
