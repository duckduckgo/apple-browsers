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
        useFullWidthBesideVerticalBar()
    }

    /// The vertical bar's safe area inset runs the full height of the screen, but the sheet stops below the
    /// reserved status area, so nothing covers its side and the content can use the full width.
    private func useFullWidthBesideVerticalBar() {
#if canImport(UIKit, _version: 9127.0.85)
        guard #available(iOS 27.1, *) else { return }

        var adjustment = UIEdgeInsets.zero
        if traitCollection.verticalBarEdge != .unspecified {
            // Lists get no minimum margin beside the vertical bar, so keep an inset matching the margin on the other side
            let margin = max(systemMinimumLayoutMargins.leading, systemMinimumLayoutMargins.trailing)
            let barIsOnRight = (traitCollection.verticalBarEdge == .trailing) == (traitCollection.layoutDirection == .leftToRight)
            if barIsOnRight {
                adjustment.right = min(0, margin - (view.safeAreaInsets.right - additionalSafeAreaInsets.right))
            } else {
                adjustment.left = min(0, margin - (view.safeAreaInsets.left - additionalSafeAreaInsets.left))
            }
        }

        if additionalSafeAreaInsets != adjustment {
            additionalSafeAreaInsets = adjustment
        }
#endif
    }
}
