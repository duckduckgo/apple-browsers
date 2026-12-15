//
//  FocusedCardSlot.swift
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

/// The constraint layouts a focused card switches between under a top address bar; the owner of the constraints applies them.
protocol FocusedCardSlotLayouts: AnyObject {
    func applyCardTopLayout()
    func applyCardAboveKeyboardLayout()
    /// The resting address bar at the top, laid out unseen while a copy of the card sinks away.
    func applyRestingAddressBarLayout()
    /// Runs inside the dismiss animation: the resting address bar fades in where the card left the top.
    func revealRestingAddressBar()
}

/// Where the focused card's layout is under a top address bar, how it gets there, and the top bar that takes over
/// the card's back control under either address bar.
final class FocusedCardSlot {

    private enum Layout {
        case top
        case aboveKeyboard
    }

    private var layout: Layout = .top

    private var showsTopBar = false {
        didSet { setTopBarShown(showsTopBar) }
    }

    /// The card's layout is above the keyboard, which also holds through the dismiss that takes it back.
    var isAboveKeyboard: Bool { layout == .aboveKeyboard }

    private unowned let layouts: FocusedCardSlotLayouts
    private let mover: FocusedCardMover
    private let card: UIView
    private let space: UIView
    /// The full-screen layer the top bar must stay above.
    private let topBarFloor: UIView
    /// Builds the top bar the first time a placement shows it.
    var makeTopBar: (() -> FocusedInputTopBarView)?
    private var topBar: FocusedInputTopBarView?

    init(layouts: FocusedCardSlotLayouts, card: UIView, input: UIView, space: UIView, topBarFloor: UIView) {
        self.layouts = layouts
        self.mover = FocusedCardMover(card: card, input: input, space: space)
        self.card = card
        self.space = space
        self.topBarFloor = topBarFloor
    }

    // MARK: - Transitions

    /// A focus places the card: above the keyboard from the start, or at the top.
    func show(at placement: FocusedInputPlacement, entry: FocusedCardEntry) {
        mover.stop()
        switch placement {
        case .aboveKeyboardUnderTopBar:
            arriveAboveKeyboard(entry)
        case .top, .bottom, .bottomUnderTopBar:
            settle(at: .top)
        }
        showsTopBar = placement.movesBackToTopBar
    }

    /// A card beside a bottom address bar stays put; only the top bar comes and goes with the placement.
    func placeBesideBottomBar(_ placement: FocusedInputPlacement) {
        showsTopBar = placement.movesBackToTopBar
    }

    /// The one real card moves between the top bar and the keyboard while it resizes; a crossfade between two
    /// copies would read as a doubled view. `animations` run on the card's motion.
    func move(to placement: FocusedInputPlacement, motion: FocusedCardMotion, animations: @escaping () -> Void) -> FocusedCardGlide {
        let target: Layout = placement == .aboveKeyboardUnderTopBar ? .aboveKeyboard : .top
        let applyLayout = { self.applyLayout(target) }
        layout = target
        showsTopBar = placement.movesBackToTopBar
        switch motion {
        case .glide:
            return mover.glide(applyLayout: applyLayout, animations: animations)
        case .withRunningAnimation(let duration):
            mover.move(applyLayout: applyLayout, animations: animations)
            return FocusedCardGlide(arrivalTime: duration, travel: 0)
        }
    }

    /// The NTP return travels from the top layout, with the card kept where it is on screen; measure the return after this.
    func leaveKeyboardForInlineReturn() {
        showsTopBar = false
        guard layout == .aboveKeyboard else { return }
        mover.applyLayoutKeepingInputInPlace(layouts.applyCardTopLayout)
        layout = .top
    }

    /// Runs inside the dismiss animation. A card landing on the address bar travels back up into it, as the
    /// New Tab Page's does; otherwise it sinks away while the address bar fades in at the top.
    func leaveKeyboardForDismiss(entry: FocusedCardEntry, landsOnAddressBar: Bool) {
        showsTopBar = false
        guard layout == .aboveKeyboard else { return }
        if entry == .travelsWithPage || landsOnAddressBar {
            layouts.applyCardTopLayout()
        } else {
            mover.sinkAway(by: space.bounds.maxY - card.frame.maxY, applyLayout: layouts.applyRestingAddressBarLayout)
            layouts.revealRestingAddressBar()
        }
        layout = .top
    }

    /// The dismiss finished; a card that didn't travel back takes the top layout at once.
    func finishDismiss() {
        guard layout == .aboveKeyboard else { return }
        UIView.performWithoutAnimation {
            settle(at: .top)
            space.layoutIfNeeded()
        }
    }

    /// The input left the screen: whatever the card was doing, it is back at the top.
    func reset() {
        mover.stop()
        settle(at: .top)
        showsTopBar = false
    }

    /// For an exit whose next screen draws the same bar: it goes at once instead of folding away.
    func hideTopBarInPlace() {
        topBar?.hideInPlace()
    }

    // MARK: - Private

    private func arriveAboveKeyboard(_ entry: FocusedCardEntry) {
        switch entry {
        case .travelsWithPage:
            layouts.applyCardAboveKeyboardLayout()
        case .staysAtKeyboard:
            mover.appear(applyLayout: layouts.applyCardAboveKeyboardLayout)
        }
        layout = .aboveKeyboard
    }

    private func settle(at target: Layout) {
        guard layout != target else { return }
        applyLayout(target)
        layout = target
    }

    private func applyLayout(_ target: Layout) {
        switch target {
        case .top: layouts.applyCardTopLayout()
        case .aboveKeyboard: layouts.applyCardAboveKeyboardLayout()
        }
    }

    /// Appears as the card leaves the top, in step with the content behind the card, which crossfades rather than moves.
    private func setTopBarShown(_ shown: Bool) {
        guard let bar = shown ? topBar ?? installTopBar() : topBar else { return }
        if shown {
            // Focus re-stacks the full-screen focused layers, so the bar goes back above them.
            space.insertSubview(bar, aboveSubview: topBarFloor)
        }
        bar.setShown(shown)
    }

    private func installTopBar() -> FocusedInputTopBarView? {
        guard let bar = makeTopBar?() else { return nil }
        space.insertSubview(bar, aboveSubview: topBarFloor)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: space.safeAreaLayoutGuide.topAnchor),
            bar.leadingAnchor.constraint(equalTo: space.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: space.trailingAnchor),
        ])
        topBar = bar
        return bar
    }
}

/// How the card reaches a new slot: its own glide for a mode switch, or the timing of an animation already
/// running that moves the whole screen, such as a rotation.
enum FocusedCardMotion {
    case glide
    case withRunningAnimation(duration: TimeInterval)
}
