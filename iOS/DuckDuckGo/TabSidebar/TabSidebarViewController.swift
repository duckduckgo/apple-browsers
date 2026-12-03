//
//  TabSidebarViewController.swift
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

import DesignResourcesKit
import SwiftUI
import UIComponents
import UIKit

/// The full-height column on the leading edge: the shared, transparent tab list between the toggle and the New Tab
/// button, on the address bar row's surface, with a trailing separator. The list keeps its own width while the column's clip grows or shrinks over it, so it unfurls left to
/// right without laying out again mid-way.
final class TabSidebarViewController: UIViewController {

    let adapter: TabSidebarAdapter
    private var hostingController: UIHostingController<AnyView>?
    private var listWidthConstraint: NSLayoutConstraint?
    private var listTopConstraint: NSLayoutConstraint?
    private var listBottomConstraint: NSLayoutConstraint?

    init(adapter: TabSidebarAdapter) {
        self.adapter = adapter
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        // The address bar row's surface, so the rail and the toolbar read as one piece of chrome.
        view.backgroundColor = DefaultOmniBarView.chromeSurfaceColor
        view.accessibilityIdentifier = "Browser.TabSidebar"
        view.clipsToBounds = true

        let list = UIHostingController(rootView: makeList())
        hostingController = list
        addChild(list)
        list.view.backgroundColor = .clear
        list.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(list.view)
        list.didMove(toParent: self)

        let separator = TopFadingHairline()
        // The chrome's divider line, as between the toolbar and the content.
        separator.backgroundColor = UIColor(designSystemColor: .lines)
        separator.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(separator)

        let listWidth = list.view.widthAnchor.constraint(equalToConstant: TabSidebarMetrics.compactWidth)
        listWidthConstraint = listWidth
        let listTop = list.view.topAnchor.constraint(equalTo: view.topAnchor)
        listTopConstraint = listTop
        let listBottom = list.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        listBottomConstraint = listBottom
        NSLayoutConstraint.activate([
            listTop,
            list.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            listWidth,
            listBottom,
            // Below the status bar, so the hairline doesn't cut through the time and date.
            separator.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            separator.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            separator.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            separator.widthAnchor.constraint(equalToConstant: Self.separatorWidth),
        ])
    }

    /// One pixel, like the chrome's other dividers.
    static var separatorWidth: CGFloat { 1 / UIScreen.main.scale }

    /// Titled tabs, or a rail of favicons.
    var layout: TabSidebarLayout = .expanded {
        didSet {
            guard layout != oldValue else { return }
            hostingController?.rootView = makeList()
        }
    }

    /// Set to the expanded width before the column unfurls to it, and back to the rail's once the column has closed.
    func setListWidth(_ width: CGFloat) {
        loadViewIfNeeded()
        listWidthConstraint?.constant = width
    }

    /// The list scrolls between the toggle at the column's top and the New Tab button at its foot.
    func setListInsets(top: CGFloat, bottom: CGFloat) {
        loadViewIfNeeded()
        if let listTopConstraint, listTopConstraint.constant != top {
            listTopConstraint.constant = top
        }
        if let listBottomConstraint, listBottomConstraint.constant != -bottom {
            listBottomConstraint.constant = -bottom
        }
    }

    private func makeList() -> AnyView {
        // The same rail width in both layouts keeps the favicons, and the toggle above them, on one axis.
        AnyView(TabSidebarView(model: adapter.model,
                               strings: Self.strings,
                               layout: layout,
                               compactWidth: TabSidebarMetrics.compactWidth,
                               showsNewTabButton: false)
            .environment(\.designSystemPalette, DesignSystemPalette.current)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(UserText.tabSidebarAccessibilityLabel))
    }

    /// Mute and pinned tabs never show on iOS: tabs report no audio and `pinned` stays empty.
    static let strings = TabSidebarStrings(newTab: UserText.keyCommandNewTab,
                                           closeTab: UserText.keyCommandCloseTab,
                                           muteTab: "",
                                           unmuteTab: "",
                                           moveUp: UserText.tabSidebarMoveUp,
                                           moveDown: UserText.tabSidebarMoveDown,
                                           pinnedTabs: "",
                                           untitled: UserText.newTabTitle)
}

/// The sidebar's hairline, faded in over its top so it doesn't start abruptly under the status bar.
private final class TopFadingHairline: UIView {

    static let fadeLength: CGFloat = 16

    private let fade = CAGradientLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        fade.colors = [UIColor.clear.cgColor, UIColor.black.cgColor]
        layer.mask = fade
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = bounds
        fade.locations = [0, NSNumber(value: Double(min(1, Self.fadeLength / max(bounds.height, 1))))]
        CATransaction.commit()
    }
}
