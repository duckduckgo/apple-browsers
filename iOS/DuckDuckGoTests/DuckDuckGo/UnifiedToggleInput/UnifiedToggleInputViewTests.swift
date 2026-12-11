//
//  UnifiedToggleInputViewTests.swift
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

import AIChat
import Combine
import DesignResourcesKit
import DesignResourcesKitIcons
import UIComponents
import XCTest
import UIKit
import UniformTypeIdentifiers
@testable import DuckDuckGo

final class UnifiedToggleInputViewTests: XCTestCase {

    func testTopMaterialTransitionReusesGlassAcrossEditingAndDismissal() throws {
        guard #available(iOS 26.0, *) else {
            throw XCTSkip("Liquid Glass requires iOS 26")
        }
        let sut = UnifiedToggleInputView(handler: UnifiedToggleInputHandler(isVoiceSearchEnabled: false))
        sut.cardPosition = .top
        sut.prepareForOmnibarEditingShow()
        let shadow = try XCTUnwrap(sut.subviews.compactMap { $0 as? CompositeShadowView }.first)
        let existingEffects = Set(allDescendants(of: UIVisualEffectView.self, in: sut).map(ObjectIdentifier.init))

        sut.prepareForOmnibarMaterialTransition(duration: 0)
        let glass = try XCTUnwrap(allDescendants(of: UIVisualEffectView.self, in: sut).first {
            !existingEffects.contains(ObjectIdentifier($0))
        })
        XCTAssertTrue(glass.effect is UIGlassEffect)

        UIView.performWithoutAnimation {
            sut.applyOmnibarEditingShowPose()
        }
        // The glass stays under the fill until the fill is opaque, then goes.
        XCTAssertTrue(glass.effect is UIGlassEffect)
        let glassCleared = expectation(for: NSPredicate { _, _ in glass.effect == nil }, evaluatedWith: nil)
        wait(for: [glassCleared], timeout: 2)
        XCTAssertFalse(shadow.isHidden)

        UIView.performWithoutAnimation {
            sut.applyOmnibarEditingDismissPose()
        }
        XCTAssertTrue(glass.effect is UIGlassEffect)
        XCTAssertTrue(allDescendants(of: UIVisualEffectView.self, in: sut).contains { $0 === glass })

        sut.finalizeOmnibarEditingDismiss()
        XCTAssertNil(glass.superview)
    }

    func testTopFireInputSkipsTheGlassMorphAndKeepsItsCard() throws {
        guard #available(iOS 26.0, *) else {
            throw XCTSkip("Liquid Glass requires iOS 26")
        }
        let sut = UnifiedToggleInputView(handler: UnifiedToggleInputHandler(isVoiceSearchEnabled: false, isFireTab: true))
        sut.cardPosition = .top
        sut.prepareForOmnibarEditingShow()
        let existingEffects = Set(allDescendants(of: UIVisualEffectView.self, in: sut).map(ObjectIdentifier.init))
        let fireBackground = UIColor(singleUseColor: .fireModeCardBackground).resolvedColor(with: sut.traitCollection)

        sut.prepareForOmnibarMaterialTransition(duration: 0)
        UIView.performWithoutAnimation {
            sut.applyOmnibarEditingShowPose()
        }

        XCTAssertFalse(allDescendants(of: UIVisualEffectView.self, in: sut).contains { !existingEffects.contains(ObjectIdentifier($0)) })
        XCTAssertTrue(sut.subviews.contains { $0.backgroundColor?.resolvedColor(with: sut.traitCollection) == fireBackground })
    }

    func testTopMaterialTransitionTakesFireAppearanceWhileEditing() throws {
        guard #available(iOS 26.0, *) else {
            throw XCTSkip("Liquid Glass requires iOS 26")
        }
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        let sut = UnifiedToggleInputView(handler: handler)
        sut.cardPosition = .top
        sut.prepareForOmnibarEditingShow()
        sut.prepareForOmnibarMaterialTransition(duration: 0)
        UIView.performWithoutAnimation {
            sut.applyOmnibarEditingShowPose()
        }

        handler.isFireTab = true
        sut.refreshFireMode(fireMode: true)
        UIView.performWithoutAnimation {
            sut.applyOmnibarEditingDismissPose()
        }
        sut.finalizeOmnibarEditingDismiss()

        // The dismiss hands the card the color it held when the transition began, which must now be Fire.
        let fireBackground = UIColor(singleUseColor: .fireModeCardBackground).resolvedColor(with: sut.traitCollection)
        XCTAssertTrue(sut.subviews.contains { $0.backgroundColor?.resolvedColor(with: sut.traitCollection) == fireBackground })
    }

    func testBottomMaterialTransitionKeepsToolbarAsTheGlassOwner() {
        let sut = UnifiedToggleInputView(handler: UnifiedToggleInputHandler(isVoiceSearchEnabled: false))
        sut.cardPosition = .bottom
        let existingEffects = Set(allDescendants(of: UIVisualEffectView.self, in: sut).map(ObjectIdentifier.init))

        sut.prepareForOmnibarMaterialTransition(duration: 0)

        XCTAssertEqual(Set(allDescendants(of: UIVisualEffectView.self, in: sut).map(ObjectIdentifier.init)), existingEffects)
        sut.finalizeOmnibarEditingDismiss()
    }

    @available(iOS 26, *)
    func testVisibleFooterUpdatesItsBackgroundWhenInputMovesBetweenHosts() throws {
        let sut = UnifiedToggleInputView(handler: UnifiedToggleInputHandler(isVoiceSearchEnabled: false), usesFloatingUI: true)
        sut.applyCardLayout(.expanded(showsToggle: true, showsToolbar: true), animated: false)
        let terms = UTIFooterMessageMapper().termsOfServiceMessage()
        sut.setFooterMessages([.init(id: .termsConsent, message: terms)])
        let footer = try XCTUnwrap(firstDescendant(of: UTIFooterCardView.self, in: sut))
        let glass = try XCTUnwrap(allDescendants(of: UIVisualEffectView.self, in: footer).first { $0.effect is UIGlassEffect })
        let light = UITraitCollection(userInterfaceStyle: .light)
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        let defaultFill = UIColor(designSystemColor: .surfaceSecondary)
        let contrastingFill = UIColor(designSystemColor: .containerFillTertiary).resolvedColor(with: light)

        XCTAssertTrue(glass.isHidden)
        XCTAssertEqual(footer.backgroundColor?.resolvedColor(with: light), defaultFill.resolvedColor(with: light))

        sut.isAITab = true

        XCTAssertTrue(glass.isHidden)
        XCTAssertEqual(footer.backgroundColor?.resolvedColor(with: light), contrastingFill)
        XCTAssertEqual(footer.backgroundColor?.resolvedColor(with: dark), defaultFill.resolvedColor(with: dark))

        sut.usesNewTabPageCardBackground = true
        sut.isAITab = false

        XCTAssertFalse(glass.isHidden)

        sut.usesNewTabPageCardBackground = false

        XCTAssertTrue(glass.isHidden)
        XCTAssertEqual(footer.backgroundColor?.resolvedColor(with: light), defaultFill.resolvedColor(with: light))
    }

    func testReplacingVisibleFooterReportsNewCardAppearance() {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        let sut = UnifiedToggleInputView(handler: handler)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.addSubview(sut)
        sut.setFooterPresentationActive(true)
        defer { sut.removeFromSuperview() }
        sut.applyCardLayout(.expanded(showsToggle: true, showsToolbar: true), animated: false)
        var visibility: [[UTIFooterItem.ID]] = []
        sut.onFooterVisibilityChanged = { visibility.append($0) }
        let existing = UTIFooterMessage(icon: .info, title: "Existing notice", subtitle: nil,
                                       primaryAction: nil, isDismissible: true, link: nil)

        XCTAssertTrue(sut.setFooterMessages([.init(id: .usageWarning, message: existing)]))
        XCTAssertTrue(sut.setFooterMessages([.init(id: .attachmentPrivacy, message: UTIFooterMessageMapper().attachmentPrivacyMessage())]))

        XCTAssertEqual(visibility, [[.usageWarning], [.attachmentPrivacy]])
    }

    func testRetainedOffscreenFooterDoesNotReportDisplaysUntilPresentedAgain() {
        let sut = UnifiedToggleInputView(handler: UnifiedToggleInputHandler(isVoiceSearchEnabled: false))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.addSubview(sut)
        defer { sut.removeFromSuperview() }
        sut.applyCardLayout(.expanded(showsToggle: true, showsToolbar: true), animated: false)
        let item = UTIFooterItem(id: .attachmentPrivacy, message: UTIFooterMessageMapper().attachmentPrivacyMessage())
        var visibility: [[UTIFooterItem.ID]] = []
        sut.onFooterVisibilityChanged = { visibility.append($0) }
        sut.setFooterMessages([item])
        XCTAssertTrue(visibility.isEmpty)

        sut.setFooterPresentationActive(true)
        sut.setFooterMessages([item])
        XCTAssertEqual(visibility, [[.attachmentPrivacy]])
        sut.setFooterPresentationActive(false)
        sut.setFooterMessages([])
        sut.setFooterMessages([item])
        XCTAssertEqual(visibility, [[.attachmentPrivacy], []])

        sut.setFooterPresentationActive(true)
        XCTAssertEqual(visibility, [[.attachmentPrivacy], [], [.attachmentPrivacy]])
        sut.removeFromSuperview()
        XCTAssertEqual(visibility.last, [])
        sut.setFooterMessages([])
        sut.setFooterMessages([item])
        XCTAssertEqual(visibility.count, 4)
    }

    func testTwoCardsAddHeightAndRouteSecondCardLinkByIdentity() throws {
        let sut = UnifiedToggleInputView(handler: UnifiedToggleInputHandler(isVoiceSearchEnabled: false))
        sut.applyCardLayout(.expanded(showsToggle: true, showsToolbar: true), animated: false)
        let message = UTIFooterMessageMapper().attachmentPrivacyMessage()
        let first = UTIFooterItem(id: .outOfUsage, message: message)
        let second = UTIFooterItem(id: .attachmentPrivacy, message: message)
        prepareForFitting(sut)
        sut.setFooterMessages([first])
        let oneCardHeight = applyFittingHeight(to: sut)
        sut.setFooterMessages([first, second])
        let twoCardHeight = applyFittingHeight(to: sut)
        XCTAssertGreaterThan(twoCardHeight, oneCardHeight)

        let stack = try XCTUnwrap(sut.subviews.compactMap { $0 as? UIStackView }.first {
            $0.arrangedSubviews.contains { $0 is UTIFooterCardView }
        })
        let secondCard = try XCTUnwrap(stack.arrangedSubviews.last as? UTIFooterCardView)
        var linked: UTIFooterItem.ID?
        sut.onFooterLinkTapped = { id, _ in linked = id }
        secondCard.onLinkTap?(try XCTUnwrap(message.link?.url))
        XCTAssertEqual(linked, .attachmentPrivacy)

        sut.setFooterMessages([first])
        XCTAssertEqual(applyFittingHeight(to: sut), oneCardHeight, accuracy: 1)
    }

    func testPrivacyCopyStaysBelowInputOverlapAfterReopeningAtDifferentWidths() throws {
        let sut = UnifiedToggleInputView(handler: UnifiedToggleInputHandler(isVoiceSearchEnabled: false))
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 402, height: 800))
        sut.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(sut)
        NSLayoutConstraint.activate([
            sut.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            sut.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            sut.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        let message = UTIFooterMessageMapper().attachmentPrivacyMessage()
        let privacy = UTIFooterItem(id: .attachmentPrivacy, message: message)
        let preceding = UTIFooterItem(id: .termsConsent, message: message)
        sut.setInputMode(.aiChat, animated: false)
        sut.addAttachment(makeFileAttachment())

        for messages in [[privacy], [preceding, privacy]] {
            for width: CGFloat in [402, 280, 390] {
                sut.applyCardLayout(.collapsed, animated: false)
                container.frame.size.width = width
                container.layoutIfNeeded()
                sut.applyCardLayout(.expanded(showsToggle: false, showsToolbar: true), animated: false)
                sut.setFooterMessages(messages)
                container.layoutIfNeeded()

                let stack = try XCTUnwrap(sut.subviews.compactMap { $0 as? UIStackView }.first {
                    $0.arrangedSubviews.contains { $0 is UTIFooterCardView }
                })
                for (index, card) in stack.arrangedSubviews.compactMap({ $0 as? UTIFooterCardView }).enumerated() {
                    let text = try XCTUnwrap(firstDescendant(of: UTIFooterLinkTextView.self, in: card))
                    let textFrame = card.convert(text.bounds, from: text)
                    let topGap: CGFloat = index == 0 ? 12 : 0
                    XCTAssertGreaterThanOrEqual(textFrame.minY, UTIFooterCardView.overlap + topGap - 0.5)
                    XCTAssertLessThanOrEqual(textFrame.minY, UTIFooterCardView.overlap + topGap + 0.5)
                    XCTAssertGreaterThanOrEqual(text.bounds.height + 0.5,
                                               text.sizeThatFits(CGSize(width: text.bounds.width, height: CGFloat.greatestFiniteMagnitude)).height)
                    XCTAssertLessThanOrEqual(textFrame.maxY, card.bounds.height - 12 + 0.5)
                }
            }
        }
    }

    func testEditDisclaimerUsesMessagesSelectedByController() {
        let sut = UnifiedToggleInputView(handler: UnifiedToggleInputHandler(isVoiceSearchEnabled: false))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.addSubview(sut)
        sut.setFooterPresentationActive(true)
        defer { sut.removeFromSuperview() }
        sut.applyCardLayout(.expanded(showsToggle: true, showsToolbar: true), animated: false)
        let message = UTIFooterMessageMapper().attachmentPrivacyMessage()
        var visible: [UTIFooterItem.ID] = []
        sut.onFooterVisibilityChanged = { visible = $0 }
        sut.setFooterMessages([.init(id: .attachmentPrivacy, message: message)])
        sut.setEditMode(true, showsReplaceDisclaimer: true)
        sut.setFooterMessages([])
        XCTAssertTrue(visible.isEmpty)

        sut.setEditMode(false, showsReplaceDisclaimer: false)
        sut.setFooterMessages([.init(id: .usageWarning, message: message)])
        XCTAssertEqual(visible, [.usageWarning])
    }

    func testFooterErrorWhileEditingHidesTheEditDisclaimerAndItReturnsWhenTheErrorClears() throws {
        let sut = UnifiedToggleInputView(handler: UnifiedToggleInputHandler(isVoiceSearchEnabled: false))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.addSubview(sut)
        defer { sut.removeFromSuperview() }
        sut.applyCardLayout(.expanded(showsToggle: true, showsToolbar: true), animated: false)
        let label = try XCTUnwrap(allDescendants(of: UILabel.self, in: sut).first { $0.text == UserText.aiChatEditReplaceResponseDisclaimer })
        let disclaimer = try XCTUnwrap(sequence(first: label as UIView, next: \.superview).first { $0.superview === sut })
        let error = UTIFooterItem(id: .promptTooLong, message: UTIFooterMessageMapper().promptTooLongMessage(count: 16_100, limit: 16_000))

        sut.setEditMode(true, showsReplaceDisclaimer: true)
        XCTAssertEqual(disclaimer.alpha, 1)

        sut.setFooterMessages([error])
        XCTAssertEqual(disclaimer.alpha, 0)

        sut.setFooterMessages([])
        XCTAssertEqual(disclaimer.alpha, 1)
    }

    func testWhenTheHandlerAsksForTheAskButtonThenSubmitReadsAsk() throws {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        let sut = UnifiedToggleInputView(handler: handler)
        let submitButton = try XCTUnwrap(findButton(accessibilityIdentifier: "AIChat.Toolbar.Button.Submit", in: sut))

        handler.termsOfServiceSendButton = .ask
        flushMainQueue()
        XCTAssertEqual(submitButton.title(for: .normal), UserText.duckAIAskButtonTitle)

        handler.termsOfServiceSendButton = .create
        flushMainQueue()
        XCTAssertEqual(submitButton.title(for: .normal), UserText.duckAICreateButtonTitle)

        handler.termsOfServiceSendButton = nil
        flushMainQueue()
        XCTAssertNil(submitButton.title(for: .normal))
    }

    func testWhenExpandedInputSwitchesToSearchThenCardKeepsOutline() throws {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        let sut = UnifiedToggleInputView(handler: handler)
        sut.setInputMode(.aiChat, animated: false)
        sut.applyCardLayout(.expanded(showsToggle: true, showsToolbar: true), animated: false)
        let outlinedCard = try XCTUnwrap(sut.subviews.first { $0.layer.borderWidth > 0 })

        sut.setInputMode(.search, animated: false)

        XCTAssertEqual(outlinedCard.layer.borderWidth, 0.5)
    }

    @available(iOS 26, *)
    func testGlassIsNotAppliedWithoutOptIn() {
        let sut = UnifiedToggleInputView(handler: UnifiedToggleInputHandler(isVoiceSearchEnabled: false))
        sut.isAITab = true
        sut.applyCardLayout(.flanked(.all), animated: false)
        XCTAssertFalse(allDescendants(of: UIVisualEffectView.self, in: sut).contains { $0.effect is UIGlassEffect })
    }

    func testWhenExpandedSearchOnlyInputIsShownThenCardHasNoOutline() {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        let sut = UnifiedToggleInputView(handler: handler, isToggleEnabled: false)

        sut.applyCardLayout(.expanded(showsToggle: false, showsToolbar: false), animated: false)

        XCTAssertFalse(sut.subviews.contains { $0.layer.borderWidth > 0 })
    }

    @available(iOS 26, *)
    func testFloatingGlassKeepsNativeMaterialThroughFocusAndAITabTransitions() throws {
        let sut = UnifiedToggleInputView(handler: UnifiedToggleInputHandler(isVoiceSearchEnabled: false), usesFloatingUI: true)
        prepareForFitting(sut, width: 402, height: 192)
        applyFittingHeight(to: sut, width: 402)
        let glass = try XCTUnwrap(allDescendants(of: UIVisualEffectView.self, in: sut).first { $0.effect is UIGlassEffect })
        let card = try XCTUnwrap(glass.superview)
        let restingRadius = card.layer.cornerRadius
        XCTAssertEqual(card.layer.shadowOpacity, 0)
        sut.prepareForOmnibarMaterialTransition(duration: 0.25)
        sut.applyOmnibarEditingShowPose()
        XCTAssertTrue(glass.isDescendant(of: sut))
        XCTAssertNotEqual(card.layer.cornerRadius, restingRadius)
        XCTAssertEqual(card.layer.shadowOpacity, 0)
        XCTAssertEqual(card.layer.borderWidth, 0)
        XCTAssertFalse(card.clipsToBounds)

        sut.applyOmnibarEditingDismissPose()
        XCTAssertTrue(glass.isDescendant(of: sut))
        XCTAssertEqual(card.layer.cornerRadius, restingRadius)
        XCTAssertEqual(card.layer.shadowOpacity, 0)

        sut.isAITab = true
        sut.applyCardLayout(.flanked(.all), animated: false)
        sut.applyCardLayout(.expanded(showsToggle: true, showsToolbar: true), animated: false)
        XCTAssertTrue(glass.isDescendant(of: sut))
        XCTAssertEqual(sut.aiTabFireButton.layer.shadowOpacity, 0)
        XCTAssertEqual(card.layer.borderWidth, 0)
        XCTAssertFalse(card.clipsToBounds)
    }

    @available(iOS 26, *)
    func testFloatingGlassKeepsFireModeTintThroughFocusAndModeChanges() throws {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false, isFireTab: true)
        let sut = UnifiedToggleInputView(handler: handler, usesFloatingUI: true)
        sut.overrideUserInterfaceStyle = .light
        prepareForFitting(sut, width: 402, height: 192)
        let glass = try XCTUnwrap(allDescendants(of: UIVisualEffectView.self, in: sut).first { $0.effect is UIGlassEffect })

        for isFireTab in [true, false, true] {
            handler.isFireTab = isFireTab
            sut.refreshFireMode(fireMode: isFireTab)
            for isAITab in [false, true] {
                sut.isAITab = isAITab
                for layout in [UnifiedToggleInputCardLayout.flanked(.all), .expanded(showsToggle: true, showsToolbar: true)] {
                    sut.applyCardLayout(layout, animated: false)
                    sut.refreshFireMode(fireMode: isFireTab)
                    let effect = try XCTUnwrap(glass.effect as? UIGlassEffect)
                    let expectedTint = isFireTab ? UIColor(singleUseColor: .fireModeBackground) : nil
                    XCTAssertEqual(effect.tintColor?.resolvedColor(with: sut.traitCollection),
                                   expectedTint?.resolvedColor(with: sut.traitCollection))
                    XCTAssertEqual(glass.overrideUserInterfaceStyle, .unspecified)
                }
            }
        }
    }

    func testWhenExpandedInputHidesToggleThenModeSyncDoesNotShowOutline() {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        let sut = UnifiedToggleInputView(handler: handler)
        sut.applyCardLayout(.expanded(showsToggle: false, showsToolbar: false), animated: false)

        sut.setInputMode(.aiChat, animated: false)

        XCTAssertFalse(sut.subviews.contains { $0.layer.borderWidth > 0 })
    }

    func testWhenTopInputRevealsToggleThenModeSwitchKeepsOutline() throws {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        let sut = UnifiedToggleInputView(handler: handler)
        sut.cardPosition = .top
        sut.setInputMode(.aiChat, animated: false)
        sut.prepareForOmnibarEditingShow()
        XCTAssertFalse(sut.subviews.contains { $0.layer.borderWidth > 0 })

        sut.applyOmnibarEditingShowPose()
        let outlinedCard = try XCTUnwrap(sut.subviews.first { $0.layer.borderWidth > 0 })
        sut.setInputMode(.search, animated: false)

        XCTAssertEqual(outlinedCard.layer.borderWidth, 0.5)
    }

    func testWhenTopInputHidesToggleThenOutlineIsRemoved() throws {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        let sut = UnifiedToggleInputView(handler: handler)
        sut.cardPosition = .top
        sut.prepareForOmnibarEditingShow()
        sut.applyOmnibarEditingShowPose()
        let outlinedCard = try XCTUnwrap(sut.subviews.first { $0.layer.borderWidth > 0 })

        sut.applyToggleHideChanges()

        XCTAssertEqual(outlinedCard.layer.borderWidth, 0)
    }

    func testWhenFocusedInSplitOmnibarSessionThenCardMatchesRestingAddressBarInset() throws {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        let sut = UnifiedToggleInputView(handler: handler)
        sut.cardPosition = .top
        sut.usesOmnibarMargins = true
        sut.prepareForOmnibarEditingShow()
        sut.applyOmnibarEditingShowPose()
        prepareForFitting(sut, width: 402, height: 192)
        applyFittingHeight(to: sut, width: 402)

        let inset = try XCTUnwrap(activeCardHorizontalInset(in: sut))

        XCTAssertEqual(inset, 16)
    }

    func testBottomInputMatchesRestingOmnibarFrameAndTextCenterDuringHandoff() throws {
        let sut = UnifiedToggleInputView(handler: UnifiedToggleInputHandler(isVoiceSearchEnabled: false))
        sut.cardPosition = .bottom
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        let collapsedHostFrame = CGRect(x: 0, y: 640, width: 402, height: 60)
        sut.frame = collapsedHostFrame
        window.addSubview(sut)
        sut.layoutIfNeeded()
        let collapsedHeight = sut.cardFrame(in: window).height

        let restingPill = CGRect(x: 24, y: 640, width: 354, height: 48)
        let field = try XCTUnwrap(firstDescendant(of: SwitchBarTextEntryView.self, in: sut))
        sut.frame = CGRect(x: 0, y: 600, width: 402, height: 100)
        sut.prepareForOmnibarEditingShow()
        sut.omnibarPillWindowFrame = window.convert(restingPill, to: nil)
        sut.captureOmnibarMatchedInsets()

        XCTAssertEqual(sut.cardFrame(in: window), restingPill)
        XCTAssertEqual(field.convert(field.bounds, to: window).midY, restingPill.midY, accuracy: 0.5)

        sut.applyOmnibarEditingShowPose()
        sut.frame = CGRect(x: 0, y: 632, width: 402, height: 68)
        sut.applyOmnibarEditingDismissPose()

        XCTAssertEqual(sut.cardFrame(in: window), restingPill)
        XCTAssertEqual(field.convert(field.bounds, to: window).midY, restingPill.midY, accuracy: 0.5)

        sut.frame = collapsedHostFrame
        sut.applyCardLayout(.collapsed, animated: false)
        XCTAssertEqual(sut.cardFrame(in: window).height, collapsedHeight)
    }

    func testBottomInputDismissesToToolbarPillWhenFocusHostWasOffset() throws {
        let sut = UnifiedToggleInputView(handler: UnifiedToggleInputHandler(isVoiceSearchEnabled: false))
        sut.cardPosition = .bottom
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.addSubview(sut)
        let pill = CGRect(x: 24, y: 726, width: 354, height: 48)
        let pillWindowFrame = window.convert(pill, to: nil)
        let field = try XCTUnwrap(firstDescendant(of: SwitchBarTextEntryView.self, in: sut))

        sut.frame = CGRect(x: 0, y: 550, width: 402, height: 100)
        sut.prepareForOmnibarEditingShow()
        sut.omnibarPillWindowFrame = pillWindowFrame
        sut.captureOmnibarMatchedInsets()
        sut.applyOmnibarEditingShowPose()

        let destinationHost = CGRect(x: 0, y: 648, width: 402, height: 68)
        let insets = UnifiedToggleInputView.OmnibarMatchedInsets(pillFrame: pill, hostBounds: destinationHost)
        sut.applyOmnibarEditingDismissPose(matchingPill: insets)
        sut.frame = destinationHost
        sut.layoutIfNeeded()

        XCTAssertEqual(sut.cardFrame(in: window), pill)
        XCTAssertEqual(field.convert(field.bounds, to: window).midY, pill.midY, accuracy: 0.5)
    }

    func testWhenToggleIsEnabledOnExpandedSearchInputThenOutlineAppears() {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        let sut = UnifiedToggleInputView(handler: handler, isToggleEnabled: false)
        sut.applyCardLayout(.expanded(showsToggle: false, showsToolbar: false), animated: false)

        sut.updateToggleEnabled(true, showsToolbar: false)

        XCTAssertTrue(sut.subviews.contains { $0.layer.borderWidth > 0 })
    }

    func test_searchModeTextSubmitStaysEnabledWhenInvalidDuckAIAttachmentIsHidden() {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        let sut = UnifiedToggleInputView(handler: handler)

        sut.applyCardLayout(.expanded(showsToggle: true, showsToolbar: true), animated: false)
        sut.addAttachment(makeInvalidFileAttachment())
        sut.text = "search query"
        sut.setInputMode(.search, animated: false)
        flushMainQueue()

        XCTAssertTrue(sut.isToolbarSubmitEnabled)
    }

    func test_searchModeAttachmentOnlySubmitStaysDisabledWhenDuckAIAttachmentIsHidden() {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        let sut = UnifiedToggleInputView(handler: handler)

        sut.applyCardLayout(.expanded(showsToggle: true, showsToolbar: true), animated: false)
        sut.addAttachment(makeFileAttachment())
        sut.setInputMode(.search, animated: false)
        flushMainQueue()

        XCTAssertFalse(sut.isToolbarSubmitEnabled)
    }

    func test_flankedPillCentresTrailingButtonsOnItsTallerCard() throws {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        let sut = UnifiedToggleInputView(handler: handler)
        sut.frame = CGRect(x: 0, y: 0, width: 402, height: UnifiedToggleInputView.aiTabCollapsedFooterHeight)

        let buttons = try XCTUnwrap(firstDescendant(of: SwitchBarButtonsView.self, in: sut))
        let textEntry = try XCTUnwrap(buttons.superview as? SwitchBarTextEntryView)

        sut.applyCardLayout(.collapsed, animated: false)
        sut.layoutIfNeeded()
        XCTAssertEqual(buttons.center.y, 22, accuracy: 0.5)

        sut.applyCardLayout(.flanked(.all), animated: false)
        sut.layoutIfNeeded()
        textEntry.setNeedsLayout()
        textEntry.layoutIfNeeded()
        XCTAssertEqual(buttons.center.y, 24, accuracy: 0.5)
    }

    func test_stopButtonBackgroundFollowsGlassForChatAndContextualInput() throws {
        for usesFloatingUI in [false, true] {
            for isAITab in [false, true] {
                let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
                let sut = UnifiedToggleInputView(
                    handler: handler,
                    placesAttachmentsAboveInput: !isAITab,
                    usesFloatingUI: usesFloatingUI
                )
                sut.isAITab = isAITab
                sut.setInputMode(.aiChat, animated: false)
                handler.isGenerating = true
                sut.isGenerating = true
                sut.applyCardLayout(isAITab ? .flanked(.all) : .collapsed, animated: false)
                flushMainQueue()
                let buttons = try XCTUnwrap(firstDescendant(of: SwitchBarButtonsView.self, in: sut))
                let stopButton = try XCTUnwrap(findButton(accessibilityIdentifier: "Browser.OmniBar.Button.StopGenerating", in: buttons))
                XCTAssertFalse(stopButton.isHidden)
                let traits = UITraitCollection(userInterfaceStyle: .light)
                let stopBackground = UIColor(singleUseColor: .unifiedToggleInputStopButtonBackground).resolvedColor(with: traits)
                let backdrop = try XCTUnwrap(allDescendants(of: UIView.self, in: stopButton).first {
                    $0.backgroundColor?.resolvedColor(with: traits) == stopBackground
                })

                let usesGlass: Bool
                if #available(iOS 26, *) { usesGlass = usesFloatingUI } else { usesGlass = false }
                XCTAssertEqual(backdrop.isHidden, usesGlass)

                sut.applyCardLayout(.expanded(showsToggle: false, showsToolbar: true), animated: false)
                let toolbarStop = try XCTUnwrap(findButton(accessibilityIdentifier: "AIChat.Toolbar.Button.StopGenerating", in: sut))
                XCTAssertFalse(toolbarStop.isHidden)
                let background = usesGlass ? UIColor.clear : stopBackground
                XCTAssertEqual(toolbarStop.backgroundColor?.resolvedColor(with: traits), background)
                toolbarStop.isHighlighted = true
                toolbarStop.isHighlighted = false
                XCTAssertEqual(toolbarStop.backgroundColor?.resolvedColor(with: traits), background)
            }
        }
    }

    func test_fireOnlyFlankedPose_showsFire() {
        let sut = makeFlankedPoseSUT()

        sut.applyCardLayout(.flanked(.fire), animated: false)
        sut.setFlankingAccessoriesVisible(.fire)

        XCTAssertFalse(sut.aiTabFireButton.isHidden)
    }

    func test_leavingTheFlankedPose_hidesFire() {
        let sut = makeFlankedPoseSUT()
        sut.applyCardLayout(.flanked(.fire), animated: false)
        sut.setFlankingAccessoriesVisible(.fire)

        sut.applyCardLayout(.collapsed, animated: false)

        XCTAssertTrue(sut.aiTabFireButton.isHidden)
    }

    private func makeFlankedPoseSUT() -> UnifiedToggleInputView {
        let sut = UnifiedToggleInputView(handler: UnifiedToggleInputHandler(isVoiceSearchEnabled: false))
        sut.frame = CGRect(x: 0, y: 0, width: 402, height: UnifiedToggleInputView.aiTabCollapsedFooterHeight)
        sut.applyCardLayout(.collapsed, animated: false)
        sut.layoutIfNeeded()
        return sut
    }

    func test_dismissPoseFadesAttachmentsStripOutSoItAnimatesWithTheCollapse() throws {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        let sut = UnifiedToggleInputView(handler: handler)

        sut.applyCardLayout(.expanded(showsToggle: true, showsToolbar: true), animated: false)
        sut.addAttachment(makeFileAttachment())
        flushMainQueue()

        let strip = try XCTUnwrap(firstDescendant(of: UnifiedToggleInputAttachmentsStripView.self, in: sut))
        XCTAssertEqual(strip.alpha, 1, accuracy: 0.001)

        // The top + toggle-on dismiss pose. Without fading the strip here it stays fully opaque
        // through the collapse and then blinks out when the container is hidden.
        sut.applyToggleHideChanges()

        XCTAssertEqual(strip.alpha, 0, accuracy: 0.001)
    }

    func testWhenCompactLayoutIsDisabledThenAttachmentStripPreservesFixedWidthsAndSpacing() throws {
        let sut = UnifiedToggleInputAttachmentsStripView(usesCompactLayout: false)
        sut.frame = CGRect(x: 0, y: 0, width: 320, height: UnifiedToggleInputAttachmentsStripView.Constants.stripHeight)
        sut.setPageContextChipState(.attached(title: "Current page", favicon: nil))
        sut.setPageContextChipVisible(true)
        sut.setSelectionContextChips([(id: "selection", title: "Selected text", favicon: nil)])
        sut.addAttachment(makeFileAttachment(fileName: "A long document name.pdf"))
        sut.addAttachment(.image(AIChatImageAttachment(image: UIImage(), fileName: "photo.jpg")))
        sut.layoutIfNeeded()

        let stack = try XCTUnwrap(firstDescendant(of: UIStackView.self, in: sut))
        let scrollView = try XCTUnwrap(firstDescendant(of: UIScrollView.self, in: sut))
        XCTAssertEqual(stack.spacing, 10)
        XCTAssertTrue(scrollView.alwaysBounceHorizontal)
        XCTAssertEqual(stack.arrangedSubviews.map { $0.bounds.width }, [240, 240, 196, 82])
        XCTAssertGreaterThan(scrollView.contentSize.width, scrollView.bounds.width)

        for chip in stack.arrangedSubviews.prefix(2) {
            let icon = try XCTUnwrap(firstDescendant(of: UIImageView.self, in: chip))
            let remove = try XCTUnwrap(firstDescendant(of: UIButton.self, in: chip))
            XCTAssertEqual(icon.bounds.size, CGSize(width: 28, height: 28))
            XCTAssertEqual(remove.bounds.size, CGSize(width: 32, height: 32))
            XCTAssertEqual(remove.backgroundColor, .clear)
        }

        let fileChip = stack.arrangedSubviews[2]
        let label = try XCTUnwrap(firstDescendant(of: UILabel.self, in: fileChip))
        let icon = try XCTUnwrap(fileChip.subviews.first?.subviews.compactMap { $0 as? UIImageView }.first(where: { !$0.isHidden }))
        let remove = try XCTUnwrap(firstDescendant(of: UIButton.self, in: fileChip))
        XCTAssertEqual(label.lineBreakMode, .byTruncatingMiddle)
        XCTAssertEqual(icon.bounds.size, CGSize(width: 28, height: 28))
        XCTAssertEqual(remove.bounds.size, CGSize(width: 32, height: 32))
        XCTAssertEqual(remove.backgroundColor, .clear)

        sut.frame.size.width = 1024
        sut.layoutIfNeeded()
        XCTAssertEqual(stack.arrangedSubviews.map { $0.bounds.width }, [240, 240, 196, 82])
    }

    func testPastedTextChipCapsTheVoiceOverValueForALongSingleLine() throws {
        let paste = AIChatPastedText(content: String(repeating: "a", count: 5_000))
        let sut = UnifiedToggleInputAttachmentThumbnailView(attachment: .pastedText(paste), usesCompactLayout: true)

        XCTAssertEqual(sut.accessibilityValue, String(repeating: "a", count: 100) + "…")
    }

    func testPastedTextChipIsOneVoiceOverButtonThatOpensTheSheetAndOffersRemove() throws {
        let paste = AIChatPastedText(content: "\n  First line of the paste \nsecond line")
        let sut = UnifiedToggleInputAttachmentThumbnailView(attachment: .pastedText(paste), usesCompactLayout: true)
        var tapped: [UUID] = []
        var removed: [UUID] = []
        sut.onTap = { tapped.append($0) }
        sut.onRemove = { removed.append($0) }

        XCTAssertTrue(sut.isAccessibilityElement)
        XCTAssertTrue(sut.accessibilityTraits.contains(.button))
        XCTAssertEqual(sut.accessibilityLabel, "Pasted text")
        XCTAssertEqual(sut.accessibilityValue, "First line of the paste")
        XCTAssertEqual(sut.intrinsicContentSize.width, UnifiedToggleInputAttachmentThumbnailView.Constants.fileChipWidth)
        let label = try XCTUnwrap(firstDescendant(of: UILabel.self, in: sut))
        XCTAssertEqual(label.text, "First line of the paste")

        XCTAssertTrue(sut.accessibilityActivate())
        XCTAssertEqual(tapped, [paste.id])

        let actions = try XCTUnwrap(sut.accessibilityCustomActions)
        XCTAssertEqual(actions.map(\.name), ["Remove"])
        XCTAssertTrue(actions[0].actionHandler?(actions[0]) ?? false)
        XCTAssertEqual(removed, [paste.id])
    }

    func testChipsStayGreyWhileThePromptIsTooLongAndOnlyInvalidFilesTurnRed() throws {
        let sut = UnifiedToggleInputView(handler: UnifiedToggleInputHandler(isVoiceSearchEnabled: false))
        sut.addAttachment(.pastedText(AIChatPastedText(content: "pasted")))
        sut.addAttachment(makeFileAttachment())
        sut.addAttachment(makeInvalidFileAttachment())
        let chips = allDescendants(of: UnifiedToggleInputAttachmentThumbnailView.self, in: sut)
        XCTAssertEqual(chips.count, 3)
        let normalBorder = chips[0].subviews[0].layer.borderColor

        sut.isPromptOverLimit = true

        XCTAssertEqual(chips[0].subviews[0].layer.borderColor, normalBorder, "The pasted-text chip stays grey")
        XCTAssertEqual(chips[1].subviews[0].layer.borderColor, normalBorder, "The file chip stays grey")
        XCTAssertNotEqual(chips[2].subviews[0].layer.borderColor, normalBorder, "Invalid files keep their own red style")
    }

    func testWhenCompactLayoutIsDisabledThenImageRemainsThumbnailBesideRemoveButton() throws {
        let sut = UnifiedToggleInputAttachmentThumbnailView(
            attachment: .image(AIChatImageAttachment(image: UIImage(), fileName: "photo.jpg")),
            usesCompactLayout: false)
        sut.frame = CGRect(x: 0, y: 0, width: 82, height: 44)
        sut.layoutIfNeeded()

        let imageView = try XCTUnwrap(firstDescendant(of: UIImageView.self, in: sut))
        let remove = try XCTUnwrap(firstDescendant(of: UIButton.self, in: sut))
        XCTAssertEqual(imageView.frame, CGRect(x: 10, y: 8, width: 28, height: 28))
        XCTAssertEqual(imageView.layer.cornerRadius, 6)
        XCTAssertEqual(remove.frame, CGRect(x: 40, y: 6, width: 32, height: 32))
        XCTAssertEqual(remove.backgroundColor, .clear)
        XCTAssertFalse(remove.point(inside: CGPoint(x: -1, y: 16), with: nil))
    }

    func testChipWidthsRespectPerKindLimitsAndShrinkBeforeScrolling() {
        typealias Limits = UnifiedToggleInputAttachmentsStripView.ChipWidthLimits
        let page = Limits(maximumWidth: 240, minimumContentWidth: 88)
        let file = Limits(maximumWidth: 196, minimumContentWidth: 88)
        let image = Limits(maximumWidth: 82, minimumContentWidth: 44)
        let expectedWidths: [CGFloat] = [240, 186, 368 / 3, 91, 91]

        for (index, expectedWidth) in expectedWidths.enumerated() {
            let widths = UnifiedToggleInputAttachmentsStripView.chipWidths(
                visibleWidth: 400, chips: Array(repeating: page, count: index + 1))
            XCTAssertEqual(widths.count, index + 1)
            for width in widths {
                XCTAssertEqual(width, expectedWidth, accuracy: 0.001)
            }
        }

        XCTAssertEqual(UnifiedToggleInputAttachmentsStripView.chipWidths(visibleWidth: 1024, chips: [page, file, image]), [240, 196, 82])
        XCTAssertEqual(UnifiedToggleInputAttachmentsStripView.chipWidths(visibleWidth: 500, chips: [page, file, image]), [193, 193, 82])
        XCTAssertEqual(UnifiedToggleInputAttachmentsStripView.chipWidths(visibleWidth: 400, chips: [page, file, image]), [143, 143, 82])
        XCTAssertEqual(UnifiedToggleInputAttachmentsStripView.chipWidths(visibleWidth: 480, chips: Array(repeating: image, count: 5)),
                       [82, 82, 82, 82, 82])
        let wideTitle = Limits(maximumWidth: 240, minimumContentWidth: 170)
        XCTAssertEqual(UnifiedToggleInputAttachmentsStripView.chipWidths(visibleWidth: 400, chips: [wideTitle, file, image]), [170, 116, 82])
        XCTAssertEqual(UnifiedToggleInputAttachmentsStripView.chipWidths(visibleWidth: 320, chips: Array(repeating: page, count: 4)),
                       [88, 88, 88, 88])
        XCTAssertEqual(UnifiedToggleInputAttachmentsStripView.chipWidths(visibleWidth: 400, chips: []), [])
        XCTAssertEqual(UnifiedToggleInputAttachmentsStripView.chipWidths(visibleWidth: 0, chips: [page]), [])
    }

    func testWhenOnlyPageContextIsVisibleThenChipDoesNotFillStrip() throws {
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 1024, height: UnifiedToggleInputAttachmentsStripView.Constants.stripHeight))
        let sut = UnifiedToggleInputAttachmentsStripView(usesCompactLayout: true)
        container.addSubview(sut)
        let stripWidth = sut.widthAnchor.constraint(equalToConstant: 1024)
        NSLayoutConstraint.activate([
            sut.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            sut.topAnchor.constraint(equalTo: container.topAnchor),
            sut.heightAnchor.constraint(equalToConstant: UnifiedToggleInputAttachmentsStripView.Constants.stripHeight),
            stripWidth
        ])
        sut.setPageContextChipState(.attached(title: "Carlos Niño - Wikipedia", favicon: nil))
        sut.setPageContextChipVisible(true)
        container.layoutIfNeeded()
        sut.layoutIfNeeded()

        let chip = try XCTUnwrap(firstDescendant(of: AIChatContextChipView.self, in: sut))
        XCTAssertEqual(sut.bounds.width, 1024, accuracy: 0.5)
        XCTAssertEqual(chip.bounds.width, 240, accuracy: 0.5)

        sut.setSelectionContextChips([(id: "selection", title: "Selected words", favicon: nil)])
        sut.layoutIfNeeded()
        XCTAssertEqual(chip.bounds.width, 240, accuracy: 0.5)

        stripWidth.constant = 400
        container.layoutIfNeeded()
        XCTAssertEqual(sut.bounds.width, 400, accuracy: 0.5)
        XCTAssertEqual(chip.bounds.width, 186, accuracy: 0.5)

        sut.setSelectionContextChips([])
        sut.layoutIfNeeded()
        XCTAssertEqual(chip.bounds.width, 240, accuracy: 0.5)
    }

    func testWhenFourReadableChipsCannotFitThenStripScrollsInsteadOfHidingFirstCharacter() throws {
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 360, height: UnifiedToggleInputAttachmentsStripView.Constants.stripHeight))
        let sut = UnifiedToggleInputAttachmentsStripView(usesCompactLayout: true)
        container.addSubview(sut)
        NSLayoutConstraint.activate([
            sut.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            sut.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            sut.topAnchor.constraint(equalTo: container.topAnchor),
            sut.heightAnchor.constraint(equalToConstant: UnifiedToggleInputAttachmentsStripView.Constants.stripHeight)
        ])
        sut.setPageContextChipState(.attached(title: "Wikipedia page title", favicon: nil))
        sut.setPageContextChipVisible(true)
        sut.setSelectionContextChips([(id: "selection", title: "Another page title", favicon: nil)])
        sut.addAttachment(makeFileAttachment(fileName: "Wide document name.pdf"))
        sut.addAttachment(.image(AIChatImageAttachment(image: UIImage(), fileName: "photo.jpg")))
        container.layoutIfNeeded()
        sut.layoutIfNeeded()

        let stack = try XCTUnwrap(firstDescendant(of: UIStackView.self, in: sut))
        let scrollView = try XCTUnwrap(firstDescendant(of: UIScrollView.self, in: sut))
        XCTAssertEqual(sut.bounds.width, 360, accuracy: 0.5)
        XCTAssertEqual(scrollView.bounds.width, 360, accuracy: 0.5)
        XCTAssertEqual(stack.arrangedSubviews.count, 4)
        XCTAssertGreaterThan(scrollView.contentSize.width, scrollView.bounds.width)
        for chip in stack.arrangedSubviews.dropLast() {
            let label = try XCTUnwrap(firstDescendant(of: UILabel.self, in: chip))
            let font = try XCTUnwrap(label.font)
            let text = try XCTUnwrap(label.text)
            let icon = try XCTUnwrap(label.superview?.subviews.compactMap { $0 as? UIImageView }.first(where: { !$0.isHidden }))
            let requiredText = String(text.prefix(1)) + "…"
            XCTAssertGreaterThanOrEqual(label.bounds.width, ceil((requiredText as NSString).size(withAttributes: [.font: font]).width))
            XCTAssertGreaterThanOrEqual(label.frame.minX - icon.frame.maxX, 4 - 0.5)
        }
    }

    func testWhenImageChipWidthChangesThenImageFillsChipBehindRemoveButton() throws {
        let sut = UnifiedToggleInputAttachmentThumbnailView(
            attachment: .image(AIChatImageAttachment(image: UIImage(), fileName: "photo.jpg")),
            usesCompactLayout: true)
        let imageView = try XCTUnwrap(firstDescendant(of: UIImageView.self, in: sut))
        let remove = try XCTUnwrap(firstDescendant(of: UIButton.self, in: sut))

        XCTAssertEqual(imageView.contentMode, .scaleAspectFill)
        for width: CGFloat in [44, 200] {
            sut.setWidth(width)
            sut.frame = CGRect(x: 0, y: 0, width: width, height: 44)
            sut.layoutIfNeeded()

            XCTAssertEqual(imageView.convert(imageView.bounds, to: sut), sut.bounds)
            XCTAssertTrue(imageView.frame.contains(remove.frame))
            let hitPoint = remove.convert(CGPoint(x: -7, y: -7), to: sut)
            XCTAssertTrue(sut.hitTest(hitPoint, with: nil) === remove)
        }
    }

    // Loading reads localized AIChat resources, so exercise it in the app-hosted test target.
    func testWhenNoPreferredWidthIsSetThenLoadingHugsDotsAndRestoresDefaultPill() {
        let sut = AIChatContextChipView()
        sut.configure(state: .loading)
        XCTAssertEqual(sut.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width, 59, accuracy: 0.5)

        sut.configure(state: .attached(title: "Page", favicon: nil))
        XCTAssertEqual(sut.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width, 240, accuracy: 0.5)
    }

    func testWhenStripIsCreatedAtEachContentSizeCategoryThenFontsAndMinimumWidthsScaleWithoutCap() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 240, height: UnifiedToggleInputAttachmentsStripView.Constants.stripHeight))
        let parent = UIViewController()
        window.rootViewController = parent
        // Trait propagation requires a window-backed hierarchy on iOS 17 and later.
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        let child = UIViewController()
        parent.addChild(child)
        parent.view.addSubview(child.view)
        child.view.frame = parent.view.bounds
        child.didMove(toParent: parent)

        for category: UIContentSizeCategory in [.large, .accessibilityExtraExtraExtraLarge] {
            let traits = UITraitCollection(preferredContentSizeCategory: category)
            parent.setOverrideTraitCollection(traits, forChild: child)
            child.view.setNeedsLayout()
            child.view.layoutIfNeeded()
            guard child.view.traitCollection.preferredContentSizeCategory == category else {
                XCTFail("Test host did not inherit requested content size category: \(category)")
                return
            }

            // Font factories read current traits; a controller override alone does not change those.
            var createdStrip: UnifiedToggleInputAttachmentsStripView?
            traits.performAsCurrent {
                let strip = UnifiedToggleInputAttachmentsStripView(usesCompactLayout: true)
                strip.setPageContextChipState(.attached(title: "Wikipedia", favicon: nil))
                strip.setPageContextChipVisible(true)
                strip.addAttachment(makeFileAttachment(fileName: "Wide document.pdf"))
                createdStrip = strip
            }
            let sut = try XCTUnwrap(createdStrip)
            child.view.addSubview(sut)
            defer { sut.removeFromSuperview() }
            NSLayoutConstraint.activate([
                sut.leadingAnchor.constraint(equalTo: child.view.leadingAnchor),
                sut.trailingAnchor.constraint(equalTo: child.view.trailingAnchor),
                sut.topAnchor.constraint(equalTo: child.view.topAnchor),
                sut.heightAnchor.constraint(equalToConstant: UnifiedToggleInputAttachmentsStripView.Constants.stripHeight)
            ])
            flushMainQueue()
            child.view.layoutIfNeeded()
            sut.layoutIfNeeded()

            XCTAssertEqual(sut.bounds.width, 240, accuracy: 0.5)
            let stack = try XCTUnwrap(firstDescendant(of: UIStackView.self, in: sut))
            XCTAssertEqual(stack.arrangedSubviews.count, 2)
            let expectedSize = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits).pointSize
            for chip in stack.arrangedSubviews {
                let label = try XCTUnwrap(firstDescendant(of: UILabel.self, in: chip))
                let font = try XCTUnwrap(label.font)
                XCTAssertEqual(label.traitCollection.preferredContentSizeCategory, category)
                XCTAssertTrue(label.adjustsFontForContentSizeCategory)
                XCTAssertEqual(font.pointSize, expectedSize, accuracy: 0.01)
                let compactTitleWidth = ceil(("W…" as NSString).size(withAttributes: [.font: font]).width)
                XCTAssertGreaterThanOrEqual(label.bounds.width, compactTitleWidth)
            }
        }
    }

    func test_attachmentStripScrollsToTrailingEdgeAfterAttachmentLayoutChange() throws {
        let sut = UnifiedToggleInputAttachmentsStripView()
        sut.frame = .zero
        sut.onAttachmentsChanged = {
            sut.frame = CGRect(
                x: 0,
                y: 0,
                width: 160,
                height: UnifiedToggleInputAttachmentsStripView.Constants.stripHeight
            )
        }

        (0..<6).forEach { index in
            sut.addAttachment(makeInvalidFileAttachment(fileName: "attachment-\(index)-long-name.pdf"))
        }
        flushMainQueue()
        sut.layoutIfNeeded()

        let scrollView = try XCTUnwrap(firstDescendant(of: UIScrollView.self, in: sut))
        let expectedOffset = max(scrollView.contentSize.width - scrollView.bounds.width, 0)

        XCTAssertGreaterThan(expectedOffset, 0)
        XCTAssertEqual(scrollView.contentOffset.x, expectedOffset, accuracy: 1)
    }

    func test_attachmentStripDoesNotAutoScrollWhenUserHasScrolledAwayFromTrailingEdge() throws {
        let sut = UnifiedToggleInputAttachmentsStripView()
        sut.frame = CGRect(
            x: 0,
            y: 0,
            width: 160,
            height: UnifiedToggleInputAttachmentsStripView.Constants.stripHeight
        )

        (0..<6).forEach { index in
            sut.addAttachment(makeInvalidFileAttachment(fileName: "attachment-\(index)-long-name.pdf"))
        }
        flushMainQueue()
        sut.layoutIfNeeded()
        let scrollView = try XCTUnwrap(firstDescendant(of: UIScrollView.self, in: sut))
        XCTAssertGreaterThan(scrollView.contentSize.width - scrollView.bounds.width, 0)

        scrollView.setContentOffset(.zero, animated: false)
        sut.addAttachment(makeInvalidFileAttachment(fileName: "attachment-new-long-name.pdf"))
        flushMainQueue()

        XCTAssertEqual(scrollView.contentOffset.x, 0, accuracy: 1)
    }

    func test_attachmentStripShowsPageContextChipWithoutAddingAttachment() throws {
        let sut = UnifiedToggleInputAttachmentsStripView()

        sut.setPageContextChipState(.attached(title: "DuckDuckGo", favicon: nil))
        sut.setPageContextChipVisible(true)

        XCTAssertTrue(sut.attachments.isEmpty)
        XCTAssertTrue(sut.hasVisiblePageContext)
        XCTAssertNotNil(firstDescendant(of: AIChatContextChipView.self, in: sut))
    }

    func test_attachmentStripPageContextRemoveDoesNotRemoveFileAttachment() throws {
        let sut = UnifiedToggleInputAttachmentsStripView()
        var removeCount = 0
        sut.onPageContextRemove = { removeCount += 1 }
        sut.addAttachment(makeFileAttachment())
        sut.setPageContextChipState(.attached(title: "DuckDuckGo", favicon: nil))
        sut.setPageContextChipVisible(true)

        let removeButton = try XCTUnwrap(findButton(accessibilityIdentifier: "AIChat.ContextChip.RemoveButton", in: sut))
        removeButton.sendActions(for: .touchUpInside)

        XCTAssertEqual(removeCount, 1)
        XCTAssertEqual(sut.attachments.count, 1)
        XCTAssertTrue(sut.hasVisiblePageContext)
    }

    @MainActor
    func test_visiblePageContextShowsAttachmentStripButDoesNotEnableAttachmentOnlySubmit() throws {
        let originatingURL = CurrentValueSubject<URL?, Never>(URL(string: "https://duckduckgo.com"))
        let viewModel = UnifiedToggleInputPageContextChipViewModel(
            originatingURLPublisher: originatingURL.eraseToAnyPublisher(),
            initialAttachedContext: nil,
            isAutoAttachEnabled: { true }
        )
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        let sut = UnifiedToggleInputView(handler: handler)
        sut.bindPageContextChip(to: viewModel)
        sut.applyCardLayout(.expanded(showsToggle: true, showsToolbar: true), animated: false)

        viewModel.setAttached(makePageContext(title: "DuckDuckGo", url: "https://duckduckgo.com"))
        flushMainQueue()

        let strip = try XCTUnwrap(firstDescendant(of: UnifiedToggleInputAttachmentsStripView.self, in: sut))
        XCTAssertEqual(strip.alpha, 1, accuracy: 0.001)
        XCTAssertTrue(sut.currentAttachments.isEmpty)
        XCTAssertFalse(sut.isToolbarSubmitEnabled)
    }

    @MainActor
    func test_documentPickerFailureIncludesFallbackMetadataForInvalidChip() async {
        let sut = UnifiedToggleInputAttachmentPresenter()
        let expectation = expectation(description: "file validation failed")
        let missingURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("missing-unreadable.pdf")

        sut.onFileValidationFailed = { message, metadata in
            XCTAssertEqual(message, UserText.aiChatAttachmentFileUnreadable)
            XCTAssertEqual(metadata.fileName, "missing-unreadable.pdf")
            XCTAssertEqual(metadata.mimeType, "application/pdf")
            XCTAssertNil(metadata.fileSizeBytes)
            expectation.fulfill()
        }

        let controller = UIDocumentPickerViewController(forOpeningContentTypes: [.pdf])
        sut.documentPicker(controller, didPickDocumentsAt: [missingURL])

        await fulfillment(of: [expectation], timeout: 1)
    }

    func test_floatingReturnKeyDoesNotInsertReturnForEmptyState() throws {
        let sut = UnifiedToggleInputFloatingReturnKeyViewController()
        let delegate = SpyFloatingReturnKeyDelegate()
        sut.delegate = delegate
        sut.loadViewIfNeeded()

        sut.updateState(UnifiedToggleInputFloatingReturnKeyState(
            hasText: false
        ))

        let button = try XCTUnwrap(firstDescendant(of: UIButton.self, in: sut.view))
        XCTAssertFalse(button.isEnabled)
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(delegate.returnKeyTapCount, 0)
    }

    func test_floatingReturnKeyInsertsReturnForNewAIChatTextState() throws {
        let sut = UnifiedToggleInputFloatingReturnKeyViewController()
        let delegate = SpyFloatingReturnKeyDelegate()
        sut.delegate = delegate
        sut.loadViewIfNeeded()

        let state = UnifiedToggleInputFloatingReturnKeyState(
            hasText: true,
            mode: .aiChat,
            usesFloatingReturnKey: true
        )
        XCTAssertTrue(state.canInsertReturn)
        sut.updateState(state)

        let button = try XCTUnwrap(firstDescendant(of: UIButton.self, in: sut.view))
        XCTAssertTrue(button.isEnabled)
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(delegate.returnKeyTapCount, 1)
    }

    func test_floatingReturnKeyDoesNotInsertReturnForFollowUpAIChatTextState() throws {
        let sut = UnifiedToggleInputFloatingReturnKeyViewController()
        let delegate = SpyFloatingReturnKeyDelegate()
        sut.delegate = delegate
        sut.loadViewIfNeeded()

        sut.updateState(UnifiedToggleInputFloatingReturnKeyState(
            hasText: true,
            mode: .aiChat
        ))

        let button = try XCTUnwrap(firstDescendant(of: UIButton.self, in: sut.view))
        XCTAssertFalse(button.isEnabled)
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(delegate.returnKeyTapCount, 0)
    }

    func test_floatingReturnKeyDoesNotInsertReturnForSearchTextState() throws {
        let sut = UnifiedToggleInputFloatingReturnKeyViewController()
        let delegate = SpyFloatingReturnKeyDelegate()
        sut.delegate = delegate
        sut.loadViewIfNeeded()

        sut.updateState(UnifiedToggleInputFloatingReturnKeyState(
            hasText: true,
            mode: .search
        ))

        let button = try XCTUnwrap(firstDescendant(of: UIButton.self, in: sut.view))
        XCTAssertFalse(button.isEnabled)
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(delegate.returnKeyTapCount, 0)
    }

    func test_toolbarDismissalPreservesNewPromptSubmitStyleUntilShownAgain() throws {
        let sut = UnifiedToggleInputToolbarView()
        sut.usesNewPromptSubmitStyle = true
        sut.isSubmitEnabled = true

        let submitButton = try XCTUnwrap(findButton(accessibilityLabel: UserText.aiChatToolbarSubmitButtonAccessibilityLabel, in: sut))
        XCTAssertEqual(submitButton.currentImage, DesignSystemImages.Glyphs.Size24.arrowRight)

        sut.prepareForToolbarVisibilityChange(showToolbar: false)
        sut.usesNewPromptSubmitStyle = false
        XCTAssertEqual(submitButton.currentImage, DesignSystemImages.Glyphs.Size24.arrowRight)

        sut.finalizeToolbarShown()
        XCTAssertEqual(submitButton.currentImage, DesignSystemImages.Glyphs.Size24.arrowUp)
    }

    // MARK: - Recovery-Card Submit Block

    func test_recoveryCardBlock_disablesSubmit_whenContentPresent() throws {
        let sut = UnifiedToggleInputToolbarView()
        sut.isSubmitEnabled = true
        sut.isSubmitBlockedByRecoveryCard = true

        let submitButton = try XCTUnwrap(findButton(accessibilityLabel: UserText.aiChatToolbarSubmitButtonAccessibilityLabel, in: sut))
        XCTAssertFalse(submitButton.isEnabled,
                       "Recovery card must block submit while there is submittable content")
    }

    func test_recoveryCardBlock_leavesVoiceButtonUntouched_whenNoContent() throws {
        let sut = UnifiedToggleInputToolbarView()
        sut.voiceButton = .available
        sut.isSubmitEnabled = false
        sut.isSubmitBlockedByRecoveryCard = true

        let submitButton = try XCTUnwrap(findButton(accessibilityLabel: UserText.aiChatToolbarSubmitButtonAccessibilityLabel, in: sut))
        XCTAssertTrue(submitButton.isEnabled,
                      "With no text the Voice affordance must stay active — the block only suppresses submit")
        XCTAssertEqual(submitButton.currentImage, DesignSystemImages.Glyphs.Size24.voice)
    }

    func test_clearingRecoveryCardBlock_reenablesSubmit_whenContentPresent() throws {
        let sut = UnifiedToggleInputToolbarView()
        sut.isSubmitEnabled = true
        sut.isSubmitBlockedByRecoveryCard = true
        let submitButton = try XCTUnwrap(findButton(accessibilityLabel: UserText.aiChatToolbarSubmitButtonAccessibilityLabel, in: sut))
        XCTAssertFalse(submitButton.isEnabled)

        sut.isSubmitBlockedByRecoveryCard = false

        XCTAssertTrue(submitButton.isEnabled,
                      "Clearing the recovery block re-enables submit when content is present")
    }

    func test_clearingRecoveryCardBlock_doesNotForceEnableSubmit_whenNoContent() throws {
        let sut = UnifiedToggleInputToolbarView()
        sut.isSubmitEnabled = false
        sut.isSubmitBlockedByRecoveryCard = true

        sut.isSubmitBlockedByRecoveryCard = false

        let submitButton = try XCTUnwrap(findButton(accessibilityLabel: UserText.aiChatToolbarSubmitButtonAccessibilityLabel, in: sut))
        XCTAssertFalse(submitButton.isEnabled,
                       "enableChatInput must not force-enable submit when another reason (no content) still blocks it")
    }

    func test_insertNewlineAtCursor_whenTextIsEmpty() {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        let sut = SwitchBarTextEntryView(handler: handler)

        sut.insertNewlineAtCursor()

        XCTAssertEqual(handler.currentText, "\n")
    }

    func test_insertNewlineAtCursor_whenCursorIsAtEnd() throws {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        let sut = SwitchBarTextEntryView(handler: handler)
        sut.setQueryText("hello")
        let textView = try XCTUnwrap(firstDescendant(of: UITextView.self, in: sut))
        let end = textView.endOfDocument
        textView.selectedTextRange = textView.textRange(from: end, to: end)

        sut.insertNewlineAtCursor()

        XCTAssertEqual(handler.currentText, "hello\n")
    }

    func test_insertNewlineAtCursor_whenCursorIsMidText() throws {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        let sut = SwitchBarTextEntryView(handler: handler)
        sut.setQueryText("hello")
        let textView = try XCTUnwrap(firstDescendant(of: UITextView.self, in: sut))
        let cursor = try XCTUnwrap(textView.position(from: textView.beginningOfDocument, offset: 2))
        textView.selectedTextRange = textView.textRange(from: cursor, to: cursor)

        sut.insertNewlineAtCursor()

        XCTAssertEqual(handler.currentText, "he\nllo")
    }

    func test_topAIChatTextEntryDoesNotGrowOnFirstFloatingReturnNewlineAndLegacyUXIsEnabled() {
        let expectedTopAIChatMinimumHeight: CGFloat = 68
        let handler = LegacyTextEntryMockHandler(
            currentToggleState: .aiChat,
            isTopBarPosition: true,
            isUsingFadeOutAnimation: false,
            usesExpandedAIChatTextEntryLayout: true
        )
        let sut = SwitchBarTextEntryView(handler: handler)
        sut.isExpandable = true
        prepareForFitting(sut)
        sut.setQueryText("hello")
        let initialHeight = applyFittingHeight(to: sut)

        sut.insertNewlineAtCursor()
        let heightAfterFirstNewline = applyFittingHeight(to: sut)

        XCTAssertEqual(initialHeight, expectedTopAIChatMinimumHeight, accuracy: 1)
        XCTAssertEqual(heightAfterFirstNewline, initialHeight, accuracy: 1)
    }

    func test_topAIChatPlaceholderAlignsWithTextContainerTopInset() throws {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        handler.updateBarPosition(isTop: true)
        let sut = SwitchBarTextEntryView(handler: handler)
        sut.isExpandable = true
        prepareForFitting(sut)
        applyFittingHeight(to: sut)

        let textView = try XCTUnwrap(firstDescendant(of: UITextView.self, in: sut))
        let placeholderLabel = try XCTUnwrap(firstDescendant(of: UILabel.self, in: sut))
        let expectedPlaceholderMinY = textView.convert(CGPoint(x: 0, y: textView.textContainerInset.top), to: sut).y

        XCTAssertFalse(placeholderLabel.isHidden)
        XCTAssertEqual(placeholderLabel.frame.minY, expectedPlaceholderMinY, accuracy: 1)
        XCTAssertEqual(textView.textContainerInset.left, 16, accuracy: 1)
    }

    func test_collapsedAIChatPlaceholderStaysVerticallyCenteredInPill() throws {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        let sut = SwitchBarTextEntryView(handler: handler)
        prepareForFitting(sut, height: 48)
        applyFittingHeight(to: sut, height: 48)

        let textView = try XCTUnwrap(firstDescendant(of: UITextView.self, in: sut))
        let placeholderLabel = try XCTUnwrap(firstDescendant(of: UILabel.self, in: sut))

        XCTAssertFalse(placeholderLabel.isHidden)
        XCTAssertEqual(placeholderLabel.center.y, textView.center.y, accuracy: 1)
    }

    func test_expandedSearchPlaceholderStaysVerticallyCenteredInPill() throws {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        handler.setToggleState(.search)
        let sut = SwitchBarTextEntryView(handler: handler)
        sut.isExpandable = true
        prepareForFitting(sut, height: 48)
        applyFittingHeight(to: sut, height: 48)

        let textView = try XCTUnwrap(firstDescendant(of: UITextView.self, in: sut))
        let placeholderLabel = try XCTUnwrap(firstDescendant(of: UILabel.self, in: sut))

        XCTAssertFalse(placeholderLabel.isHidden)
        XCTAssertEqual(placeholderLabel.center.y, textView.center.y, accuracy: 1)
    }

    func test_bottomAIChatPlaceholderStaysVerticallyCenteredInPill() throws {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        handler.updateBarPosition(isTop: false)
        let sut = SwitchBarTextEntryView(handler: handler)
        sut.isExpandable = true
        prepareForFitting(sut, height: 48)
        applyFittingHeight(to: sut, height: 48)

        let textView = try XCTUnwrap(firstDescendant(of: UITextView.self, in: sut))
        let placeholderLabel = try XCTUnwrap(firstDescendant(of: UILabel.self, in: sut))

        XCTAssertFalse(placeholderLabel.isHidden)
        XCTAssertEqual(placeholderLabel.center.y, textView.center.y, accuracy: 1)
    }

    func test_legacyNonFadeOutTopAIChatTextEntryStaysCompactWhenExpandable() throws {
        let handler = LegacyTextEntryMockHandler(
            currentToggleState: .aiChat,
            isTopBarPosition: true,
            isUsingFadeOutAnimation: false
        )
        let sut = SwitchBarTextEntryView(handler: handler)
        sut.isExpandable = true
        prepareForFitting(sut, height: 44)
        let height = applyFittingHeight(to: sut, height: 44)

        let textView = try XCTUnwrap(firstDescendant(of: UITextView.self, in: sut))
        let placeholderLabel = try XCTUnwrap(firstDescendant(of: UILabel.self, in: sut))

        XCTAssertEqual(height, 44, accuracy: 1)
        XCTAssertFalse(placeholderLabel.isHidden)
        XCTAssertEqual(placeholderLabel.center.y, textView.center.y, accuracy: 1)
    }

    func test_legacyExpandedAIChatLayoutTopPlaceholderAlignsWithTextContainerTopInset() throws {
        let handler = LegacyTextEntryMockHandler(
            currentToggleState: .aiChat,
            isTopBarPosition: true,
            isUsingFadeOutAnimation: true,
            usesExpandedAIChatTextEntryLayout: true
        )
        let sut = SwitchBarTextEntryView(handler: handler)
        sut.isExpandable = true
        prepareForFitting(sut)
        let height = applyFittingHeight(to: sut)

        let textView = try XCTUnwrap(firstDescendant(of: UITextView.self, in: sut))
        let placeholderLabel = try XCTUnwrap(firstDescendant(of: UILabel.self, in: sut))
        let expectedPlaceholderMinY = textView.convert(CGPoint(x: 0, y: textView.textContainerInset.top), to: sut).y

        XCTAssertEqual(height, 68, accuracy: 1)
        XCTAssertFalse(placeholderLabel.isHidden)
        XCTAssertEqual(placeholderLabel.frame.minY, expectedPlaceholderMinY, accuracy: 1)
        XCTAssertEqual(textView.textContainerInset.left, 12, accuracy: 1)
    }

    func test_barPositionChangeRefreshesExpandedAIChatPose() {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        handler.updateBarPosition(isTop: false)
        let sut = SwitchBarTextEntryView(handler: handler)
        sut.isExpandable = true
        prepareForFitting(sut, height: 44)

        XCTAssertEqual(applyFittingHeight(to: sut, height: 44), 44, accuracy: 1)

        handler.updateBarPosition(isTop: true)
        sut.updatePoseForCurrentState()

        XCTAssertEqual(applyFittingHeight(to: sut), 51, accuracy: 1)
    }

    func test_expandedPlaceholderAlignmentUpdatesWhenToggleSwitchesMode() throws {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        handler.updateBarPosition(isTop: true)
        let sut = SwitchBarTextEntryView(handler: handler)
        sut.isExpandable = true
        prepareForFitting(sut)
        applyFittingHeight(to: sut)

        let textView = try XCTUnwrap(firstDescendant(of: UITextView.self, in: sut))
        let placeholderLabel = try XCTUnwrap(firstDescendant(of: UILabel.self, in: sut))
        let expectedPlaceholderMinY = textView.convert(CGPoint(x: 0, y: textView.textContainerInset.top), to: sut).y

        XCTAssertEqual(placeholderLabel.frame.minY, expectedPlaceholderMinY, accuracy: 1)

        handler.setToggleState(.search)
        flushMainQueue()
        applyFittingHeight(to: sut)

        XCTAssertEqual(placeholderLabel.center.y, textView.center.y, accuracy: 1)

        handler.setToggleState(.aiChat)
        flushMainQueue()
        applyFittingHeight(to: sut)

        XCTAssertEqual(placeholderLabel.frame.minY, expectedPlaceholderMinY, accuracy: 1)
    }

    func test_clearButtonStaysPinnedToTopLineWhenTextEntryExpands() throws {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        handler.updateBarPosition(isTop: true)
        let sut = SwitchBarTextEntryView(handler: handler)
        sut.isExpandable = true
        prepareForFitting(sut)
        sut.setQueryText("hello")
        let initialHeight = applyFittingHeight(to: sut)
        let clearButton = try XCTUnwrap(findButton(accessibilityLabel: "Clear text", in: sut))
        let initialClearButtonMinY = clearButton.convert(clearButton.bounds, to: sut).minY

        sut.insertNewlineAtCursor()
        sut.insertNewlineAtCursor()
        let expandedHeight = applyFittingHeight(to: sut)
        let expandedClearButtonMinY = clearButton.convert(clearButton.bounds, to: sut).minY

        XCTAssertGreaterThan(expandedHeight, initialHeight)
        XCTAssertEqual(expandedClearButtonMinY, initialClearButtonMinY, accuracy: 1)
    }

    func test_topAIChatToggleDoesNotCompressWhenFloatingReturnExpandsTextEntry() throws {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        let sut = UnifiedToggleInputView(handler: handler)
        sut.handlerIsTopBarPosition = true
        sut.applyCardLayout(.expanded(showsToggle: true, showsToolbar: true), animated: false)
        prepareForFitting(sut, width: 402, height: 192)
        applyFittingHeight(to: sut, width: 402)
        sut.onNeedsHierarchyLayout = { [weak sut] in
            guard let sut else { return }
            self.applyFittingHeight(to: sut, width: 402)
        }
        sut.text = "hello"
        applyFittingHeight(to: sut, width: 402)
        let duckAIButton = try XCTUnwrap(findButton(accessibilityIdentifier: "AddressBar.Button.DuckAI", in: sut))

        sut.insertNewlineAtCursor()
        sut.insertNewlineAtCursor()
        sut.layoutIfNeeded()

        XCTAssertEqual(duckAIButton.frame.height, 36, accuracy: 1)
    }

    func test_topAIChatHierarchyLayoutCallbackFiresSynchronouslyWhenNewlineExpandsTextEntry() {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        let sut = UnifiedToggleInputView(handler: handler)
        sut.handlerIsTopBarPosition = true
        sut.applyCardLayout(.expanded(showsToggle: true, showsToolbar: true), animated: false)
        prepareForFitting(sut, width: 402, height: 192)
        applyFittingHeight(to: sut, width: 402)
        sut.text = "hello"
        applyFittingHeight(to: sut, width: 402)

        var callbacks = 0
        sut.onNeedsHierarchyLayout = { callbacks += 1 }
        sut.insertNewlineAtCursor()
        sut.insertNewlineAtCursor()

        XCTAssertGreaterThan(callbacks, 0)
    }

    func testDynamicTypeResizesInteractedEmptyInputAndReportsNewHeight() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let parent = UIViewController()
        window.rootViewController = parent
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        let child = UIViewController()
        parent.addChild(child)
        parent.view.addSubview(child.view)
        child.view.frame = parent.view.bounds
        child.didMove(toParent: parent)
        let initialTraits = UITraitCollection(preferredContentSizeCategory: .large)
        parent.setOverrideTraitCollection(initialTraits, forChild: child)
        var input: UnifiedToggleInputView?
        initialTraits.performAsCurrent {
            input = UnifiedToggleInputView(handler: UnifiedToggleInputHandler(isVoiceSearchEnabled: false))
        }
        let sut = try XCTUnwrap(input)
        child.view.addSubview(sut)
        sut.applyCardLayout(.expanded(showsToggle: true, showsToolbar: true), animated: false)
        prepareForFitting(sut, width: 390, height: 200)
        flushMainQueue()
        let initialHeight = applyFittingHeight(to: sut, width: 390)
        let entry = try XCTUnwrap(firstDescendant(of: SwitchBarTextEntryView.self, in: sut))
        let textView = try XCTUnwrap(firstDescendant(of: UITextView.self, in: entry))
        let initialFontSize = try XCTUnwrap(textView.font).pointSize
        entry.hasBeenInteractedWith = true
        var reportedHeights = [CGFloat]()
        sut.onNeedsHierarchyLayout = { [weak sut] in
            guard let sut else { return }
            reportedHeights.append(self.applyFittingHeight(to: sut, width: 390))
        }

        parent.setOverrideTraitCollection(UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge), forChild: child)
        child.view.setNeedsLayout()
        child.view.layoutIfNeeded()
        flushMainQueue()
        let resizedHeight = applyFittingHeight(to: sut, width: 390)
        let resizedFontSize = try XCTUnwrap(textView.font).pointSize
        XCTAssertGreaterThan(resizedFontSize, initialFontSize)
        XCTAssertGreaterThan(resizedHeight, initialHeight)
        XCTAssertEqual(try XCTUnwrap(reportedHeights.last), resizedHeight, accuracy: 1,
                       "The focused content must receive the resized input height after Dynamic Type changes")
    }

    func test_flankedAIChatShadowUsesTransparentBlackTokenInDarkMode() throws {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        let sut = UnifiedToggleInputView(handler: handler)
        sut.overrideUserInterfaceStyle = .dark
        sut.applyCardLayout(.flanked(.all), animated: false)
        prepareForFitting(sut, width: 402, height: 80)

        let shadowView = try XCTUnwrap(firstDescendant(of: CompositeShadowView.self, in: sut))
        let rimShadowLayer = try XCTUnwrap(shadowView.subviews.first { $0.layer.name == "rim" }?.layer)
        let expectedShadowColor = UIColor(designSystemColor: .shadowSecondary).resolvedColor(with: sut.traitCollection)

        XCTAssertFalse(shadowView.isHidden)
        assertColor(rimShadowLayer.shadowColor, equals: expectedShadowColor)
    }

    private let longURL = "https://www.cinemark.com/theatres/ca-playa-vista/cinemark-playa-vista-and-xd?showDate=2026-06-12"

    // A long URL expands to multiple lines once the user taps in, so the caret can reach its end to
    // edit — in search mode too (the single-line gating from #5373/#5429 was reverted; see isUnexpandedURL).
    func test_urlExpandsHeightInSearchModeAfterUserTap() {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        handler.setToggleState(.search)
        let sut = SwitchBarTextEntryView(handler: handler)
        sut.style = .singleLine // UnifiedToggleInputView sets singleLine for search mode
        sut.isExpandable = true
        prepareForFitting(sut)
        sut.setQueryText(longURL)
        let singleLineHeight = applyFittingHeight(to: sut)

        sut.hasBeenInteractedWith = true
        sut.updatePoseForCurrentState()
        let heightAfterTap = applyFittingHeight(to: sut)

        XCTAssertEqual(heightAfterTap, singleLineHeight, accuracy: 1)
    }

    func test_urlCanExpandInAIChatModeAfterUserTap() {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false)
        handler.setToggleState(.aiChat)
        let sut = SwitchBarTextEntryView(handler: handler)
        sut.isExpandable = true
        prepareForFitting(sut)
        sut.setQueryText(longURL)
        let singleLineHeight = applyFittingHeight(to: sut)

        sut.hasBeenInteractedWith = true
        sut.updatePoseForCurrentState()
        let heightAfterTap = applyFittingHeight(to: sut)

        XCTAssertGreaterThan(heightAfterTap, singleLineHeight)
    }

    // Search-only: UTI shown without a toggle (AI chat unavailable), but the handler keeps its
    // `.aiChat` default toggle state. A tapped URL expands to multiple lines so the user can edit
    // its end — matching AI chat mode. (The single-line gating for this case was reverted; see
    // isUnexpandedURL.)
    func test_urlExpandsHeightInSearchOnlyModeAfterUserTap() {
        let handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false, isToggleEnabled: false)
        let sut = SwitchBarTextEntryView(handler: handler)
        sut.style = .singleLine // UnifiedToggleInputView sets singleLine for toggle-disabled mode
        sut.isExpandable = true
        prepareForFitting(sut)
        sut.setQueryText(longURL)
        let singleLineHeight = applyFittingHeight(to: sut)

        sut.hasBeenInteractedWith = true
        sut.updatePoseForCurrentState()
        let heightAfterTap = applyFittingHeight(to: sut)

        XCTAssertEqual(heightAfterTap, singleLineHeight, accuracy: 1)
    }

    private func flushMainQueue() {
        let expectation = expectation(description: "main queue flushed")
        DispatchQueue.main.async {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1)
    }

    // MARK: - Resting side margin

    /// A 402pt-wide Duck.ai row at rest: fire and Chats leading, menu trailing. Buttons are 48pt with 8pt to the card.
    /// In a window, so changed constants reach the next layout pass.
    private func makeRestingRow(_ layout: UnifiedToggleInputCardLayout = .flanked(.all)) -> UnifiedToggleInputView {
        let sut = UnifiedToggleInputView(handler: UnifiedToggleInputHandler(isVoiceSearchEnabled: false))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.addSubview(sut)
        addTeardownBlock { sut.removeFromSuperview() }
        sut.isAITab = true
        sut.frame = CGRect(x: 0, y: 0, width: 402, height: UnifiedToggleInputView.aiTabCollapsedFooterHeight)
        sut.applyCardLayout(layout, animated: false)
        sut.setFlankingAccessoriesVisible(layout.flankingAccessories)
        sut.layoutIfNeeded()
        return sut
    }

    private func menuButton(in view: UnifiedToggleInputView) throws -> UIButton {
        try XCTUnwrap(allDescendants(of: UIButton.self, in: view).first { $0.accessibilityLabel == UserText.menuButtonHint })
    }

    func testWhenRestingSideMarginIsSetThenFlankedRowSitsThatFarFromEachEdge() throws {
        let sut = makeRestingRow()

        sut.restingSideMargin = 28
        sut.layoutIfNeeded()

        XCTAssertEqual(sut.aiTabFireButton.frame.minX, 28)
        XCTAssertEqual(sut.aiTabChatsButton.frame.minX, 28)
        XCTAssertEqual(try menuButton(in: sut).frame.maxX, 402 - 28)
        XCTAssertEqual(sut.cardFrame(in: sut).minX, 28 + 48 + 8)
        XCTAssertEqual(sut.cardFrame(in: sut).maxX, 402 - 28 - 48 - 8)
    }

    func testWhenRestingSideMarginIsClearedThenFlankedRowReturnsToSixteenPoints() throws {
        let sut = makeRestingRow()
        sut.restingSideMargin = 28
        sut.layoutIfNeeded()

        sut.restingSideMargin = nil
        sut.layoutIfNeeded()

        XCTAssertEqual(sut.aiTabFireButton.frame.minX, 16)
        XCTAssertEqual(try menuButton(in: sut).frame.maxX, 402 - 16)
        XCTAssertEqual(sut.cardFrame(in: sut).minX, 16 + 48 + 8)
        XCTAssertEqual(sut.cardFrame(in: sut).maxX, 402 - 16 - 48 - 8)
    }

    func testWhenRestingSideMarginIsSetBeforeFlankingThenFlankedRowUsesIt() throws {
        let sut = makeRestingRow(.collapsed)
        sut.restingSideMargin = 24

        sut.applyCardLayout(.flanked(.all), animated: false)
        sut.setFlankingAccessoriesVisible(.all)
        sut.layoutIfNeeded()

        XCTAssertEqual(sut.aiTabFireButton.frame.minX, 24)
        XCTAssertEqual(try menuButton(in: sut).frame.maxX, 402 - 24)
    }

    func testWhenOnlyFireFlanksThenTheOtherSideOfTheCardUsesRestingSideMargin() {
        let sut = makeRestingRow(.flanked(.fire))

        sut.restingSideMargin = 28
        sut.layoutIfNeeded()

        XCTAssertEqual(sut.cardFrame(in: sut).minX, 28 + 48 + 8)
        XCTAssertEqual(sut.cardFrame(in: sut).maxX, 402 - 28)
    }

    func testWhenCollapsedThenCardUsesRestingSideMargin() {
        let sut = makeRestingRow(.collapsed)

        sut.restingSideMargin = 28
        sut.layoutIfNeeded()

        XCTAssertEqual(sut.cardFrame(in: sut).minX, 28)
        XCTAssertEqual(sut.cardFrame(in: sut).maxX, 402 - 28)
    }

    func testWhenExpandedThenRestingSideMarginDoesNotMoveTheCard() {
        let sut = makeRestingRow()
        sut.applyCardLayout(.expanded(showsToggle: false, showsToolbar: false), animated: false)
        applyFittingHeight(to: sut, width: 402)
        let expandedCard = sut.cardFrame(in: sut)

        sut.restingSideMargin = 28
        applyFittingHeight(to: sut, width: 402)

        XCTAssertEqual(sut.cardFrame(in: sut).minX, expandedCard.minX)
        XCTAssertEqual(sut.cardFrame(in: sut).maxX, expandedCard.maxX)
    }

    func testRestingCardSitsRestingCardBottomMarginAboveTheViewBottomInBothRestingLayouts() {
        for layout in [UnifiedToggleInputCardLayout.collapsed, .flanked(.all), .flanked(.fire)] {
            let sut = makeRestingRow(layout)
            XCTAssertEqual(sut.bounds.maxY - sut.cardFrame(in: sut).maxY, UnifiedToggleInputView.restingCardBottomMargin, "\(layout)")
        }
    }

    private func activeCardHorizontalInset(in view: UnifiedToggleInputView) -> CGFloat? {
        view.constraints.first { constraint in
            constraint.isActive
                && constraint.firstAttribute == .leading
                && constraint.secondAttribute == .leading
                && constraint.secondItem === view
                && (constraint.firstItem as? UIView)?.isUserInteractionEnabled == false
        }?.constant
    }

    private func prepareForFitting(_ view: UIView, width: CGFloat = 320, height: CGFloat = 68) {
        view.frame = CGRect(x: 0, y: 0, width: width, height: height)
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    @discardableResult
    private func applyFittingHeight(to view: UIView, width: CGFloat = 320, height proposedHeight: CGFloat = UIView.layoutFittingCompressedSize.height) -> CGFloat {
        let height = view.systemLayoutSizeFitting(
            CGSize(width: width, height: proposedHeight),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        view.frame = CGRect(x: 0, y: 0, width: width, height: height)
        view.setNeedsLayout()
        view.layoutIfNeeded()
        return height
    }

    private func makeInvalidFileAttachment(
        fileName: String = "invalid.pdf",
        validationMessage: String = UserText.aiChatAttachmentFileTooManyPages(maxPagesPerFile: 15)
    ) -> UnifiedToggleInputAttachment {
        .invalidFile(
            UnifiedToggleInputInvalidFileAttachment(
                fileName: fileName,
                mimeType: "application/pdf",
                fileSizeBytes: 1_000,
                validationMessage: validationMessage
            )
        )
    }

    private func makeFileAttachment(fileName: String = "valid.pdf") -> UnifiedToggleInputAttachment {
        .file(
            AIChatFileAttachment(
                data: Data(repeating: 0, count: 1_000),
                fileName: fileName,
                mimeType: "application/pdf",
                fileSizeBytes: 1_000,
                pageCount: 1
            )
        )
    }

    private func makePageContext(title: String, url: String) -> AIChatPageContext {
        let data = AIChatPageContextData(title: title, favicon: [], url: url, content: "", truncated: false, fullContentLength: 0)
        return AIChatPageContext(contextData: data, favicon: nil)
    }

    private func allDescendants<T: UIView>(of type: T.Type, in view: UIView) -> [T] {
        view.subviews.flatMap { [$0 as? T].compactMap { $0 } + allDescendants(of: type, in: $0) }
    }

    private func firstDescendant<T: UIView>(of type: T.Type, in view: UIView) -> T? {
        if let match = view as? T {
            return match
        }

        for subview in view.subviews {
            if let match = firstDescendant(of: type, in: subview) {
                return match
            }
        }

        return nil
    }

    private func findButton(accessibilityLabel: String, in view: UIView) -> UIButton? {
        findButton(in: view) { $0.accessibilityLabel == accessibilityLabel }
    }

    private func findButton(accessibilityIdentifier: String, in view: UIView) -> UIButton? {
        findButton(in: view) { $0.accessibilityIdentifier == accessibilityIdentifier }
    }

    private func findButton(in view: UIView, where matches: (UIButton) -> Bool) -> UIButton? {
        if let button = view as? UIButton, matches(button) {
            return button
        }

        for subview in view.subviews {
            if let button = findButton(in: subview, where: matches) {
                return button
            }
        }

        return nil
    }

    private func assertColor(_ actualColor: CGColor?, equals expectedColor: UIColor, file: StaticString = #filePath, line: UInt = #line) {
        guard let actualColor else {
            XCTFail("Expected color", file: file, line: line)
            return
        }

        let actualComponents = rgbaComponents(of: UIColor(cgColor: actualColor))
        let expectedComponents = rgbaComponents(of: expectedColor)

        XCTAssertEqual(actualComponents.red, expectedComponents.red, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(actualComponents.green, expectedComponents.green, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(actualComponents.blue, expectedComponents.blue, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(actualComponents.alpha, expectedComponents.alpha, accuracy: 0.001, file: file, line: line)
    }

    private func rgbaComponents(of color: UIColor) -> (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return (red, green, blue, alpha)
    }
}

private final class SpyFloatingReturnKeyDelegate: UnifiedToggleInputFloatingReturnKeyDelegate {
    var returnKeyTapCount = 0

    func floatingReturnKeyDidTap() {
        returnKeyTapCount += 1
    }
}

private final class LegacyTextEntryMockHandler: SwitchBarHandling {
    var currentText: String = ""
    var currentToggleState: TextEntryMode
    var isVoiceSearchEnabled: Bool = false
    var hasUserInteractedWithText: Bool = false
    var isCurrentTextValidURL: Bool = false
    var buttonState: SwitchBarButtonState = .noButtons
    var isTopBarPosition: Bool
    var isToggleEnabled: Bool = true
    var isFireTab: Bool = false
    var isUsingExpandedBottomBarHeight: Bool = false
    var isUsingFadeOutAnimation: Bool
    var usesExpandedAIChatTextEntryLayout: Bool
    var usesLegacyLayoutMetrics: Bool
    var shouldDisableAutocorrectOnEmpty: Bool = false
    var hidesVoiceButton: Bool = false
    var hasSubmittedPrompt: Bool = false
    var modeParameters: [String: String] = [:]

    var hasSubmittedPromptPublisher: AnyPublisher<Bool, Never> { Just(false).eraseToAnyPublisher() }
    var currentTextPublisher: AnyPublisher<String, Never> { Empty().eraseToAnyPublisher() }
    var toggleStatePublisher: AnyPublisher<TextEntryMode, Never> { Empty().eraseToAnyPublisher() }
    var textSubmissionPublisher: AnyPublisher<(text: String, mode: TextEntryMode, trigger: TextSubmissionTrigger), Never> { Empty().eraseToAnyPublisher() }
    var microphoneButtonTappedPublisher: AnyPublisher<Void, Never> { Empty().eraseToAnyPublisher() }
    var clearButtonTappedPublisher: AnyPublisher<Void, Never> { Empty().eraseToAnyPublisher() }
    var hasUserInteractedWithTextPublisher: AnyPublisher<Bool, Never> { Empty().eraseToAnyPublisher() }
    var isCurrentTextValidURLPublisher: AnyPublisher<Bool, Never> { Empty().eraseToAnyPublisher() }
    var currentButtonStatePublisher: AnyPublisher<SwitchBarButtonState, Never> { Empty().eraseToAnyPublisher() }

    init(currentToggleState: TextEntryMode,
         isTopBarPosition: Bool,
         isUsingFadeOutAnimation: Bool,
         usesExpandedAIChatTextEntryLayout: Bool = false,
         usesLegacyLayoutMetrics: Bool = true) {
        self.currentToggleState = currentToggleState
        self.isTopBarPosition = isTopBarPosition
        self.isUsingFadeOutAnimation = isUsingFadeOutAnimation
        self.usesExpandedAIChatTextEntryLayout = usesExpandedAIChatTextEntryLayout
        self.usesLegacyLayoutMetrics = usesLegacyLayoutMetrics
    }

    func updateCurrentText(_ text: String) {
        currentText = text
    }

    func submitText(_ text: String) {}

    func setToggleState(_ state: TextEntryMode) {
        currentToggleState = state
    }

    func clearText() {}

    func microphoneButtonTapped() {}

    func markUserInteraction() {}

    func clearButtonTapped() {}

    func updateBarPosition(isTop: Bool) {
        isTopBarPosition = isTop
    }
}
