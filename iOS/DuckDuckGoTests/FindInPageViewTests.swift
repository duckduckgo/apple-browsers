//
//  FindInPageViewTests.swift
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

import XCTest
@testable import DuckDuckGo

@MainActor
final class FindInPageViewTests: XCTestCase {

    private var window: UIWindow?

    override func tearDown() {
        window?.isHidden = true
        window = nil
        super.tearDown()
    }

    func testWhenFloatingAndNoSideInsetsThenBarIsCenteredWithEqualMargins() throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("Floating find bar is iOS 26+") }

        let (host, sut) = makeFloatingSUT(size: CGSize(width: 390, height: 800), trailingInset: 0)

        XCTAssertEqual(sut.container.frame.minX, 12, accuracy: 0.01)
        XCTAssertEqual(host.bounds.width - sut.container.frame.maxX, 12, accuracy: 0.01)
    }

    func testWhenFloatingHostHasTrailingSafeAreaInsetThenBarStaysClearOfIt() throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("Floating find bar is iOS 26+") }

        let (host, sut) = makeFloatingSUT(size: CGSize(width: 466, height: 678), trailingInset: 80)
        let trailingInset = host.safeAreaInsets.right
        XCTAssertGreaterThanOrEqual(trailingInset, 80)

        XCTAssertEqual(sut.container.frame.minX, 12, accuracy: 0.01)
        XCTAssertEqual(host.bounds.width - sut.container.frame.maxX, trailingInset + 12, accuracy: 0.01)
    }

    @available(iOS 26.0, *)
    private func makeFloatingSUT(size: CGSize, trailingInset: CGFloat) -> (UIView, FindInPageView) {
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        let host = UIViewController()
        host.additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: trailingInset)
        window.rootViewController = host
        window.makeKeyAndVisible()
        self.window = window

        let sut = FindInPageView.loadFromXib()
        sut.applyFloatingUI()
        host.view.addSubview(sut)
        NSLayoutConstraint.activate([
            sut.leadingAnchor.constraint(equalTo: host.view.leadingAnchor),
            sut.trailingAnchor.constraint(equalTo: host.view.trailingAnchor),
            sut.topAnchor.constraint(equalTo: host.view.topAnchor),
            sut.bottomAnchor.constraint(equalTo: host.view.bottomAnchor)
        ])
        host.view.layoutIfNeeded()
        return (host.view, sut)
    }
}
