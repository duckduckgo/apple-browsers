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
        if trigger == .scroll {
            Tips.MaxDisplayCount(1)
        }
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
            } else if trigger == .menu && !tip.shouldDisplay {
                await tip.resetEligibility()
            }

            guard let self, let presenter, let capsule, !Task.isCancelled,
                  !capsule.isHidden, capsule.window != nil,
                  presenter.presentedViewController == nil, tip.shouldDisplay else { return }
            let popover = TipUIPopoverViewController(tip, sourceItem: capsule)
            popover.popoverPresentationController?.passthroughViews = [capsule]
            self.popover = popover
            presenter.present(popover, animated: true)
        }
    }

    func dismiss() {
        presentationTask?.cancel()
        presentationTask = nil
        popover?.dismiss(animated: false)
        popover = nil
    }
}
