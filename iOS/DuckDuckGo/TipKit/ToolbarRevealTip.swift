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

    var id: String { "ToolbarRevealTip.\(kind.rawValue)" }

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

@MainActor
final class ToolbarRevealTipPresenter {
    enum Kind: String, CaseIterable {
        case scroll
        case menu
        case menuButton
    }

    private static let resetKey = "resetToolbarRevealTip"
    private var presentationTask: Task<Void, Never>?
    private var presentingKind: Kind?
    private weak var popover: UIViewController?

    static func requestReset(in defaults: UserDefaults = .app) {
        defaults.set(true, forKey: resetKey)
    }

    static func isResetRequested(in defaults: UserDefaults = .app) -> Bool {
        defaults.bool(forKey: resetKey)
    }

    func show(_ kind: Kind, from presenter: UIViewController, anchoredTo anchor: UIView) {
        guard #available(iOS 26.0, *), !anchor.isHidden, anchor.window != nil,
              presenter.presentedViewController == nil, presentingKind != kind else { return }

        presentationTask?.cancel()
        presentingKind = kind
        presentationTask = Task { @MainActor [weak self, weak presenter, weak anchor] in
            if Self.isResetRequested() {
                for kind in Kind.allCases {
                    await ToolbarRevealTip(kind: kind).resetEligibility()
                }
                UserDefaults.app.removeObject(forKey: Self.resetKey)
            }

            guard !Task.isCancelled else { return }
            let tip = ToolbarRevealTip(kind: kind)
            if kind == .menu, case .invalidated = ToolbarRevealTip(kind: .menuButton).status {
                self?.presentingKind = nil
                return
            }
            let statusUpdates = tip.statusUpdates
            guard self?.present(tip, from: presenter, anchoredTo: anchor) == true else {
                self?.presentingKind = nil
                return
            }
            for await status in statusUpdates where status == .invalidated(.tipClosed) {
                guard !Task.isCancelled else { return }
                self?.dismiss()
                return
            }
        }
    }

    @available(iOS 26.0, *)
    private func present(_ tip: ToolbarRevealTip, from presenter: UIViewController?, anchoredTo anchor: UIView?) -> Bool {
        guard let presenter, let anchor, !anchor.isHidden, anchor.window != nil,
              presenter.presentedViewController == nil, tip.shouldDisplay else { return false }
        let popover = TipUIPopoverViewController(tip, sourceItem: anchor)
        popover.imageSize = CGSize(width: 24, height: 24)
        popover.imageStyle = Color(designSystemColor: .accentPrimary)
        popover.popoverPresentationController?.passthroughViews = [anchor]
        self.popover = popover
        presenter.present(popover, animated: true)
        return true
    }

    func dismissMenuButtonTip() {
        if presentingKind == .menuButton {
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
        popover?.dismiss(animated: false)
        popover = nil
    }
}
