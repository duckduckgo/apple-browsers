//
//  UIViewLayoutIfNeededInWindowTests.swift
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

@MainActor
@Suite("UIView.layoutIfNeededInWindow")
struct UIViewLayoutIfNeededInWindowTests {

    @available(iOS 16, macOS 13, *)
    @Test("A view outside a window is not laid out synchronously", .timeLimit(.minutes(1)))
    func viewOutsideWindowDefersLayout() {
        let view = LayoutCountingView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        view.setNeedsLayout()

        view.layoutIfNeededInWindow()

        #expect(view.layoutCount == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A view outside a window is laid out once it needs layout in a window", .timeLimit(.minutes(1)))
    func viewOutsideWindowIsLaidOutAfterJoiningWindow() {
        let view = LayoutCountingView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        view.layoutIfNeededInWindow()

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        window.addSubview(view)
        view.layoutIfNeeded()

        #expect(view.layoutCount > 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A view in a window is laid out synchronously", .timeLimit(.minutes(1)))
    func viewInWindowLaysOutImmediately() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        let view = LayoutCountingView(frame: window.bounds)
        window.addSubview(view)
        view.layoutIfNeeded()
        view.layoutCount = 0
        view.setNeedsLayout()

        view.layoutIfNeededInWindow()

        #expect(view.layoutCount == 1)
    }
}

private final class LayoutCountingView: UIView {
    var layoutCount = 0

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutCount += 1
    }
}
