//
//  OverlayWindowPresenterTests.swift
//  DuckDuckGoTests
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
final class OverlayWindowPresenterTests {

    @available(iOS 16.0, *)
    @Test("Revealing a passive overlay does not change the key window", .timeLimit(.minutes(1)))
    func revealPassiveWindow() {
        let mainWindow = WindowSpy()
        mainWindow.isHidden = false
        let overlayWindow = WindowSpy()
        let presenter = OverlayWindowPresenter(mainWindow: mainWindow)

        presenter.revealPassiveWindow(overlayWindow)

        #expect(!overlayWindow.isHidden)
        #expect(overlayWindow.makeKeyAndVisibleCallCount == 0)
        #expect(!mainWindow.isHidden)
        #expect(mainWindow.makeKeyAndVisibleCallCount == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The interruption cover preserves the browser's key window", .timeLimit(.minutes(1)))
    func interruptionCoverPreservesKeyWindow() {
        let mainWindow = WindowSpy()
        mainWindow.isHidden = false
        let coverWindow = WindowSpy()
        coverWindow.isHidden = true
        let presenter = OverlayWindowPresenter(mainWindow: mainWindow)

        presenter.revealAuthenticationWindow(coverWindow, mode: .interruption)
        #expect(!coverWindow.isHidden)
        #expect(coverWindow.makeKeyAndVisibleCallCount == 0)
        #expect(!mainWindow.isHidden)

        presenter.removeWindow(coverWindow)
        #expect(mainWindow.makeKeyAndVisibleCallCount == 0)
        #expect(coverWindow.isHidden)
    }

    @available(iOS 16.0, *)
    @Test("Revealing an interactive overlay makes it key and hides the main window", .timeLimit(.minutes(1)))
    func revealInteractiveWindow() {
        let mainWindow = WindowSpy()
        mainWindow.isHidden = false
        let overlayWindow = WindowSpy()
        let presenter = OverlayWindowPresenter(mainWindow: mainWindow)

        presenter.revealAuthenticationWindow(overlayWindow, mode: .interactive)

        #expect(!overlayWindow.isHidden)
        #expect(overlayWindow.makeKeyCallCount == 1)
        #expect(mainWindow.isHidden)
    }

    @available(iOS 16.0, *)
    @Test("A visible lock cover becomes interactive without being shown again", .timeLimit(.minutes(1)))
    func visibleCoverBecomesInteractive() {
        let mainWindow = WindowSpy()
        mainWindow.isHidden = false
        let coverWindow = WindowSpy()
        let presenter = OverlayWindowPresenter(mainWindow: mainWindow)
        presenter.revealAuthenticationWindow(coverWindow, mode: .locked)

        presenter.revealAuthenticationWindow(coverWindow, mode: .interactive)

        #expect(!coverWindow.isHidden)
        #expect(coverWindow.makeKeyCallCount == 1)
        #expect(coverWindow.makeKeyAndVisibleCallCount == 0)
        #expect(mainWindow.isHidden)
    }

    @available(iOS 16.0, *)
    @Test("Removing a blank snapshot does not re-key the visible main window", .timeLimit(.minutes(1)))
    func removeBlankSnapshotWindow() {
        let mainWindow = WindowSpy()
        mainWindow.isHidden = false
        let overlayWindow = WindowSpy()
        overlayWindow.isHidden = false
        let presenter = OverlayWindowPresenter(mainWindow: mainWindow)

        presenter.removeWindow(overlayWindow)

        #expect(overlayWindow.isHidden)
        #expect(mainWindow.makeKeyAndVisibleCallCount == 0)
    }

    @available(iOS 16.0, *)
    @Test("Removing an interactive overlay restores the main window when it was unhidden elsewhere", .timeLimit(.minutes(1)))
    func removeInteractiveWindow() {
        let mainWindow = WindowSpy()
        mainWindow.isHidden = false
        let overlayWindow = WindowSpy()
        let presenter = OverlayWindowPresenter(mainWindow: mainWindow, afterNextFrames: { $0() })
        presenter.revealAuthenticationWindow(overlayWindow, mode: .interactive)
        mainWindow.isHidden = false

        presenter.removeWindow(overlayWindow)

        #expect(overlayWindow.isHidden)
        #expect(mainWindow.makeKeyAndVisibleCallCount == 1)
    }

    @available(iOS 16.0, *)
    @Test("Removing an interactive overlay shows the main window before hiding the overlay", .timeLimit(.minutes(1)))
    func removeInteractiveWindowShowsMainWindowFirst() {
        let mainWindow = WindowSpy()
        let overlayWindow = WindowSpy()
        var pendingHide: (() -> Void)?
        let presenter = OverlayWindowPresenter(mainWindow: mainWindow, afterNextFrames: { pendingHide = $0 })
        presenter.revealAuthenticationWindow(overlayWindow, mode: .interactive)

        presenter.removeWindow(overlayWindow)

        #expect(!mainWindow.isHidden)
        #expect(!overlayWindow.isHidden)

        pendingHide?()

        #expect(overlayWindow.isHidden)
    }

    @available(iOS 16.0, *)
    @Test("A pending overlay hide finishes when the next overlay appears", .timeLimit(.minutes(1)))
    func pendingHideFinishesOnNextOverlay() {
        let mainWindow = WindowSpy()
        let lockWindow = WindowSpy()
        let snapshotWindow = WindowSpy()
        var pendingHide: (() -> Void)?
        let presenter = OverlayWindowPresenter(mainWindow: mainWindow, afterNextFrames: { pendingHide = $0 })
        presenter.revealAuthenticationWindow(lockWindow, mode: .interactive)
        presenter.removeWindow(lockWindow)

        presenter.revealPassiveWindow(snapshotWindow)

        #expect(lockWindow.isHidden)
        #expect(!snapshotWindow.isHidden)

        pendingHide?()

        #expect(!snapshotWindow.isHidden)
    }

}

private final class WindowSpy: UIWindow {

    private(set) var makeKeyCallCount = 0
    private(set) var makeKeyAndVisibleCallCount = 0

    override func makeKey() {
        makeKeyCallCount += 1
    }

    override func makeKeyAndVisible() {
        makeKeyAndVisibleCallCount += 1
        isHidden = false
    }

}
