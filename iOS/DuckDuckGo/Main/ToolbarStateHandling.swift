//
//  ToolbarStateHandling.swift
//  DuckDuckGo
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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
import BrowserServicesKit
import DesignResourcesKit
import DesignResourcesKitIcons

enum ToolbarContentState: Equatable {
    case newTab
    case pageLoaded(currentTab: Navigatable)

    static func == (lhs: ToolbarContentState, rhs: ToolbarContentState) -> Bool {
        switch (lhs, rhs) {
        case (.newTab, .newTab):
            return true
        case (.pageLoaded(let lhsTab), .pageLoaded(let rhsTab)):
            return lhsTab === rhsTab && lhsTab.canGoBack == rhsTab.canGoBack && lhsTab.canGoForward == rhsTab.canGoForward
        default:
            return false
        }
    }
}

protocol ToolbarStateHandling {

    var backButton: BrowserChromeButton { get }
    var fireButton: BrowserChromeButton { get }
    var forwardButton: BrowserChromeButton { get }
    var bookmarkButton: BrowserChromeButton { get }
    var passwordsButton: BrowserChromeButton { get }
    var browserMenuButton: BrowserChromeButton { get }

    /// Current tab-switcher control in the toolbar (default chrome button or a replaced view such as `TabSwitcherStaticButton`).
    var tabSwitcherView: UIView { get }

    var verticalBarControls: VerticalBarControlsView? { get set }
    var hostsButtonsInVerticalBar: Bool { get }
    var verticalBarButtonsOverride: VerticalBarControlsView.Buttons? { get }

    func setTabSwitcherView(_ view: UIView)
    func setHostsButtonsInVerticalBar(_ hosts: Bool)
    func setVerticalBarButtonsOverride(_ buttons: VerticalBarControlsView.Buttons?)
    func updateToolbarWithState(_ state: ToolbarContentState)

    /// Views the toolbar shows for a new tab page or a loaded page, in display order.
    func toolbarButtonViews(showsNewTabPage: Bool) -> [UIView]
}

final class ToolbarHandler: ToolbarStateHandling {
    weak var toolbar: BrowserToolbarView?
    weak var verticalBarControls: VerticalBarControlsView? {
        didSet { verticalBarControls?.overflowAction = Self.overflowAction(for:) }
    }

    /// iPhone Duo: the buttons live in the vertical status bar instead of the toolbar.
    private(set) var hostsButtonsInVerticalBar = false

    /// Buttons the vertical bar shows in place of the browser's, such as a Duck.ai tab's own.
    private(set) var verticalBarButtonsOverride: VerticalBarControlsView.Buttons?

    lazy var backButton = {
        let button = BrowserChromeButton.createToolbarButton(title: UserText.keyCommandBrowserBack, image: DesignSystemImages.Glyphs.Size24.arrowLeft)
        button.accessibilityIdentifier = "Browser.Toolbar.Button.Back"
        return button
    }()

    lazy var fireButton = {
        let button = BrowserChromeButton.createToolbarButton(title: UserText.actionForgetAll, image: DesignSystemImages.Glyphs.Size24.fireSolid)
        button.accessibilityIdentifier = "Browser.Toolbar.Button.Fire"
        return button
    }()

    lazy var forwardButton = {
        let button = BrowserChromeButton.createToolbarButton(
            title: UserText.keyCommandBrowserForward,
            image: DesignSystemImages.Glyphs.Size24.arrowRight
        )
        button.accessibilityIdentifier = "Browser.Toolbar.Button.Forward"
        return button
    }()

    private(set) var tabSwitcherView: UIView

    lazy var bookmarkButton = {
        let button = BrowserChromeButton.createToolbarButton(title: UserText.actionOpenBookmarks, image: DesignSystemImages.Glyphs.Size24.bookmarks)
        button.accessibilityIdentifier = "Browser.Toolbar.Button.Bookmarks"
        return button
    }()

    lazy var passwordsButton = {
        let button = BrowserChromeButton.createToolbarButton(title: UserText.actionOpenPasswords, image: DesignSystemImages.Glyphs.Size24.key)
        button.accessibilityIdentifier = "Browser.Toolbar.Button.Passwords"
        return button
    }()

    lazy var browserMenuButton = {
        let button = BrowserChromeButton.createToolbarButton(title: UserText.menuButtonHint, image: DesignSystemImages.Glyphs.Size24.menuHamburger)
        button.accessibilityIdentifier = "Browser.Toolbar.Button.Menu"
        return button
    }()

    private var state: ToolbarContentState?

    init(toolbar: BrowserToolbarView) {
        self.toolbar = toolbar
        let tabSwitcher = BrowserChromeButton.createToolbarButton(
            title: UserText.tabSwitcherAccessibilityLabel,
            image: DesignSystemImages.Glyphs.Size24.tabNew
        )
        tabSwitcher.accessibilityIdentifier = "Browser.Toolbar.Button.TabSwitcher"
        self.tabSwitcherView = tabSwitcher
    }

    // MARK: - Public Methods

    func setTabSwitcherView(_ view: UIView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: BrowserChromeButton.toolbarButtonSize),
            view.heightAnchor.constraint(equalToConstant: BrowserChromeButton.toolbarButtonSize),
        ])
        tabSwitcherView = view
        if let state {
            applyToolbarLayout(for: state)
        } else {
            updateToolbarWithState(.newTab)
        }
    }

    func setHostsButtonsInVerticalBar(_ hosts: Bool) {
        guard hostsButtonsInVerticalBar != hosts else { return }
        hostsButtonsInVerticalBar = hosts
        if let state {
            applyToolbarLayout(for: state)
        }
    }

    func setVerticalBarButtonsOverride(_ buttons: VerticalBarControlsView.Buttons?) {
        guard buttons != nil || verticalBarButtonsOverride != nil else { return }
        verticalBarButtonsOverride = buttons
        if let state {
            applyToolbarLayout(for: state)
        }
    }

    func updateToolbarWithState(_ state: ToolbarContentState) {
        guard toolbar != nil else { return }

        let wasForwardEnabled = forwardButton.isEnabled
        updateNavigationButtonsWithState(state)
        // The vertical bar only shows forward while it is available, so its layout follows the button's state.
        let needsVerticalBarUpdate = hostsButtonsInVerticalBar && wasForwardEnabled != forwardButton.isEnabled

        /// Avoid unnecessary updates if the state hasn't changed
        guard self.state != state || needsVerticalBarUpdate else { return }
        self.state = state

        applyToolbarLayout(for: state)
    }

    private func applyToolbarLayout(for state: ToolbarContentState) {
        guard let toolbar = toolbar else { return }

        let showsNewTabPage: Bool = {
            switch state {
            case .pageLoaded:
                return false
            case .newTab:
                return true
            }
        }()

        if let verticalBarButtonsOverride, let verticalBarControls {
            verticalBarControls.setButtons(verticalBarButtonsOverride)
            toolbar.setToolbarButtons(toolbarButtonViews(showsNewTabPage: showsNewTabPage))
        } else if hostsButtonsInVerticalBar, let verticalBarControls {
            toolbar.setToolbarButtons([])
            let views = verticalBarButtonViews(showsNewTabPage: showsNewTabPage)
            verticalBarControls.setButtons(top: views.top, bottom: views.bottom)
        } else {
            verticalBarControls?.setButtons(top: [], bottom: [])
            toolbar.setToolbarButtons(toolbarButtonViews(showsNewTabPage: showsNewTabPage))
        }
    }

    /// Navigation (back and forward, or bookmarks and passwords on a new tab) goes at the top of the column, as in Safari.
    private static let verticalBarTopButtonCount = 2

    /// As in Safari, forward is only in the column while there is a page to go forward to.
    func verticalBarButtonViews(showsNewTabPage: Bool) -> (top: [UIView], bottom: [UIView]) {
        let views = toolbarButtonViews(showsNewTabPage: showsNewTabPage)
        let top = views.prefix(Self.verticalBarTopButtonCount).filter { $0 !== forwardButton || forwardButton.isEnabled }
        return (top, Array(views.dropFirst(Self.verticalBarTopButtonCount)))
    }

    func toolbarButtonViews(showsNewTabPage: Bool) -> [UIView] {
        if showsNewTabPage {
            return [
                bookmarkButton,
                passwordsButton,
                fireButton,
                tabSwitcherView,
                browserMenuButton,
            ]
        }
        return [
            backButton,
            forwardButton,
            fireButton,
            tabSwitcherView,
            browserMenuButton,
        ]
    }

    // MARK: - Private Methods

    static func overflowAction(for view: UIView) -> UIMenuElement? {
        if let tabSwitcher = view as? TabSwitcherButton, tabSwitcher.delegate != nil {
            return UIAction(title: UserText.tabSwitcherAccessibilityLabel, image: DesignSystemImages.Glyphs.Size24.tabNew) { _ in
                tabSwitcher.delegate?.showTabSwitcher(tabSwitcher)
            }
        }
        guard let button = view as? UIButton else { return nil }
        let title = button.accessibilityLabel ?? ""
        let image = view is TabSwitcherButton ? DesignSystemImages.Glyphs.Size24.tabNew : button.configuration?.image ?? button.currentImage
        // A button that opens a menu, such as Duck.ai's Plus, offers that menu instead.
        if button.showsMenuAsPrimaryAction, let menu = button.menu {
            return UIMenu(title: title, image: image, children: menu.children)
        }
        return UIAction(title: title, image: image, attributes: button.isEnabled ? [] : .disabled) { _ in
            button.sendActions(for: .touchUpInside)
        }
    }

    private func updateNavigationButtonsWithState(_ state: ToolbarContentState) {
        let currentTab: Navigatable? = {
            if case let .pageLoaded(tab) = state {
                return tab
            }
            return nil
        }()

        backButton.isEnabled = currentTab?.canGoBack ?? false
        forwardButton.isEnabled = currentTab?.canGoForward ?? false
    }
}
