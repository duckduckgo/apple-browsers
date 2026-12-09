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
import FoundationExtensions
import SwiftUI
import TipKit
import UIKit

@available(iOS 26.0, *)
private struct ToolbarRevealTip: Tip {
    let trigger: BrowserChromeHideTrigger

    var id: String { trigger == .scroll ? "ToolbarRevealTip.scroll" : "ToolbarRevealTip.menu" }

    var title: Text {
        Text(verbatim: NotLocalizedString("toolbar.reveal.tip", value: "Tap to show toolbar(s)", comment: "Tip attached to the collapsed toolbar capsule"))
    }

    var options: [TipOption] {
        Tips.MaxDisplayCount(1)
    }
}

@MainActor
final class ToolbarRevealTipPresenter {
    private static let resetKey = "resetToolbarRevealTip"
    private var presentationTask: Task<Void, Never>?
    private weak var popover: UIViewController?

    static func requestReset(in defaults: UserDefaults = .app) {
        defaults.set(true, forKey: resetKey)
    }

    static func isResetRequested(in defaults: UserDefaults = .app) -> Bool {
        defaults.bool(forKey: resetKey)
    }

    func show(for trigger: BrowserChromeHideTrigger, from presenter: UIViewController, anchoredTo capsule: UIView) {
        guard #available(iOS 26.0, *), !capsule.isHidden, capsule.window != nil,
              presenter.presentedViewController == nil else { return }

        presentationTask?.cancel()
        presentationTask = Task { @MainActor [weak self, weak presenter, weak capsule] in
            let tip = ToolbarRevealTip(trigger: trigger)
            if Self.isResetRequested() {
                await ToolbarRevealTip(trigger: .scroll).resetEligibility()
                await ToolbarRevealTip(trigger: .menu).resetEligibility()
                UserDefaults.app.removeObject(forKey: Self.resetKey)
            }

            let statusUpdates = tip.statusUpdates
            guard !Task.isCancelled, self?.present(tip, from: presenter, anchoredTo: capsule) == true else { return }
            for await status in statusUpdates where status == .invalidated(.tipClosed) {
                guard !Task.isCancelled else { return }
                self?.dismiss()
                return
            }
        }
    }

    @available(iOS 26.0, *)
    private func present(_ tip: ToolbarRevealTip, from presenter: UIViewController?, anchoredTo capsule: UIView?) -> Bool {
        guard let presenter, let capsule, !capsule.isHidden, capsule.window != nil,
              presenter.presentedViewController == nil, tip.shouldDisplay else { return false }
        let popover = TipUIPopoverViewController(tip, sourceItem: capsule)
        popover.popoverPresentationController?.passthroughViews = [capsule]
        self.popover = popover
        presenter.present(popover, animated: true)
        return true
    }

    func dismiss() {
        presentationTask?.cancel()
        presentationTask = nil
        popover?.dismiss(animated: false)
        popover = nil
    }
}
