//
//  UnifiedToggleInputToggleViewTests.swift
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
import UIKit
@testable import DuckDuckGo

final class UnifiedToggleInputToggleViewTests: XCTestCase {

    // Track layout for the cases below: search rest-center at 50, Duck.ai rest-center at 150,
    // so the midpoint sits at 100. Velocities are pt/s.
    private let searchCenterX: CGFloat = 50
    private let duckAICenterX: CGFloat = 150
    private let midpointX: CGFloat = 100

    func testWhenDraggedPastMidpointWithoutFlickThenSnapsToFarSide() {
        let sut = UnifiedToggleInputToggleView()

        let target = sut.resolveTargetMode(indicatorCenterX: 130, midpointX: midpointX, velocityX: 0)

        XCTAssertEqual(target, .aiChat)
    }

    func testWhenDraggedShortOfMidpointWithoutFlickThenSnapsBackToNearSide() {
        let sut = UnifiedToggleInputToggleView()

        let target = sut.resolveTargetMode(indicatorCenterX: 70, midpointX: midpointX, velocityX: 0)

        XCTAssertEqual(target, .search)
    }

    func testWhenFlickedRightFastThenCommitsToAIChatEvenWhenLeftOfMidpoint() {
        let sut = UnifiedToggleInputToggleView()

        // Indicator still on the search side, but a fast rightward flick should win.
        let target = sut.resolveTargetMode(indicatorCenterX: 60, midpointX: midpointX, velocityX: 1500)

        XCTAssertEqual(target, .aiChat)
    }

    func testWhenFlickedLeftFastThenCommitsToSearchEvenWhenRightOfMidpoint() {
        let sut = UnifiedToggleInputToggleView()

        // Indicator already on the Duck.ai side, but a fast leftward flick should win.
        let target = sut.resolveTargetMode(indicatorCenterX: 140, midpointX: midpointX, velocityX: -1500)

        XCTAssertEqual(target, .search)
    }

    func testWhenFlickVelocityBelowThresholdThenUsesPositionOnly() {
        let sut = UnifiedToggleInputToggleView()

        // Right of midpoint with only a gentle leftward drift: position decides → aiChat.
        let target = sut.resolveTargetMode(indicatorCenterX: 130, midpointX: midpointX, velocityX: -50)

        XCTAssertEqual(target, .aiChat)
    }

    // MARK: - Segment titles

    func testSegmentButtonsShowTitlesInMediumScaledBodyFontAndPrimaryTextColor() throws {
        let sut = UnifiedToggleInputToggleView(frame: CGRect(x: 0, y: 0, width: 320, height: 40))
        let expectedFont = UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: 16, weight: .medium))
        let expectedColor = UIColor(designSystemColor: .textPrimary)

        let cases: [(identifier: String, title: String)] = [
            ("AddressBar.Button.Search", UserText.searchInputToggleSearchButtonTitle),
            ("AddressBar.Button.DuckAI", UserText.searchInputToggleAIChatButtonTitle),
        ]

        for (identifier, title) in cases {
            let button = try XCTUnwrap(segmentButton(identifier, in: sut), identifier)
            let attributedTitle = try XCTUnwrap(button.attributedTitle(for: .normal), identifier)
            let attributes = attributedTitle.attributes(at: 0, effectiveRange: nil)

            XCTAssertEqual(attributedTitle.string, title, identifier)
            XCTAssertEqual(attributes[.font] as? UIFont, expectedFont, identifier)
            let color = try XCTUnwrap(attributes[.foregroundColor] as? UIColor, identifier)
            for style in [UIUserInterfaceStyle.light, .dark] {
                let traits = UITraitCollection(userInterfaceStyle: style)
                XCTAssertEqual(color.resolvedColor(with: traits), expectedColor.resolvedColor(with: traits), identifier)
            }
        }
    }

    func testSegmentButtonsRenderTitleOnOneTruncatingLine() throws {
        let sut = UnifiedToggleInputToggleView(frame: CGRect(x: 0, y: 0, width: 320, height: 40))
        sut.layoutIfNeeded()

        for identifier in ["AddressBar.Button.Search", "AddressBar.Button.DuckAI"] {
            let button = try XCTUnwrap(segmentButton(identifier, in: sut), identifier)
            button.layoutIfNeeded()
            let label = try XCTUnwrap(button.titleLabel, identifier)

            XCTAssertEqual(label.text, button.attributedTitle(for: .normal)?.string, identifier)
            XCTAssertEqual(label.numberOfLines, 1, identifier)
            XCTAssertEqual(label.lineBreakMode, .byTruncatingTail, identifier)
        }
    }

    private func segmentButton(_ identifier: String, in view: UIView) -> UIButton? {
        if let button = view as? UIButton, button.accessibilityIdentifier == identifier { return button }
        for subview in view.subviews {
            if let match = segmentButton(identifier, in: subview) { return match }
        }
        return nil
    }
}
