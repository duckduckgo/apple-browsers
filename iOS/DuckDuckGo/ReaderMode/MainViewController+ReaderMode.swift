//
//  MainViewController+ReaderMode.swift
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
import SwiftUI
import TipKit

extension MainViewController {

    /// Brings the address bar, ☰ and the chrome's look in line with the current tab's Reader state.
    func refreshReaderModeChrome() {
        let settings = ReaderModeSettings.shared
        guard let tab = currentTab, tab.readerMode.isEnabled else {
            viewCoordinator.omniBar.readerModeDisplay = ReaderModeOmniBarDisplay()
            setReaderBadgeVisible(false)
            setReaderDarkChrome(false)
            return
        }
        let reader = tab.readerMode
        viewCoordinator.omniBar.readerModeDisplay = ReaderModeOmniBarDisplay(state: reader.state,
                                                                             isTranslating: reader.isTranslating,
                                                                             isPad: isPad,
                                                                             showsDiscoveryMark: settings.showsDiscoveryMark)
        setReaderBadgeVisible(!isPad && reader.state == .readable && settings.showsDiscoveryMark)
        setReaderDarkChrome(reader.state.isReading && reader.appearance.theme == .dark && traitCollection.userInterfaceStyle == .light)
    }

    private func setReaderBadgeVisible(_ isVisible: Bool) {
        viewCoordinator.menuToolbarButton.setReaderBadgeVisible(isVisible)
        viewCoordinator.omniBar.barView.menuButton.setReaderBadgeVisible(isVisible)
    }

    private var readerChromeViews: [UIView?] {
        [viewCoordinator.navigationBarContainer, viewCoordinator.toolbar, viewCoordinator.statusBackground,
         viewCoordinator.progress, viewCoordinator.tabBarContainer]
    }

    var isReaderDarkChromeOn: Bool { viewCoordinator.navigationBarContainer.overrideUserInterfaceStyle == .dark }

    /// Reader's Dark theme in a Light app: this tab's chrome goes dark too, and comes back on exit or tab switch.
    private func setReaderDarkChrome(_ isDark: Bool) {
        guard isDark != isReaderDarkChromeOn else { return }
        readerChromeViews.forEach { $0?.overrideUserInterfaceStyle = isDark ? .dark : .unspecified }
    }

    // MARK: TabDelegate

    func tabDidChangeReaderModeState(_ tab: TabViewController) {
        guard tab === currentTab else { return }
        refreshReaderModeChrome()
        refreshOpenBrowsingMenu?()
    }

    func tabDidRequestReaderModeSheet(_ tab: TabViewController) {
        guard tab === currentTab else { return }
        presentReaderModeControls(.menuSheet, from: nil)
    }

    /// Once ever, whichever comes first: the banner goes by unused, or the user leaves Reader.
    func tabDidRequestReaderModeTip(_ tab: TabViewController) {
        let settings = ReaderModeSettings.shared
        guard tab === currentTab, !settings.tipShown, !settings.menuRowUsed, !tab.readerMode.state.isReading,
              presentedViewController == nil else { return }
        // TipKit is configured on iOS 18 and later only; earlier systems get no tip.
        guard #available(iOS 18.0, *) else { return }
        let omniBarMenu = viewCoordinator.omniBar.barView.menuButton
        let anchor: UIView
        if let omniBarMenu, omniBarMenu.window != nil, !omniBarMenu.isHidden {
            anchor = omniBarMenu
        } else {
            anchor = viewCoordinator.menuToolbarButton
        }
        settings.tipShown = true
        // The tip points at ☰, so the bars must be on screen.
        showBars()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, self.presentedViewController == nil else { return }
            let tip = TipUIPopoverViewController(ReaderModeMenuTip(), sourceItem: anchor)
            tip.view.accessibilityIdentifier = "ReaderMode.tip"
            self.present(tip, animated: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + ReaderModeConstants.tipDuration) { [weak self, weak tip] in
                guard let tip, self?.presentedViewController === tip else { return }
                tip.dismiss(animated: true)
            }
        }
    }

    // MARK: OmniBarDelegate

    func onReaderModeButtonPressed() {
        currentTab?.readerMode.toggle()
    }

    func onReaderModeAaPressed(sourceView: UIView) {
        presentReaderModeControls(isPad ? .popover : .aaSheet, from: sourceView)
    }

    // MARK: Controls

    private func presentReaderModeControls(_ presentation: ReaderModeControlsModel.Presentation, from sourceView: UIView?) {
        guard let tab = currentTab else { return }
        let reader = tab.readerMode
        weak var weakHost: UIViewController?
        let model = ReaderModeControlsModel(appearance: reader.appearance,
                                            presentation: presentation,
                                            isReading: reader.state.isReading,
                                            isAvailable: reader.state.isReadable && !reader.isTranslating) { [weak self, weak tab] appearance in
            tab?.readerMode.apply(appearance)
            weakHost?.overrideUserInterfaceStyle = self?.isReaderDarkChromeOn == true ? .dark : .unspecified
        }
        let host = UIHostingController(rootView: ReaderModeControlsView(model: model))
        weakHost = host
        model.onClose = { [weak host] in host?.dismiss(animated: true) }
        model.onToggleReader = { [weak host, weak tab] in
            host?.dismiss(animated: true) { tab?.readerMode.toggle() }
        }
        host.overrideUserInterfaceStyle = isReaderDarkChromeOn ? .dark : .unspecified

        if presentation == .popover, let sourceView {
            host.modalPresentationStyle = .popover
            host.preferredContentSize = CGSize(width: ReaderModeControlsView.Metrics.popoverWidth,
                                               height: ReaderModeControlsView.Metrics.height(for: .popover))
            host.popoverPresentationController?.sourceView = sourceView
            host.popoverPresentationController?.sourceRect = sourceView.bounds
        } else if let sheet = host.sheetPresentationController {
            if #available(iOS 16.0, *) {
                // The floating sheet adds the home-indicator inset below the detent; the design's 24pt bottom padding replaces it.
                let bottomInset = view.window?.safeAreaInsets.bottom ?? 0
                let fit = UISheetPresentationController.Detent.custom { _ in ReaderModeControlsView.Metrics.height(for: presentation) - bottomInset }
                sheet.detents = [fit]
                // The page stays visible and live behind the sheet.
                sheet.largestUndimmedDetentIdentifier = fit.identifier
            } else {
                sheet.detents = [.medium()]
            }
            sheet.prefersGrabberVisible = true
        }
        present(host, animated: true)
    }
}
