//
//  WKWebExtension+DisabledToolbarIcon.swift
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

#if os(macOS)
import AppKit
import WebKit

@available(macOS 15.4, *)
public extension WKWebExtension {

    /// The icon to show for a disabled extension, at the same size as its enabled icon.
    ///
    /// A disabled extension can't set its icon, so we use one from its manifest, where icons are labeled by pixel size.
    /// WebKit trusts those labels: a 16pt icon on a Retina screen needs 32px, so it skips the icon labeled "16".
    /// But 1Password labels its 32px icon "16", so WebKit returns its padded "48" icon instead, which looks smaller.
    /// Asking for half the size too lets us find that icon, and we keep the smallest one that is sharp enough.
    func disabledToolbarIcon(for size: NSSize, screenScale: CGFloat) -> NSImage? {
        let requiredPixelWidth = Int((size.width * screenScale).rounded(.up))
        let halfSize = NSSize(width: size.width / 2, height: size.height / 2)
        let candidates = [actionIcon(for: halfSize), actionIcon(for: size)].compactMap { $0 }
        let sharpCandidates = candidates.filter { $0.pixelWidth >= requiredPixelWidth }

        guard let smallestSharpIcon = sharpCandidates.min(by: { $0.pixelWidth < $1.pixelWidth }) else {
            return actionIcon(for: size) ?? icon(for: size)
        }

        smallestSharpIcon.size = size
        return smallestSharpIcon
    }
}

private extension NSImage {

    /// The width in pixels of the bitmap drawn at the image's size.
    var pixelWidth: Int {
        cgImage(forProposedRect: nil, context: nil, hints: nil)?.width ?? 0
    }
}
#endif
