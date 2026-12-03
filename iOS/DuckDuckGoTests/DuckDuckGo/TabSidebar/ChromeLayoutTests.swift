//
//  ChromeLayoutTests.swift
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

import Testing
import UIKit
@testable import DuckDuckGo

@Suite("Chrome layout")
struct ChromeLayoutTests {

    struct Case: CustomTestStringConvertible {
        let device: String
        let isPad: Bool
        let width: CGFloat
        let sizeClass: UIUserInterfaceSizeClass
        let flagOn: Bool
        let settingOn: Bool
        let expected: ChromeLayout

        var testDescription: String {
            "\(device), flag \(flagOn ? "on" : "off"), setting \(settingOn ? "on" : "off")"
        }
    }

    struct Device {
        let name: String
        let isPad: Bool
        let width: CGFloat
        let sizeClass: UIUserInterfaceSizeClass
        /// The layout this device gets today, which the sidebar must leave alone unless the flag and setting are on.
        let today: ChromeLayout
    }

    private static let devices = [
        Device(name: "iPad regular", isPad: true, width: 1032, sizeClass: .regular, today: .tabsBar),
        Device(name: "iPad compact", isPad: true, width: 375, sizeClass: .compact, today: .compact),
        Device(name: "iPhone compact", isPad: false, width: 402, sizeClass: .compact, today: .compact),
        Device(name: "iPhone regular", isPad: false, width: 1040, sizeClass: .regular, today: .compact),
    ]

    static let cases: [Case] = devices.flatMap { device in
        [(false, false), (false, true), (true, false), (true, true)].map { flagOn, settingOn in
            let sidebar = device.isPad && flagOn && settingOn && device.sizeClass == .regular
            return Case(device: device.name, isPad: device.isPad, width: device.width, sizeClass: device.sizeClass,
                        flagOn: flagOn, settingOn: settingOn, expected: sidebar ? .tabSidebar : device.today)
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("Sidebar only on iPad, where flag, setting and regular width meet", .timeLimit(.minutes(1)), arguments: cases)
    func layout(_ testCase: Case) {
        let layout = ChromeLayout(isPad: testCase.isPad,
                                  width: testCase.width,
                                  horizontalSizeClass: testCase.sizeClass,
                                  prefersTabSidebar: testCase.flagOn && testCase.settingOn)
        #expect(layout == testCase.expected)
    }

    @available(iOS 16, macOS 13, *)
    @Test("iPad switches to the phone layout below the tabs bar's minimum width", .timeLimit(.minutes(1)))
    func tabsBarMinimumWidth() {
        #expect(ChromeLayout(isPad: true, width: 678, horizontalSizeClass: .regular, prefersTabSidebar: false) == .tabsBar)
        #expect(ChromeLayout(isPad: true, width: 677, horizontalSizeClass: .regular, prefersTabSidebar: false) == .compact)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Large-width chrome everywhere but the phone layout", .timeLimit(.minutes(1)))
    func largeWidthChrome() {
        #expect(!ChromeLayout.compact.usesLargeWidthChrome)
        #expect(ChromeLayout.tabsBar.usesLargeWidthChrome)
        #expect(ChromeLayout.tabSidebar.usesLargeWidthChrome)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Regular-width iPad windows too narrow for a sidebar keep the tabs bar", .timeLimit(.minutes(1)))
    func minimumSidebarWidth() {
        #expect(ChromeLayout(isPad: true, width: 699, horizontalSizeClass: .regular, prefersTabSidebar: true) == .tabsBar)
        // iPad mini in portrait.
        #expect(ChromeLayout(isPad: true, width: 744, horizontalSizeClass: .regular, prefersTabSidebar: true) == .tabSidebar)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Narrow windows get a narrower sidebar and a tighter address bar row", .timeLimit(.minutes(1)))
    func narrowWindows() {
        // iPad mini in landscape.
        #expect(ChromeLayout.tabSidebarWidth(windowWidth: 1133) == 240)
        #expect(ChromeLayout.usesCompactTopRow(windowWidth: 1133))
        // iPad Pro 13-inch in portrait and landscape.
        #expect(ChromeLayout.tabSidebarWidth(windowWidth: 1032) == 240)
        #expect(ChromeLayout.tabSidebarWidth(windowWidth: 1376) == 280)
        #expect(!ChromeLayout.usesCompactTopRow(windowWidth: 1376))
        #expect(ChromeLayout.tabSidebarWidth(windowWidth: 1180) == 280)
    }
}
