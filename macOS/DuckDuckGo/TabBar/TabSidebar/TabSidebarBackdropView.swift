//
//  TabSidebarBackdropView.swift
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

import AppKit

/// The window's sidebar material, tinted with the theme's backdrop colour as on Windows.
final class TabSidebarBackdropView: NSView {

    private let materialView = NSVisualEffectView()
    private let tintView = ColorView(frame: .zero)
    private let tintOpacity: (light: CGFloat, dark: CGFloat)
    private var accessibilityObserver: NSObjectProtocol?

    /// The theme's backdrop colour, laid over the material.
    var tint: NSColor = .clear {
        didSet { updateTint() }
    }

    /// `.behindWindow` beside the page; `.withinWindow` over it, so the page blurs through as on Windows' hover panel.
    init(blendingMode: NSVisualEffectView.BlendingMode = .behindWindow) {
        // Light enough that the blur reads through, as the system sidebar does, while the theme still colours it.
        tintOpacity = blendingMode == .behindWindow ? (0.5, 0.6) : (0.7, 0.75)
        super.init(frame: .zero)
        materialView.material = .sidebar
        materialView.blendingMode = blendingMode
        materialView.state = .followsWindowActiveState
        tintView.resolvesStyleWithEffectiveAppearance = true
        for subview in [materialView, tintView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            addSubview(subview)
            NSLayoutConstraint.activate([
                subview.leadingAnchor.constraint(equalTo: leadingAnchor),
                subview.trailingAnchor.constraint(equalTo: trailingAnchor),
                subview.topAnchor.constraint(equalTo: topAnchor),
                subview.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeMainThread { self?.updateTint() }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("TabSidebarBackdropView: Bad initializer")
    }

    deinit {
        accessibilityObserver.map(NSWorkspace.shared.notificationCenter.removeObserver)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTint()
    }

    /// Reduce Transparency turns the material solid grey, so the tint goes opaque and the theme colour holds.
    private func updateTint() {
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let opacity = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? 1 : (isDark ? tintOpacity.dark : tintOpacity.light)
        tintView.backgroundColor = tint.withAlphaComponent(opacity)
    }
}
