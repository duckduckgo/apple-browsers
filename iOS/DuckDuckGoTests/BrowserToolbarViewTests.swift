//
//  BrowserToolbarViewTests.swift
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
import SitePermissions
@testable import DuckDuckGo

final class FloatingMaterialRefreshSchedulerTests: XCTestCase {

    func testWhenRefreshesAreScheduledTogetherThenOnlyLatestRuns() {
        let scheduler = FloatingMaterialRefreshScheduler(canRefresh: { true })
        var values: [Int] = []

        for value in 0..<10 {
            scheduler.schedule { values.append(value) }
        }
        drainMainQueue()

        XCTAssertEqual(values, [9])
    }

    func testWhenSceneIsInactiveThenLatestRefreshWaitsForActivation() {
        let notificationCenter = NotificationCenter()
        var isActive = false
        let scheduler = FloatingMaterialRefreshScheduler(notificationCenter: notificationCenter, canRefresh: { isActive })
        var values: [Int] = []

        scheduler.schedule { values.append(1) }
        scheduler.schedule { values.append(2) }
        notificationCenter.post(name: UIScene.didActivateNotification, object: nil)
        drainMainQueue()
        XCTAssertTrue(values.isEmpty)

        isActive = true
        notificationCenter.post(name: UIScene.didActivateNotification, object: nil)
        notificationCenter.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        drainMainQueue()
        XCTAssertEqual(values, [2])

        notificationCenter.post(name: UIScene.didActivateNotification, object: nil)
        drainMainQueue()
        XCTAssertEqual(values, [2])
    }

    func testWhenSceneBecomesInactiveBeforeQueuedRefreshThenRefreshWaitsForActivation() {
        let notificationCenter = NotificationCenter()
        var isActive = true
        let scheduler = FloatingMaterialRefreshScheduler(notificationCenter: notificationCenter, canRefresh: { isActive })
        var refreshCount = 0
        scheduler.schedule { refreshCount += 1 }

        isActive = false
        drainMainQueue()
        XCTAssertEqual(refreshCount, 0)

        isActive = true
        notificationCenter.post(name: UIScene.didActivateNotification, object: nil)
        drainMainQueue()
        XCTAssertEqual(refreshCount, 1)
    }

    func testWhenSchedulerIsReleasedThenQueuedRefreshDoesNotRun() {
        var scheduler: FloatingMaterialRefreshScheduler? = FloatingMaterialRefreshScheduler(canRefresh: { true })
        var refreshCount = 0
        scheduler?.schedule { refreshCount += 1 }

        scheduler = nil
        drainMainQueue()

        XCTAssertEqual(refreshCount, 0)
    }

    func testWhenSynchronousRefreshIsAllowedThenItIsNotScheduled() {
        let scheduler = FloatingMaterialRefreshScheduler(canRefresh: { true })
        var refreshCount = 0

        XCTAssertFalse(scheduler.deferIfNeeded { refreshCount += 1 })
        drainMainQueue()

        XCTAssertEqual(refreshCount, 0)
    }

    func testWhenSynchronousRefreshIsDeferredThenItRunsAfterActivation() {
        let notificationCenter = NotificationCenter()
        var isActive = false
        let scheduler = FloatingMaterialRefreshScheduler(notificationCenter: notificationCenter, canRefresh: { isActive })
        var refreshCount = 0

        XCTAssertTrue(scheduler.deferIfNeeded { refreshCount += 1 })
        drainMainQueue()
        XCTAssertEqual(refreshCount, 0)

        isActive = true
        notificationCenter.post(name: UIScene.didActivateNotification, object: nil)
        drainMainQueue()

        XCTAssertEqual(refreshCount, 1)
    }

    private func drainMainQueue() {
        let drained = expectation(description: "Main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
    }
}

final class BrowserToolbarViewTests: XCTestCase {

    private let omnibarHeight: CGFloat = 60

    private final class SuperviewTrackingView: UIView {
        private(set) var superviewChangeCount = 0

        override func didMoveToSuperview() {
            super.didMoveToSuperview()
            superviewChangeCount += 1
        }
    }

    override func tearDown() {
        BrowserToolbarView.usesCompactBottomSpacing = true
        super.tearDown()
    }

    func testWhenToolbarButtonsAreUnchangedThenTheyStayAttached() throws {
        let sut = makeSUT(embeddedOmnibar: false)
        let buttons = (0..<5).map { _ in SuperviewTrackingView() }
        sut.setToolbarButtons(buttons)
        let stack = try XCTUnwrap(buttons.first?.superview as? UIStackView)

        for _ in 0..<10 {
            sut.setToolbarButtons(buttons)
        }

        XCTAssertTrue(stack.arrangedSubviews.elementsEqual(buttons, by: { $0 === $1 }))
        XCTAssertTrue(buttons.allSatisfy { $0.superviewChangeCount == 1 })
    }

    func testWhenOmnibarLayoutAndStyleChangeThenToolbarButtonsStayAttached() throws {
        let sut = makeSUT(embeddedOmnibar: false)
        let buttons = (0..<5).map { _ in SuperviewTrackingView() }
        let omnibar = UIView()
        sut.setToolbarButtons(buttons)
        let stack = try XCTUnwrap(buttons.first?.superview as? UIStackView)

        sut.prepareForOmnibarAttachment(height: omnibarHeight)
        sut.setOmnibarView(omnibar, height: omnibarHeight)
        sut.prepareForOmnibarDetachment()
        sut.applyOmnibarDetachmentPose()
        sut.setOmnibarView(nil, height: 0)
        sut.setFloatingStyleEnabled(false)
        sut.setLegacyBackgroundTransparent(true)
        sut.setFloatingStyleEnabled(true)

        XCTAssertTrue(stack.arrangedSubviews.elementsEqual(buttons, by: { $0 === $1 }))
        XCTAssertTrue(buttons.allSatisfy { $0.superviewChangeCount == 1 })
        XCTAssertEqual(stack.distribution, .equalCentering)
    }

    func testWhenToolbarButtonsAreReplacedAndReorderedThenStackMatchesNewOrder() throws {
        let sut = makeSUT(embeddedOmnibar: false)
        let original = (0..<5).map { _ in UIView() }
        sut.setToolbarButtons(original)
        let stack = try XCTUnwrap(original.first?.superview as? UIStackView)
        let replacement = UIView()
        let updated = [original[4], original[1], replacement, original[3], original[0]]

        sut.setToolbarButtons(updated)

        XCTAssertNil(original[2].superview)
        XCTAssertTrue(stack.arrangedSubviews.elementsEqual(updated, by: { $0 === $1 }))
        XCTAssertTrue(sut.arrangedToolbarButtonViews.elementsEqual(updated, by: { $0 === $1 }))

        sut.setToolbarButtons([])

        XCTAssertTrue(stack.arrangedSubviews.isEmpty)
        XCTAssertTrue(sut.arrangedToolbarButtonViews.isEmpty)
        XCTAssertTrue(updated.allSatisfy { $0.superview == nil })
    }

    func testWhenToolbarButtonWasMovedElsewhereThenItIsReattached() throws {
        let sut = makeSUT(embeddedOmnibar: false)
        let button = UIView()
        sut.setToolbarButtons([button])
        let stack = try XCTUnwrap(button.superview as? UIStackView)
        let otherContainer = UIView()
        otherContainer.addSubview(button)

        sut.setToolbarButtons([button])

        XCTAssertTrue(button.superview === stack)
        XCTAssertTrue(stack.arrangedSubviews.elementsEqual([button], by: { $0 === $1 }))
    }

    func testWhenSameOmnibarIsRefreshedThenAttachmentConstraintsAreReusedAndHeightUpdates() throws {
        let sut = makeSUT(embeddedOmnibar: false)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        sut.translatesAutoresizingMaskIntoConstraints = false
        window.addSubview(sut)
        NSLayoutConstraint.activate([
            sut.leadingAnchor.constraint(equalTo: window.leadingAnchor),
            sut.trailingAnchor.constraint(equalTo: window.trailingAnchor),
            sut.bottomAnchor.constraint(equalTo: window.bottomAnchor)
        ])
        let omnibar = SuperviewTrackingView()
        sut.setOmnibarView(omnibar, height: omnibarHeight)
        let container = try XCTUnwrap(omnibar.superview)
        let attachmentConstraints = container.constraints.filter { $0.firstItem as? UIView === omnibar }
        XCTAssertEqual(attachmentConstraints.count, 4)
        let updatedHeight = omnibarHeight + 10

        for _ in 0..<10 {
            sut.setOmnibarView(omnibar, height: updatedHeight)
        }
        window.layoutIfNeeded()

        XCTAssertEqual(omnibar.superviewChangeCount, 1)
        XCTAssertTrue(sut.isHostingOmnibarView(omnibar))
        XCTAssertTrue(attachmentConstraints.allSatisfy { $0.isActive })
        XCTAssertEqual(container.constraints.filter { $0.firstItem as? UIView === omnibar }.count, 4)
        XCTAssertEqual(omnibar.bounds.height, updatedHeight, accuracy: 0.01)
        let glass = try XCTUnwrap(firstVisualEffectView(in: sut))
        XCTAssertEqual(glass.bounds.height,
                       BrowserToolbarView.totalHeight(withOmnibarHeight: updatedHeight, isFloating: true), accuracy: 0.01)
    }

    func testWhenOmnibarIsReplacedAndDetachedThenOldViewAndConstraintsAreRemoved() throws {
        let sut = makeSUT(embeddedOmnibar: false)
        let original = UIView()
        sut.setOmnibarView(original, height: omnibarHeight)
        let container = try XCTUnwrap(original.superview)
        let originalConstraints = container.constraints.filter { $0.firstItem as? UIView === original }
        let replacement = UIView()

        sut.setOmnibarView(replacement, height: omnibarHeight)

        XCTAssertNil(original.superview)
        XCTAssertTrue(originalConstraints.allSatisfy { !$0.isActive })
        XCTAssertTrue(sut.isHostingOmnibarView(replacement))
        XCTAssertTrue(replacement.superview === container)

        sut.setOmnibarView(nil, height: 0)

        XCTAssertNil(replacement.superview)
        XCTAssertFalse(sut.isHostingOmnibarView(replacement))
        XCTAssertEqual(sut.panelHeight, BrowserToolbarView.floatingButtonsHeight)
    }

    private func makeSUT(floating: Bool = true, embeddedOmnibar: Bool = true) -> BrowserToolbarView {
        let toolbar = BrowserToolbarView(frame: CGRect(x: 0, y: 0, width: 390, height: 200))
        toolbar.setFloatingStyleEnabled(floating)
        if embeddedOmnibar {
            toolbar.setOmnibarView(UIView(), height: omnibarHeight)
        }
        toolbar.layoutIfNeeded()
        return toolbar
    }

    func testWhenOmnibarIsEmbeddedThenPanelHeightCoversBothRows() {
        let sut = makeSUT()

        XCTAssertEqual(sut.panelHeight, BrowserToolbarView.totalHeight(withOmnibarHeight: omnibarHeight, isFloating: true), accuracy: 0.01)
    }

    func testWhenNoEmbeddedOmnibarThenPanelHeightIsTheButtonsOnlyHeight() {
        let sut = makeSUT(embeddedOmnibar: false)

        XCTAssertEqual(sut.panelHeight, BrowserToolbarView.totalHeight(withOmnibarHeight: 0, isFloating: true), accuracy: 0.01)
    }

    func testWhenNotFloatingThenPanelHeightKeepsLegacyPadding() {
        let sut = makeSUT(floating: false)

        XCTAssertEqual(sut.panelHeight, BrowserToolbarView.totalHeight(withOmnibarHeight: omnibarHeight, isFloating: false), accuracy: 0.01)
    }

    // Liquid Glass draws its own shadow; handing the glass to the pill and back must not add a layer one.
    func testWhenGlassIsHandedBackThenItsLayerShadowMatchesTheRestingBar() throws {
        let sut = makeSUT()
        let glassView = try XCTUnwrap(firstVisualEffectView(in: sut))
        let restingOpacity = glassView.layer.shadowOpacity

        sut.setGlassHandedOff(true)
        XCTAssertEqual(glassView.layer.shadowOpacity, 0)
        XCTAssertNil(glassView.effect)
        sut.setGlassHandedOff(false)

        XCTAssertEqual(glassView.layer.shadowOpacity, restingOpacity)
        XCTAssertEqual(glassView.layer.shadowOpacity, Float(BrowserToolbarView.floatingShadowOpacity))
        XCTAssertNotNil(glassView.effect)
        if #available(iOS 26.0, *) {
            XCTAssertEqual(glassView.layer.shadowOpacity, 0)
        }
    }

    // The morph must not touch layout: the panel is scaled as a whole, glass and content together.
    func testWhenMorphTransformIsAppliedThenPanelIsScaledWithoutChangingItsLayout() throws {
        let sut = makeSUT()
        let glassView = try XCTUnwrap(firstVisualEffectView(in: sut))
        let panel = try XCTUnwrap(glassView.superview)
        let boundsBefore = panel.bounds
        let transform = CGAffineTransform(scaleX: 0.8, y: 0.7).concatenating(CGAffineTransform(translationX: 0, y: 20))

        sut.setMorphTransform(transform)
        sut.layoutIfNeeded()

        XCTAssertEqual(panel.bounds, boundsBefore)
        XCTAssertEqual(panel.transform.a, 0.8, accuracy: 0.001)
        XCTAssertEqual(panel.transform.d, 0.7, accuracy: 0.001)
        XCTAssertEqual(glassView.transform, .identity)

        sut.setMorphTransform(.identity)

        XCTAssertEqual(panel.transform.a, 1, accuracy: 0.001)
        XCTAssertEqual(panel.transform.d, 1, accuracy: 0.001)
    }

    func testWhenStandaloneCollapseProgressIsAppliedThenGlassScaleStaysIdentity() {
        let sut = makeSUT(embeddedOmnibar: false)

        sut.setStandaloneCollapseProgress(1, reduceMotion: false)

        func visualEffectView(in view: UIView) -> UIVisualEffectView? {
            if let view = view as? UIVisualEffectView { return view }
            return view.subviews.lazy.compactMap { visualEffectView(in: $0) }.first
        }

        guard let glass = visualEffectView(in: sut) else {
            XCTFail("Missing glass effect view")
            return
        }
        XCTAssertEqual(glass.transform.a, 1, accuracy: 0.001)
        XCTAssertEqual(glass.transform.d, 1, accuracy: 0.001)
        XCTAssertEqual(glass.transform.ty, 0, accuracy: 0.001)
    }

    func testWhenStandaloneFloatingThenIconsAreInsideGlassContentView() {
        let sut = makeSUT(embeddedOmnibar: false)
        let fire = makeToolbarButton(identifier: "Browser.Toolbar.Button.Fire", width: 44)
        sut.setToolbarButtons([fire])
        sut.layoutIfNeeded()

        var ancestor: UIView? = fire.superview
        var isInsideGlassContentView = false
        while let view = ancestor {
            if view.superview is UIVisualEffectView {
                isInsideGlassContentView = true
                break
            }
            ancestor = view.superview
        }

        XCTAssertTrue(isInsideGlassContentView)
    }

    func testWhenStandaloneGlassChangesAppearanceThenItStaysUntinted() throws {
        guard #available(iOS 26.0, *) else { return }
        let sut = makeSUT(embeddedOmnibar: false)

        sut.refreshMaterialAppearance(interfaceStyle: .dark)

        let glassView = try XCTUnwrap(firstVisualEffectView(in: sut))
        XCTAssertNil((glassView.effect as? UIGlassEffect)?.tintColor)
        XCTAssertEqual(glassView.overrideUserInterfaceStyle, .unspecified)

        sut.refreshMaterialAppearance(interfaceStyle: .light)

        XCTAssertNil((glassView.effect as? UIGlassEffect)?.tintColor)
        XCTAssertEqual(glassView.overrideUserInterfaceStyle, .unspecified)
    }

    func testWhenAnimatedMaterialRefreshKeepsSameStyleThenItReplacesEffectWithoutReplacingContent() throws {
        let sut = makeSUT(embeddedOmnibar: false)
        let fire = makeToolbarButton(identifier: "Browser.Toolbar.Button.Fire", width: 44)
        sut.setToolbarButtons([fire])
        sut.refreshMaterialAppearance(interfaceStyle: .light)
        let glassView = try XCTUnwrap(firstVisualEffectView(in: sut))
        let previousEffect = try XCTUnwrap(glassView.effect)
        let buttonSuperview = fire.superview

        sut.refreshMaterialAppearance(interfaceStyle: .light, animated: true)

        XCTAssertNotNil(glassView.effect)
        XCTAssertFalse(glassView.effect === previousEffect)
        XCTAssertTrue(firstVisualEffectView(in: sut) === glassView)
        XCTAssertTrue(fire.superview === buttonSuperview)
    }

    func testWhenStandaloneGlassUsesDarkInterfaceStyleThenItRemainsAdaptive() throws {
        guard #available(iOS 26.0, *) else { return }
        let sut = makeSUT(embeddedOmnibar: false)

        sut.refreshMaterialAppearance(interfaceStyle: .dark)

        let glassView = try XCTUnwrap(firstVisualEffectView(in: sut))
        XCTAssertEqual(glassView.overrideUserInterfaceStyle, .unspecified)
    }

    private func firstVisualEffectView(in view: UIView) -> UIVisualEffectView? {
        if let view = view as? UIVisualEffectView { return view }
        return view.subviews.lazy.compactMap { self.firstVisualEffectView(in: $0) }.first
    }

    func testWhenOmnibarIsEmbeddedThenRestingCapsuleFrameIsTheWholePanelEvenWhileMorphing() {
        let sut = makeSUT()
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        container.addSubview(sut)
        let fullHeight = BrowserToolbarView.totalHeight(withOmnibarHeight: omnibarHeight, isFloating: true)

        let heightAtRest = sut.restingCapsuleFrame(in: container).height
        sut.setMorphTransform(CGAffineTransform(scaleX: 0.5, y: 0.5))
        let heightMidMorph = sut.restingCapsuleFrame(in: container).height

        XCTAssertEqual(heightAtRest, fullHeight, accuracy: 0.01)
        XCTAssertEqual(heightMidMorph, fullHeight, accuracy: 0.01,
                       "restingCapsuleFrame must not track the live, mid-morph panel")
    }

    func testWhenNoEmbeddedOmnibarThenRestingCapsuleFrameUsesTheLiveButtonsOnlyHeight() {
        let sut = makeSUT(embeddedOmnibar: false)
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        container.addSubview(sut)

        let height = sut.restingCapsuleFrame(in: container).height

        XCTAssertEqual(height, BrowserToolbarView.floatingButtonsHeight, accuracy: 0.01)
    }

    func testWhenFloatingThenCombinedChromeHeightMatchesTheSpacingSpec() {
        // 14 top + 48 field + 6 gap + 44 buttons + 12 bottom.
        XCTAssertEqual(BrowserToolbarView.floatingEmbeddedButtonsHeight, 44)
        XCTAssertEqual(BrowserToolbarView.floatingEmbeddedTopContentPadding, 14)
        XCTAssertEqual(BrowserToolbarView.floatingEmbeddedBottomContentPadding, 12)
        XCTAssertEqual(
            BrowserToolbarView.totalHeight(withOmnibarHeight: 48, isFloating: true),
            124,
            accuracy: 0.01)
    }

    func testWhenCompactSpacingIsKilledThenCombinedChromeUsesThePreviousSpacing() {
        BrowserToolbarView.usesCompactBottomSpacing = false

        // 14 top + 48 field + 12 gap + 44 buttons + 16 bottom.
        XCTAssertEqual(BrowserToolbarView.floatingEmbeddedBottomContentPadding, 16)
        XCTAssertEqual(
            BrowserToolbarView.totalHeight(withOmnibarHeight: 48, isFloating: true),
            134,
            accuracy: 0.01)
        XCTAssertEqual(BrowserToolbarView.floatingEmbeddedOuterInset(windowSafeAreaBottom: 0), 16)
        XCTAssertEqual(BrowserToolbarView.floatingEmbeddedAddressBarIconInset,
                       BrowserToolbarView.floatingStandaloneButtonIconInset)
    }

    func testWhenFloatingWithoutEmbeddedOmnibarThenStandaloneButtonHeightIsUnchanged() {
        XCTAssertEqual(BrowserToolbarView.floatingButtonsHeight, 62)
        XCTAssertEqual(
            BrowserToolbarView.totalHeight(withOmnibarHeight: 0, isFloating: true),
            BrowserToolbarView.floatingButtonsHeight,
            accuracy: 0.01)
    }

    func testWhenStandaloneFloatingThenOuterInsetFollowsConcentricSafeArea() {
        let sut = makeSUT(embeddedOmnibar: false)
        // The safe area layout guide only resolves inside a window; without one it stays empty
        // and the trailing edge is measured against a degenerate guide.
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        let container = UIView(frame: window.bounds)
        window.addSubview(container)
        window.makeKeyAndVisible()
        container.addSubview(sut)
        container.layoutIfNeeded()

        let frame = sut.restingCapsuleFrame(in: container)

        if #available(iOS 26.0, *) {
            // Standalone shares the combined chrome's physical inset, so the two line up.
            XCTAssertEqual(frame.minX, BrowserToolbarView.floatingEmbeddedConcentricInset, accuracy: 0.01)
            XCTAssertEqual(container.bounds.width - frame.maxX, BrowserToolbarView.floatingEmbeddedConcentricInset, accuracy: 0.01)
            XCTAssertEqual(container.bounds.maxY - frame.maxY, BrowserToolbarView.floatingEmbeddedConcentricInset, accuracy: 0.01)
        } else {
            XCTAssertEqual(BrowserToolbarView.floatingStandaloneButtonRowHorizontalPadding, 16)
            XCTAssertEqual(BrowserToolbarView.floatingStandaloneHorizontalInset, 24)
            XCTAssertEqual(frame.minX, 24, accuracy: 0.01)
            XCTAssertEqual(container.bounds.width - frame.maxX, 24, accuracy: 0.01)
        }
    }

    func testWhenEmbeddedFloatingThenOuterInsetsMatchTheBottomChromeSpec() {
        let sut = makeSUT(embeddedOmnibar: true)
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        container.addSubview(sut)
        container.layoutIfNeeded()

        let frame = sut.restingCapsuleFrame(in: container)

        // The inset depends on the display's corners (16pt rounded, 8pt square), so compare against
        // the inset picked for this host rather than a fixed value.
        let expectedInset = BrowserToolbarView.floatingEmbeddedOuterInset(in: container)
        XCTAssertEqual(frame.minX, expectedInset, accuracy: 0.01)
        XCTAssertEqual(container.bounds.width - frame.maxX, expectedInset, accuracy: 0.01)
        if #available(iOS 26.0, *) {
            XCTAssertEqual(container.bounds.maxY - frame.maxY, expectedInset, accuracy: 0.01)
        }
    }

    func testWhenHorizontalGuideInsetIsSmallerThanConcentricInsetThenInnerInsetFillsTheGap() {
        let concentric = BrowserToolbarView.floatingEmbeddedConcentricInset
        XCTAssertEqual(BrowserToolbarView.embeddedRestStateInnerInset(guideInset: 0), concentric, accuracy: 0.01)
        XCTAssertEqual(BrowserToolbarView.embeddedRestStateInnerInset(guideInset: 16), concentric - 16, accuracy: 0.01)
        XCTAssertEqual(BrowserToolbarView.embeddedRestStateInnerInset(guideInset: concentric), 0, accuracy: 0.01)
    }

    func testWhenHorizontalGuideInsetExceedsConcentricInsetThenInnerInsetIsClampedToZero() {
        let concentric = BrowserToolbarView.floatingEmbeddedConcentricInset
        XCTAssertEqual(BrowserToolbarView.embeddedRestStateInnerInset(guideInset: concentric + 1), 0, accuracy: 0.01)
        XCTAssertEqual(BrowserToolbarView.embeddedRestStateInnerInset(guideInset: 59), 0, accuracy: 0.01)
        XCTAssertEqual(BrowserToolbarView.embeddedRestStateInnerInset(guideInset: -8), concentric, accuracy: 0.01)
    }

    func testWhenGuidesAreAsymmetricThenEachEdgeIsCompensatedFromItsOwnGuide() {
        guard #available(iOS 26.0, *) else { return }
        let concentric = BrowserToolbarView.floatingEmbeddedConcentricInset
        // Landscape with the Dynamic Island on the leading edge only.
        let container = SafeAreaStubView(frame: CGRect(x: 0, y: 0, width: 844, height: 390))
        container.stubbedSafeAreaInsets = UIEdgeInsets(top: 0, left: concentric + 39, bottom: 21, right: 0)
        let sut = makeSUT(embeddedOmnibar: true)
        container.addSubview(sut)
        container.layoutIfNeeded()

        let frame = sut.restingCapsuleFrame(in: container)
        let guideInsets = BrowserToolbarView.horizontalGuideInsets(in: container)
        let physical = BrowserToolbarView.floatingEmbeddedHorizontalInset

        // Each edge sits at its own guide, or at the physical inset when the guide is smaller.
        XCTAssertEqual(frame.minX, max(guideInsets.left, physical), accuracy: 0.01)
        XCTAssertEqual(container.bounds.width - frame.maxX, max(guideInsets.right, physical), accuracy: 0.01)
        // The wide leading guide must not pull the opposite edge inside the physical inset.
        XCTAssertGreaterThanOrEqual(container.bounds.width - frame.maxX, physical - 0.01)
    }

    func testWhenConcentricGuideHasResolvedThenThePillTucksInFromTheGuide() {
        // Resolved guide wins over the fallback; the narrower side wins under a Dynamic Island.
        let tuck = BrowserToolbarView.floatingConcentricTuck
        XCTAssertEqual(BrowserToolbarView.floatingPhysicalInset(guideInsets: (left: 18, right: 18)), 18 + tuck, accuracy: 0.01)
        XCTAssertEqual(BrowserToolbarView.floatingPhysicalInset(guideInsets: (left: 57, right: 18)), 18 + tuck, accuracy: 0.01)
        XCTAssertEqual(BrowserToolbarView.embeddedRestStateInnerInset(guideInset: 18, physicalInset: 18 + tuck), tuck, accuracy: 0.01)
        XCTAssertEqual(BrowserToolbarView.embeddedRestStateBottomOffset(guideBottomGap: 34, physicalInset: 18 + tuck), 34 - 18 - tuck, accuracy: 0.01)
    }

    func testWhenConcentricGuideIsUnresolvedThenTheFallbackInsetIsUsed() {
        let concentric = BrowserToolbarView.floatingEmbeddedConcentricInset
        XCTAssertEqual(BrowserToolbarView.floatingPhysicalInset(guideInsets: (left: 0, right: 0)), concentric, accuracy: 0.01)
        XCTAssertEqual(BrowserToolbarView.floatingPhysicalInset(guideInsets: (left: 0.5, right: 0.5)), concentric, accuracy: 0.01)
        XCTAssertEqual(BrowserToolbarView.floatingPhysicalInset(guideInsets: (left: 57, right: 0)), concentric, accuracy: 0.01)
    }

    func testWhenGuideGapExceedsConcentricInsetThenGlassShiftsDown() {
        let concentric = BrowserToolbarView.floatingEmbeddedConcentricInset
        // Home indicator: the guide stops short of the bottom, so the glass moves down to it.
        XCTAssertEqual(
            BrowserToolbarView.embeddedRestStateBottomOffset(guideBottomGap: 34),
            34 - concentric,
            accuracy: 0.01)
    }

    func testWhenGuideReachesPhysicalBottomThenGlassShiftsUpToKeepTheInset() {
        let concentric = BrowserToolbarView.floatingEmbeddedConcentricInset
        // No home indicator: the guide already sits at the bottom, so the glass must move up to
        // leave the same inset that restingCapsuleFrame reports, rather than sitting flush.
        XCTAssertEqual(
            BrowserToolbarView.embeddedRestStateBottomOffset(guideBottomGap: 0),
            -concentric,
            accuracy: 0.01)
        XCTAssertEqual(
            BrowserToolbarView.embeddedRestStateBottomOffset(guideBottomGap: concentric),
            0,
            accuracy: 0.01)
    }

    func testWhenSafeAreaGuideIsUnresolvedThenCapsuleStaysWithinBounds() {
        guard #available(iOS 26.0, *) else { return }
        // No window, so the corner-adapted guide never resolves and its layout frame is empty.
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 800))

        for embedded in [true, false] {
            let sut = makeSUT(embeddedOmnibar: embedded)
            container.addSubview(sut)
            container.layoutIfNeeded()

            let frame = sut.restingCapsuleFrame(in: container)

            XCTAssertGreaterThanOrEqual(frame.width, 0, "embedded: \(embedded)")
            XCTAssertGreaterThanOrEqual(frame.minX, 0, "embedded: \(embedded)")
            XCTAssertLessThanOrEqual(frame.maxX, container.bounds.maxX, "embedded: \(embedded)")
            sut.removeFromSuperview()
        }
    }

    func testWhenBottomOmnibarDetachmentSettlesThenOuterInsetsMatchStandaloneConcentricSpec() {
        let sut = makeSUT(embeddedOmnibar: true)
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        container.addSubview(sut)
        sut.prepareForOmnibarDetachment()
        sut.applyOmnibarDetachmentPose()
        container.layoutIfNeeded()

        let frame = sut.restingCapsuleFrame(in: container)

        if #available(iOS 26.0, *) {
            // Settled: it's a standalone capsule again, not tucked at the tight embedded margin.
            XCTAssertEqual(frame.minX, BrowserToolbarView.floatingEmbeddedConcentricInset, accuracy: 0.01)
            XCTAssertEqual(container.bounds.width - frame.maxX, BrowserToolbarView.floatingEmbeddedConcentricInset, accuracy: 0.01)
            XCTAssertEqual(container.bounds.maxY - frame.maxY, BrowserToolbarView.floatingEmbeddedConcentricInset, accuracy: 0.01)
        }
    }

    func testWhenStandaloneFloatingThenBottomMarginMatchesCombinedChrome() {
        let sut = makeSUT(embeddedOmnibar: false)

        if #available(iOS 26.0, *) {
            XCTAssertEqual(sut.floatingBottomMargin, BrowserToolbarView.floatingEmbeddedConcentricInset, accuracy: 0.01)
            XCTAssertEqual(BrowserToolbarView.floatingOuterHorizontalInset(for: .top), BrowserToolbarView.floatingEmbeddedConcentricInset)
            XCTAssertEqual(BrowserToolbarView.floatingBottomMargin(for: .top), BrowserToolbarView.floatingEmbeddedConcentricInset)
        } else {
            XCTAssertEqual(BrowserToolbarView.floatingStandaloneBottomMargin, 21)
            XCTAssertEqual(sut.floatingBottomMargin, 21, accuracy: 0.01)
            XCTAssertEqual(BrowserToolbarView.floatingOuterHorizontalInset(for: .top), 24)
            XCTAssertEqual(BrowserToolbarView.floatingBottomMargin(for: .top), 21)
        }
    }

    func testWhenEmbeddedFloatingThenBottomMarginMatchesPlatformGeometry() {
        let sut = makeSUT(embeddedOmnibar: true)

        // Even on every edge: the bottom margin matches the horizontal inset. The live inset also
        // depends on the display's corners, so compare against the one picked for this bar.
        XCTAssertEqual(BrowserToolbarView.floatingEmbeddedBottomMargin, 16)
        let expectedInset = BrowserToolbarView.floatingEmbeddedOuterInset(in: nil)
        if #available(iOS 26.0, *) {
            XCTAssertEqual(sut.floatingBottomMargin, expectedInset, accuracy: 0.01)
            XCTAssertEqual(BrowserToolbarView.floatingOuterHorizontalInset(for: .bottom), 16)
            XCTAssertEqual(BrowserToolbarView.floatingBottomMargin(for: .bottom), 16)
        } else {
            XCTAssertEqual(sut.floatingBottomMargin, expectedInset, accuracy: 0.01)
            XCTAssertEqual(BrowserToolbarView.floatingOuterHorizontalInset(for: .bottom), 16)
            XCTAssertEqual(BrowserToolbarView.floatingBottomMargin(for: .bottom), 16)
        }
    }

    func testWhenDisplayHasSquareCornersThenEmbeddedOuterInsetIsTighter() {
        XCTAssertEqual(BrowserToolbarView.floatingEmbeddedOuterInset(windowSafeAreaBottom: 0), 8)
    }

    func testWhenDisplayHasRoundedCornersThenEmbeddedOuterInsetIsUnchanged() {
        XCTAssertEqual(BrowserToolbarView.floatingEmbeddedOuterInset(windowSafeAreaBottom: 34), 16)
        XCTAssertEqual(BrowserToolbarView.floatingEmbeddedOuterInset(windowSafeAreaBottom: 21), 16)
        XCTAssertEqual(BrowserToolbarView.floatingEmbeddedOuterInset(windowSafeAreaBottom: nil), 16)
    }

    func testWhenEmbeddedFloatingThenToolbarIconsAlignWithTheAddressBarIcons() throws {
        let sut = makeSUT(embeddedOmnibar: true)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        sut.translatesAutoresizingMaskIntoConstraints = false
        window.addSubview(sut)
        NSLayoutConstraint.activate([
            sut.leadingAnchor.constraint(equalTo: window.leadingAnchor),
            sut.trailingAnchor.constraint(equalTo: window.trailingAnchor),
            sut.bottomAnchor.constraint(equalTo: window.bottomAnchor)
        ])
        sut.setToolbarButtons([
            makeToolbarButton(identifier: "back", width: 44),
            makeToolbarButton(identifier: "forward", width: 44),
            makeToolbarButton(identifier: "Browser.Toolbar.Button.Fire", width: 44),
            makeToolbarButton(identifier: "tabs", width: 44),
            makeToolbarButton(identifier: "menu", width: 44)
        ])
        window.layoutIfNeeded()

        let centers = sut.arrangedToolbarButtonViews.map { window.convert($0.center, from: $0.superview).x }
        guard let first = centers.min(), let last = centers.max() else {
            XCTFail("Missing toolbar buttons")
            return
        }
        // The address field is hosted inside the same glass capsule, so its icons are inset from
        // the capsule's edges rather than the toolbar view's.
        let capsule = sut.restingCapsuleFrame(in: window)

        // Aligned centres mean the same distance from the glass edge as the address field's outer
        // icons: its 16pt text-area padding, 2pt content inset and half a 44pt control.
        let expectedInset = BrowserToolbarView.floatingEmbeddedAddressBarIconInset
        XCTAssertEqual(expectedInset, 40)
        XCTAssertEqual(first - capsule.minX, expectedInset, accuracy: 0.5)
        XCTAssertEqual(capsule.maxX - last, expectedInset, accuracy: 0.5)

        let fire = try XCTUnwrap(sut.arrangedToolbarButtonViews.first { $0.accessibilityIdentifier == "Browser.Toolbar.Button.Fire" })
        let fireCenter = window.convert(fire.center, from: fire.superview).x
        XCTAssertEqual(fireCenter, capsule.midX, accuracy: 0.5)
    }

    func testWhenStandaloneFloatingThenOuterButtonsSitWhereTheCombinedChromeIconsDo() throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("Floating UI is iOS 26+") }
        let sut = makeSUT(embeddedOmnibar: false)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        sut.translatesAutoresizingMaskIntoConstraints = false
        window.addSubview(sut)
        window.makeKeyAndVisible()
        let horizontalGuide = window.layoutGuide(for: .safeArea(cornerAdaptation: .horizontal))
        NSLayoutConstraint.activate([
            sut.leadingAnchor.constraint(equalTo: horizontalGuide.leadingAnchor),
            sut.trailingAnchor.constraint(equalTo: horizontalGuide.trailingAnchor),
            sut.bottomAnchor.constraint(equalTo: window.bottomAnchor),
            sut.heightAnchor.constraint(equalToConstant: 62)
        ])
        sut.setToolbarButtons([
            makeToolbarButton(identifier: "back", width: 44),
            makeToolbarButton(identifier: "forward", width: 44),
            makeToolbarButton(identifier: "fire", width: 44),
            makeToolbarButton(identifier: "tabs", width: 44),
            makeToolbarButton(identifier: "menu", width: 44)
        ])
        window.layoutIfNeeded()

        let centers = sut.arrangedToolbarButtonViews.map { view in
            window.convert(view.center, from: view.superview).x
        }
        let first = try XCTUnwrap(centers.first)
        let last = try XCTUnwrap(centers.last)
        let capsule = sut.restingCapsuleFrame(in: window)

        // The buttons-only pill keeps its own inset; only the combined chrome follows the field's icons.
        let expectedInset = BrowserToolbarView.floatingStandaloneButtonIconInset
        XCTAssertEqual(first - capsule.minX, expectedInset, accuracy: 0.5)
        XCTAssertEqual(capsule.maxX - last, expectedInset, accuracy: 0.5)
    }

    func testWhenStandaloneFloatingThenButtonsAreEvenlySpacedAndFireButtonIsCentered() {
        let sut = makeSUT(embeddedOmnibar: false)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        sut.translatesAutoresizingMaskIntoConstraints = false
        window.addSubview(sut)
        NSLayoutConstraint.activate([
            sut.leadingAnchor.constraint(equalTo: window.leadingAnchor),
            sut.trailingAnchor.constraint(equalTo: window.trailingAnchor),
            sut.bottomAnchor.constraint(equalTo: window.bottomAnchor),
            sut.heightAnchor.constraint(equalToConstant: 62)
        ])
        let fire = makeToolbarButton(identifier: "Browser.Toolbar.Button.Fire", width: 44)
        sut.setToolbarButtons([
            makeToolbarButton(identifier: "back", width: 44),
            makeToolbarButton(identifier: "forward", width: 44),
            fire,
            makeToolbarButton(identifier: "tabs", width: 44),
            makeToolbarButton(identifier: "menu", width: 44)
        ])
        window.layoutIfNeeded()

        let centers = sut.arrangedToolbarButtonViews.map { view in
            sut.convert(view.center, from: view.superview).x
        }
        let spacings = zip(centers.dropFirst(), centers).map { $0 - $1 }
        let fireCenterInToolbar = sut.convert(fire.center, from: fire.superview)

        XCTAssertEqual(fireCenterInToolbar.x, sut.bounds.midX, accuracy: 0.5)
        spacings.dropFirst().forEach {
            XCTAssertEqual($0, spacings[0], accuracy: 0.5)
        }
    }

    private func makeToolbarButton(identifier: String, width: CGFloat) -> UIView {
        let view = UIView()
        view.accessibilityIdentifier = identifier
        view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalToConstant: width).isActive = true
        view.heightAnchor.constraint(equalToConstant: 44).isActive = true
        return view
    }

    func testWhenNotFloatingThenCombinedChromeHeightKeepsLegacyPadding() {
        XCTAssertEqual(
            BrowserToolbarView.totalHeight(withOmnibarHeight: 60, isFloating: false),
            115,
            accuracy: 0.01)
    }
}

@MainActor
final class SitePermissionMenuAnimationTests: XCTestCase {

    func testCancellationRestoresMenuAndAccessibility() throws {
        let button = UIButton(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        button.accessibilityLabel = "Menu"
        button.setMenuAlertVisible(true, animated: false)
        let originalImage = try XCTUnwrap(button.image(for: .normal))
        let originalSubviews = button.subviews
        let downloadIndicator = try XCTUnwrap(originalSubviews.first { $0 is UIImageView && $0 !== button.imageView })
        button.animateSitePermissionGranted([.location], reduceMotion: false)

        XCTAssertTrue(downloadIndicator.isHidden)
        XCTAssertNotNil(button.imageView?.layer.mask)
        let badge = try XCTUnwrap(button.subviews.first { !originalSubviews.contains($0) })
        XCTAssertFalse(badge.isUserInteractionEnabled)
        XCTAssertTrue(badge.accessibilityElementsHidden)

        button.cancelSitePermissionAnimation()

        XCTAssertFalse(downloadIndicator.isHidden)
        XCTAssertNil(badge.superview)
        XCTAssertNil(button.imageView?.layer.mask)
        XCTAssertEqual(button.image(for: .normal), originalImage)
        XCTAssertEqual(button.accessibilityLabel, "Menu")
        XCTAssertEqual(button.subviews, originalSubviews)
    }

    func testReducedMotionDoesNotScaleBadgeOrAnimateBars() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        let button = UIButton(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        window.addSubview(button)
        window.isHidden = false
        defer {
            button.cancelSitePermissionAnimation()
            window.isHidden = true
        }
        button.setMenuAlertVisible(false, animated: false)
        let originalSubviews = button.subviews
        button.animateSitePermissionGranted([.microphone], reduceMotion: true)
        CATransaction.flush()

        let badge = try XCTUnwrap(button.subviews.first { !originalSubviews.contains($0) })
        XCTAssertEqual(badge.transform, .identity)
        XCTAssertFalse(badge.layer.animationKeys()?.contains { $0.hasPrefix("transform") } ?? false)
        let mask = try XCTUnwrap(button.imageView?.layer.mask)
        XCTAssertTrue(mask.animationKeys()?.isEmpty ?? true)
    }
}

private final class SafeAreaStubView: UIView {

    var stubbedSafeAreaInsets: UIEdgeInsets = .zero {
        didSet { setNeedsLayout() }
    }

    override var safeAreaInsets: UIEdgeInsets {
        stubbedSafeAreaInsets
    }

}
