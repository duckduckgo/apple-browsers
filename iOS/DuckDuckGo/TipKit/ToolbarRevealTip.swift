//
//  ToolbarRevealTip.swift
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

import AppEnvironment
import DesignResourcesKit
import DesignResourcesKitIcons
import FoundationExtensions
import SwiftUI
import TipKit
import UIKit

@available(iOS 26.0, *)
private struct ToolbarRevealTip: Tip {
    let kind: ToolbarRevealTipPresenter.Kind
    let round: ToolbarRevealTipHistory.Round

    var id: String {
        let initialID = "ToolbarRevealTip.\(kind.rawValue)"
        return round == .initial ? initialID : initialID + ".reminder"
    }

    private func resolvedStatus() async -> Tips.Status {
        await statusUpdates.first { $0 != .pending } ?? .pending
    }

    @MainActor
    static func eligibleTip(for kind: ToolbarRevealTipPresenter.Kind, history: ToolbarRevealTipHistory) async -> Self? {
        let initial = Self(kind: kind, round: .initial)
        let initialStatus = await initial.resolvedStatus()
        let menuButtonInvalidated = kind == .menu ? await Self(kind: .menuButton, round: .initial).resolvedStatus().isInvalidated : false
        guard !Task.isCancelled,
              let round = history.round(for: kind, on: Date(), initialTipInvalidated: initialStatus.isInvalidated,
                                        initialMenuButtonInvalidated: menuButtonInvalidated) else { return nil }
        if round == .initial {
            return initialStatus == .available ? initial : nil
        }
        let reminder = Self(kind: kind, round: .reminder)
        return await reminder.resolvedStatus() == .available ? reminder : nil
    }

    var title: Text {
        switch kind {
        case .scroll, .menu:
            Text(verbatim: NotLocalizedString("toolbar.reveal.tip", value: "Tap the address to show toolbars", comment: "Collapsed toolbar capsule tip"))
        case .menuButton:
            Text(verbatim: NotLocalizedString("toolbar.menu.tip", value: "Hide the toolbars", comment: "Browsing menu button tip title"))
        }
    }

    var message: Text? {
        guard kind == .menuButton else { return nil }
        return Text(verbatim: NotLocalizedString("toolbar.menu.tip.message",
                                                 value: "Give this site the whole screen with Hide Toolbars in the menu. Tap the address to bring them back.",
                                                 comment: "Browsing menu button tip message"))
    }

    var image: Image? {
        Image(uiImage: DesignSystemImages.Glyphs.Size24.expand).renderingMode(.template)
    }

    var options: [TipOption] {
        if kind != .menuButton { Tips.MaxDisplayCount(1) }
    }
}

@available(iOS 26.0, *)
private extension Tips.Status {
    var isInvalidated: Bool {
        if case .invalidated = self { return true }
        return false
    }
}

struct ToolbarRevealTipHistory {
    enum Round: CaseIterable {
        case initial
        case reminder
    }

    private let defaults: UserDefaults
    private let calendar: Calendar
    private static let menuButtonLastPresentedKey = "ToolbarRevealTip.menuButton.lastPresented"

    init(defaults: UserDefaults, calendar: Calendar = .autoupdatingCurrent) {
        self.defaults = defaults
        self.calendar = calendar
    }

    func round(for kind: ToolbarRevealTipPresenter.Kind, on date: Date,
               initialTipInvalidated: Bool, initialMenuButtonInvalidated: Bool = false) -> Round? {
        // The menu-button tip already explains how to reveal the toolbars.
        let lastMenuTip = defaults.object(forKey: Self.menuButtonLastPresentedKey) as? Date
        if kind == .menu, let lastPresented = lastMenuTip,
           calendar.isDate(lastPresented, inSameDayAs: date) {
            return nil
        }
        if let firstPresentation = defaults.object(forKey: kind.firstPresentationKey) as? Date {
            if kind == .menuButton, let lastMenuTip, lastMenuTip != firstPresentation { return nil }
            return calendar.compare(firstPresentation, to: date, toGranularity: .day) == .orderedAscending ? .reminder : nil
        }
        if initialTipInvalidated {
            // TipKit has no display date for older installations.
            defaults.set(date, forKey: kind.firstPresentationKey)
            return nil
        }
        return kind == .menu && (lastMenuTip != nil || initialMenuButtonInvalidated) ? nil : .initial
    }

    func recordPresentation(of kind: ToolbarRevealTipPresenter.Kind, round: Round, on date: Date) {
        if round == .initial {
            defaults.set(date, forKey: kind.firstPresentationKey)
        }
        if kind == .menuButton {
            defaults.set(date, forKey: Self.menuButtonLastPresentedKey)
        }
    }

    func reset() {
        for kind in ToolbarRevealTipPresenter.Kind.allCases {
            defaults.removeObject(forKey: kind.firstPresentationKey)
        }
        defaults.removeObject(forKey: Self.menuButtonLastPresentedKey)
    }
}

@MainActor
final class ToolbarRevealTipPresenter {
    enum Kind: String, CaseIterable {
        case scroll
        case menu
        case menuButton

        fileprivate var firstPresentationKey: String { "ToolbarRevealTip.\(rawValue).firstPresented" }
    }

    private static let resetKey = "resetToolbarRevealTip"
    private let history = ToolbarRevealTipHistory(defaults: .app)
    private let isMenuButtonTipDisabled: Bool
    private let hasCompletedOnboarding: () -> Bool
    private var presentationTask: Task<Void, Never>?
    private var presentingKind: Kind?
    private var popover: UIViewController?
    private weak var menuTipPresenter: UIViewController?
    private weak var menuTipPassthroughView: UIView?
    private var isMenuTipSuspended = false

    var isMenuButtonTipPresented: Bool { presentingKind == .menuButton && popover != nil }

    init(isMenuButtonTipDisabled: Bool, hasCompletedOnboarding: @escaping () -> Bool) {
        self.isMenuButtonTipDisabled = isMenuButtonTipDisabled
        self.hasCompletedOnboarding = hasCompletedOnboarding
    }

    static func requestReset(in defaults: UserDefaults = .app) {
        defaults.set(true, forKey: resetKey)
    }

    static func isResetRequested(in defaults: UserDefaults = .app) -> Bool {
        defaults.bool(forKey: resetKey)
    }

    @available(iOS 26.0, *)
    private func resetIfRequested() async {
        guard Self.isResetRequested() else { return }
        for kind in Kind.allCases {
            for round in ToolbarRevealTipHistory.Round.allCases {
                guard !Task.isCancelled else { return }
                await ToolbarRevealTip(kind: kind, round: round).resetEligibility()
            }
        }
        guard !Task.isCancelled else { return }
        history.reset()
        UserDefaults.app.removeObject(forKey: Self.resetKey)
    }

    func show(_ kind: Kind, from presenter: UIViewController, passthroughView: UIView? = nil, delayMilliseconds: Int = 0,
              anchoredTo anchor: @escaping () -> UIView?, onPresented: (() -> Void)? = nil) {
        if kind == .menuButton, isMenuButtonTipDisabled { return }
        guard #available(iOS 26.0, *), presentingKind != kind, hasCompletedOnboarding(), presenter.presentedViewController == nil,
              let source = anchor(), !source.isHidden, source.window != nil else { return }

        dismiss()
        presentingKind = kind
        presentationTask = Task { @MainActor [weak self, weak presenter, weak passthroughView, history] in
            await WebPageTranslationSettings.waitForBannerDelay(milliseconds: delayMilliseconds)
            guard !Task.isCancelled else { return }
            await self?.resetIfRequested()
            let tip = await ToolbarRevealTip.eligibleTip(for: kind, history: history)
            guard !Task.isCancelled else { return }
            guard let tip else {
                self?.presentingKind = nil
                return
            }
            let statusUpdates = tip.statusUpdates
            guard self?.present(tip, from: presenter, passthroughView: passthroughView, anchoredTo: anchor()) == true else {
                self?.presentingKind = nil
                return
            }
            history.recordPresentation(of: kind, round: tip.round, on: Date())
            onPresented?()
            for await status in statusUpdates where status == .invalidated(.tipClosed) {
                guard !Task.isCancelled else { return }
                self?.dismiss()
                return
            }
        }
    }

    @available(iOS 26.0, *)
    private func present(_ tip: ToolbarRevealTip, from presenter: UIViewController?, passthroughView: UIView?, anchoredTo anchor: UIView?) -> Bool {
        guard hasCompletedOnboarding(), let presenter, let anchor, !anchor.isHidden, let window = anchor.window, presenter.viewIfLoaded?.window === window,
              window.windowScene?.activationState != .background, presenter.presentedViewController == nil else { return false }
        let popover = TipUIPopoverViewController(tip, sourceItem: anchor)
        popover.imageSize = CGSize(width: 24, height: 24)
        popover.imageStyle = Color(designSystemColor: .accentPrimary)
        popover.popoverPresentationController?.passthroughViews = [passthroughView ?? presenter.view]
        self.popover = popover
        if tip.kind == .menuButton {
            updateMenuTipWidth(popover, anchoredTo: anchor)
            menuTipPresenter = presenter
            menuTipPassthroughView = passthroughView
        }
        presenter.present(popover, animated: true)
        return true
    }

    func updateMenuTipAnchor(_ anchor: UIView?) {
        guard #available(iOS 26.0, *), isMenuButtonTipPresented, let presenter = menuTipPresenter,
              let popover = popover as? TipUIPopoverViewController else { return }
        guard let anchor, anchor.window != nil, !anchor.isHidden else {
            suspendMenuTip()
            return
        }
        updateMenuTipWidth(popover, anchoredTo: anchor)
        if popover.sourceItem !== anchor { popover.sourceItem = anchor }
        if isMenuTipSuspended, presenter.presentedViewController == nil, popover.presentingViewController == nil {
            isMenuTipSuspended = false
            popover.popoverPresentationController?.passthroughViews = [menuTipPassthroughView ?? presenter.view]
            presenter.present(popover, animated: false)
        }
    }

    private func updateMenuTipWidth(_ popover: UIViewController, anchoredTo button: UIView) {
        guard let window = button.window, let presentation = popover.popoverPresentationController else { return }
        let bounds = window.bounds.inset(by: window.safeAreaInsets)
        let width = min(320, max(0, bounds.width - 20))
        let center = button.convert(button.bounds, to: window).midX
        let left = max(bounds.minX + 10, min(center - width / 2, bounds.maxX - 10 - width))
        var margins = presentation.popoverLayoutMargins
        margins.left = left - bounds.minX
        margins.right = bounds.maxX - left - width
        if margins != presentation.popoverLayoutMargins { presentation.popoverLayoutMargins = margins }
    }

    private func suspendMenuTip() {
        guard let popover, popover.presentingViewController != nil else { return }
        isMenuTipSuspended = true
        dismissPopover(popover, completion: nil)
    }

    private func dismissPopover(_ popover: UIViewController?, completion: (() -> Void)?) {
        guard let popover, popover.presentingViewController != nil else {
            completion?()
            return
        }
        if popover.isBeingDismissed {
            if let completion, popover.transitionCoordinator?.animate(alongsideTransition: nil, completion: { _ in completion() }) != true {
                completion()
            }
        } else {
            popover.dismiss(animated: false, completion: completion)
        }
    }

    func dismissMenuButtonTip(onlyIfPending: Bool = false, completion: (() -> Void)? = nil) {
        if presentingKind == .menuButton, !onlyIfPending || !isMenuButtonTipPresented {
            dismiss(completion: completion)
        } else {
            completion?()
        }
    }

    func dismissCapsuleTip() {
        if presentingKind == .scroll || presentingKind == .menu {
            dismiss()
        }
    }

    func dismiss(completion: (() -> Void)? = nil) {
        presentationTask?.cancel()
        presentationTask = nil
        presentingKind = nil
        menuTipPresenter = nil
        menuTipPassthroughView = nil
        isMenuTipSuspended = false
        let dismissedPopover = popover
        popover = nil
        dismissPopover(dismissedPopover, completion: completion)
    }
}
