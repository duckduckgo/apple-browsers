//
//  AppWidthObserver.swift
//  DuckDuckGo
//
//  Copyright © 2020 DuckDuckGo. All rights reserved.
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

import Foundation
import Core
import UIKit

public class AppWidthObserver {
    
    public static let shared = AppWidthObserver()

    // mutable for testing
    var isPad = UIDevice.current.userInterfaceIdiom == .pad
    var currentWidth: CGFloat = 0
    /// The main scene's; set by `MainViewController` before it applies a new width.
    var horizontalSizeClass: UIUserInterfaceSizeClass = .unspecified
    /// Feature flag and setting together, on iPad; set by `MainViewController`.
    var prefersTabSidebar = false

    var chromeLayout: ChromeLayout {
        ChromeLayout(isPad: isPad, width: currentWidth, horizontalSizeClass: horizontalSizeClass, prefersTabSidebar: prefersTabSidebar)
    }

    public var isLargeWidth: Bool {
        chromeLayout.usesLargeWidthChrome
    }

    private init() {}

    func willResize(toWidth width: CGFloat) -> Bool {
        if width != currentWidth {
            currentWidth = width
            return true
        }

        return false
    }

}
