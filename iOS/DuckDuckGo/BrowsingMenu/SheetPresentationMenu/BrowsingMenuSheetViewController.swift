//
//  BrowsingMenuSheetViewController.swift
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
import SwiftUI

final class BrowsingMenuSheetViewController: UIHostingController<BrowsingMenuSheetView> {

    override func viewDidLoad() {
        super.viewDidLoad()

        // Required for material background to become effective
        view.backgroundColor = .clear
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Lists get no minimum margin beside the vertical bar, so keep an inset matching the margin on the other side
        useFullWidthBesideVerticalBar(insetBesideBar: max(systemMinimumLayoutMargins.leading, systemMinimumLayoutMargins.trailing))
    }
}

extension UIView {

    /// The tallest a sheet can be without its top edge running under a reserved region at the top of this
    /// full-screen view, such as the status column on iPhone Duo's outer screen, which sheets don't avoid by themselves.
    func sheetHeightLimitBelowReservedRegions() -> CGFloat? {
#if canImport(UIKit, _version: 9127.0.85)
        guard #available(iOS 27.1, *) else { return nil }
        let lowestTopRegionEdge = reservedRegions(kind: .occlusion)
            .map(\.frame)
            .filter { $0.minY < bounds.midY }
            .map(\.maxY)
            .max()
        guard let lowestTopRegionEdge else { return nil }
        // The status items sit at the bottom of the region, so leave a gap rather than letting the sheet touch them
        let gapBelowRegion: CGFloat = 8
        return bounds.height - safeAreaInsets.bottom - lowestTopRegionEdge - gapBelowRegion
#else
        return nil
#endif
    }
}

extension UIViewController {

    /// The vertical bar's safe area inset runs the full height of the screen, but a sheet stops below the
    /// reserved status area, so nothing covers its side and the content can use the full width. `insetBesideBar`
    /// is the inset kept on the bar's side; nil matches the opposite edge, which keeps centred content centred.
    func useFullWidthBesideVerticalBar(insetBesideBar: CGFloat? = nil) {
#if canImport(UIKit, _version: 9127.0.85)
        guard #available(iOS 27.1, *) else { return }

        var adjustment = UIEdgeInsets.zero
        if traitCollection.verticalBarEdge != .unspecified {
            let systemLeft = view.safeAreaInsets.left - additionalSafeAreaInsets.left
            let systemRight = view.safeAreaInsets.right - additionalSafeAreaInsets.right
            let barIsOnRight = (traitCollection.verticalBarEdge == .trailing) == (traitCollection.layoutDirection == .leftToRight)
            if barIsOnRight {
                adjustment.right = min(0, (insetBesideBar ?? systemLeft) - systemRight)
            } else {
                adjustment.left = min(0, (insetBesideBar ?? systemRight) - systemLeft)
            }
        }

        if additionalSafeAreaInsets != adjustment {
            additionalSafeAreaInsets = adjustment
        }
#endif
    }
}
