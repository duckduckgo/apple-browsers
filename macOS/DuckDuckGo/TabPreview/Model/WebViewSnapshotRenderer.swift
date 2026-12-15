//
//  WebViewSnapshotRenderer.swift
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

import Common
import ConcurrencyExtensions
import Foundation
import FoundationExtensions
import os.log
import WebKit

protocol WebViewSnapshotRendering {

    @MainActor
    func renderSnapshot(webView: WKWebView, delay: TimeInterval) async -> NSImage?

}

final class WebViewSnapshotRenderer: WebViewSnapshotRendering {

    @MainActor
    func renderSnapshot(webView: WKWebView, delay: TimeInterval) async -> NSImage? {
        dispatchPrecondition(condition: .onQueue(.main))
        Logger.tabSnapshots.debug("Preview rendering started for \(String(describing: webView.url))")

        let configuration = WKSnapshotConfiguration.makePreviewSnapshotConfiguration()

        do {
            try? await Task.sleep(interval: delay)
            var image = try await webView.takeSnapshot(configuration: configuration)
            Logger.tabSnapshots.debug("Preview rendered for \(String(describing: webView.url))")

            // A tab keeps its web view transparent until it's first on screen, which a background tab may not be yet.
            // Fill in the white WebKit draws by default, or the preview shows the page over nothing.
            if webView.value(forKey: "drawsBackground") as? Bool == false {
                image = image.withOpaqueBackground(.white)
            }
            return image
        } catch {
            Logger.tabSnapshots.error("Failed to render snapshot for \(String(describing: webView.url))")
            return nil
        }
    }

}

fileprivate extension WKSnapshotConfiguration {

    static func makePreviewSnapshotConfiguration() -> WKSnapshotConfiguration {
        let configuration = WKSnapshotConfiguration()
        configuration.snapshotWidth = NSNumber(floatLiteral: TabPreviewWindowController.width)
        return configuration
    }

}

private extension NSImage {

    func withOpaqueBackground(_ color: NSColor) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            color.setFill()
            rect.fill()
            self.draw(in: rect)
            return true
        }
    }

}
