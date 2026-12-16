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

import Core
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
        Tips.MaxDisplayCount(1)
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
        if kind == .menu, let lastPresented = defaults.object(forKey: Self.menuButtonLastPresentedKey) as? Date,
           calendar.isDate(lastPresented, inSameDayAs: date) {
            return nil
        }
        if let firstPresentation = defaults.object(forKey: kind.firstPresentationKey) as? Date {
            return calendar.compare(firstPresentation, to: date, toGranularity: .day) == .orderedAscending ? .reminder : nil
        }
        if initialTipInvalidated {
            // TipKit has no display date for older installations.
            defaults.set(date, forKey: kind.firstPresentationKey)
            return nil
        }
        return kind == .menu && initialMenuButtonInvalidated ? nil : .initial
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
    private let hasCompletedOnboarding: () -> Bool
    private var presentationTask: Task<Void, Never>?
    private var presentingKind: Kind?
    private weak var popover: UIViewController?
    private var onPresentationCompleted: (() -> Void)?

    init(hasCompletedOnboarding: @escaping () -> Bool) {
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

    func show(_ kind: Kind, from presenter: UIViewController, anchoredTo anchor: UIView, onPresented: (() -> Void)? = nil) {
        guard #available(iOS 26.0, *), hasCompletedOnboarding(), !anchor.isHidden, anchor.window != nil,
              presenter.presentedViewController == nil, presentingKind != kind else { return }

        presentationTask?.cancel()
        presentingKind = kind
        presentationTask = Task { @MainActor [weak self, weak presenter, weak anchor, history] in
            await self?.resetIfRequested()
            let tip = await ToolbarRevealTip.eligibleTip(for: kind, history: history)
            guard !Task.isCancelled else { return }
            guard let tip else {
                self?.presentingKind = nil
                return
            }
            let statusUpdates = tip.statusUpdates
            guard self?.present(tip, from: presenter, anchoredTo: anchor, onPresented: onPresented) == true else {
                self?.presentingKind = nil
                return
            }
            history.recordPresentation(of: kind, round: tip.round, on: Date())
            for await status in statusUpdates where status == .invalidated(.tipClosed) {
                guard !Task.isCancelled else { return }
                self?.dismiss()
                return
            }
        }
    }

    @available(iOS 26.0, *)
    private func present(_ tip: ToolbarRevealTip, from presenter: UIViewController?, anchoredTo anchor: UIView?, onPresented: (() -> Void)?) -> Bool {
        guard hasCompletedOnboarding(), let presenter, let anchor, !anchor.isHidden, let window = anchor.window, presenter.viewIfLoaded?.window === window,
              window.windowScene?.activationState != .background, presenter.presentedViewController == nil else { return false }
        let popover = TipUIPopoverViewController(tip, sourceItem: anchor)
        popover.imageSize = CGSize(width: 24, height: 24)
        popover.imageStyle = Color(designSystemColor: .accentPrimary)
        popover.popoverPresentationController?.passthroughViews = [presenter.view]
        self.popover = popover
        onPresentationCompleted = onPresented
        presenter.present(popover, animated: true) { [weak self, weak popover] in
            guard let self, let popover, self.popover === popover else { return }
            let completion = onPresentationCompleted
            onPresentationCompleted = nil
            if popover.viewIfLoaded?.window != nil, !popover.isBeingDismissed {
                completion?()
            }
        }
        return true
    }

    func invalidateMenuButtonTipForPageChange() {
        guard presentingKind == .menuButton else { return }
        // The popover can finish appearing after navigation has cleared the old page's dot.
        onPresentationCompleted = nil
        dismissMenuButtonTip(onlyIfPending: true)
    }

    func dismissMenuButtonTip(onlyIfPending: Bool = false) {
        if presentingKind == .menuButton, !onlyIfPending || popover == nil {
            dismiss()
        }
    }

    func dismissCapsuleTip() {
        if presentingKind == .scroll || presentingKind == .menu {
            dismiss()
        }
    }

    func dismiss() {
        presentationTask?.cancel()
        presentationTask = nil
        presentingKind = nil
        onPresentationCompleted = nil
        popover?.dismiss(animated: false)
        popover = nil
    }
}
