//
//  HoverTrackingAreaTests.swift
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

import AppKit
import XCTest
@testable import DuckDuckGo_Privacy_Browser

/// AppKit delivers neither `mouseEntered` nor `mouseExited` to a tracking area added while its window is not key
/// and the cursor is inside it: the hover state must not be set from the cursor location then, or it is never reset.
/// https://app.asana.com/1/137249556945/project/1199230911884351/task/1208347387296425
@MainActor
final class HoverTrackingAreaTests: XCTestCase {

    private var window: MouseLocationTestWindow!
    private var sut: MouseOverView!

    override func setUp() {
        super.setUp()
        window = MouseLocationTestWindow()
        sut = MouseOverView(frame: window.contentView!.bounds)
        window.contentView!.addSubview(sut)
    }

    override func tearDown() {
        sut.removeFromSuperview()
        sut = nil
        window = nil
        super.tearDown()
    }

    func testWhenTrackingAreasAreUpdatedInKeyWindowWithCursorInsideThenViewIsMouseOver() {
        window.isKey = true

        sut.updateTrackingAreas()

        XCTAssertTrue(sut.isMouseOver)
    }

    /// e.g. a tab opened or dragged into a background window under the cursor
    func testWhenTrackingAreasAreUpdatedInNonKeyWindowWithCursorInsideThenViewIsNotMouseOver() {
        window.isKey = false

        sut.updateTrackingAreas()

        XCTAssertFalse(sut.isMouseOver)
    }

    func testWhenViewMovesToNonKeyWindowWithCursorInsideThenViewIsNotMouseOver() {
        window.isKey = true
        sut.updateTrackingAreas()
        XCTAssertTrue(sut.isMouseOver)

        let otherWindow = MouseLocationTestWindow()
        otherWindow.isKey = false
        otherWindow.contentView!.addSubview(sut)

        XCTAssertFalse(sut.isMouseOver)
    }

    /// `isMouseOver` delegates and observers are called on every assignment: tracking area updates (layout, scrolling…) must not
    /// notify them when the hover state doesn‘t change
    func testWhenTrackingAreasAreUpdatedWithoutHoverChangeThenDelegateIsNotNotified() {
        let delegate = MouseOverViewDelegateSpy()
        sut.delegate = delegate
        window.isKey = true
        sut.updateTrackingAreas()
        XCTAssertEqual(delegate.isMouseOverValues, [true])

        sut.updateTrackingAreas()
        sut.updateTrackingAreas()

        XCTAssertEqual(delegate.isMouseOverValues, [true])
    }

}

private final class MouseOverViewDelegateSpy: NSObject, MouseOverViewDelegate {

    private(set) var isMouseOverValues: [Bool] = []

    func mouseOverView(_ mouseOverView: MouseOverView, isMouseOver: Bool) {
        isMouseOverValues.append(isMouseOver)
    }

}

/// Reports a fixed mouse location (inside its content) and a controllable key state instead of the real ones
private final class MouseLocationTestWindow: NSWindow {

    var isKey = false

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
    }

    override var isKeyWindow: Bool { isKey }
    override var mouseLocationOutsideOfEventStream: NSPoint { NSPoint(x: 100, y: 50) }

}
