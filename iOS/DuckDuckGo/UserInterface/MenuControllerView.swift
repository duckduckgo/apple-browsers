//
//  MenuControllerView.swift
//  DuckDuckGo
//
//  Copyright © 2022 DuckDuckGo. All rights reserved.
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

import SwiftUI
import UIKit

extension View {

    func menuController(_ title: String, secondaryTitle: String? = "", action: @escaping () -> Void, secondaryAction: (() -> Void)? = nil, onOpen: (() -> Void)? = nil, onClose: (() -> Void)? = nil) -> some View {
        MenuControllerView(content: self,
                           title: title,
                           secondaryTitle: secondaryTitle,
                           action: action,
                           secondaryAction: secondaryAction,
                           onOpen: onOpen,
                           onClose: onClose)
    }

}

struct MenuControllerView<Content: View>: UIViewControllerRepresentable {

    let content: Content
    let title: String
    let secondaryTitle: String?
    let action: () -> Void
    let secondaryAction: (() -> Void)?
    let onOpen: (() -> Void)?
    let onClose: (() -> Void)?

    func makeCoordinator() -> MenuCoordinator<Content> {
        MenuCoordinator(title: title,
                        secondaryTitle: secondaryTitle,
                        action: action,
                        secondaryAction: secondaryAction,
                        onOpen: onOpen,
                        onClose: onClose)
    }

    func makeUIViewController(context: Context) -> UIHostingController<Content> {
        let coordinator = context.coordinator

        let hostingController = HostingController(rootView: content)

        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(MenuCoordinator<Content>.tap))
        hostingController.view.addGestureRecognizer(tap)
        hostingController.view.addInteraction(coordinator.menu)

        return hostingController
    }
    
    func updateUIViewController(_ uiViewController: UIHostingController<Content>, context: Context) {
        context.coordinator.title = title
        context.coordinator.secondaryTitle = secondaryTitle
        context.coordinator.action = action
        context.coordinator.secondaryAction = secondaryAction
        context.coordinator.onOpen = onOpen
        context.coordinator.onClose = onClose
    }

    class MenuCoordinator<CoordinatorContent: View>: NSObject, UIEditMenuInteractionDelegate {
        var title: String
        var secondaryTitle: String?
        var action: () -> Void
        var secondaryAction: (() -> Void)?
        var onOpen: (() -> Void)?
        var onClose: (() -> Void)?

        lazy var menu = UIEditMenuInteraction(delegate: self)

        init(title: String, secondaryTitle: String?, action: @escaping () -> Void, secondaryAction: (() -> Void)?, onOpen: (() -> Void)?, onClose: (() -> Void)?) {
            self.title = title
            self.secondaryTitle = secondaryTitle
            self.action = action
            self.secondaryAction = secondaryAction
            self.onOpen = onOpen
            self.onClose = onClose
            super.init()
        }
   
        @objc func tap(_ gestureRecognizer: UIGestureRecognizer) {
            if gestureRecognizer.state == .ended, let view = gestureRecognizer.view {
                menu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: view.center))
            }
            onOpen?()
        }

        func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration, suggestedActions: [UIMenuElement]) -> UIMenu? {
            var actions: [UIAction] = [.init(title: title) { [weak self] _ in
                self?.action()
            }]

            if let secondaryTitle, let secondaryAction {
                actions.append(.init(title: secondaryTitle) { _ in
                    secondaryAction()
                })
            }

            return UIMenu(title: "menu", children: actions)
        }

        func editMenuInteraction(_ interaction: UIEditMenuInteraction, willDismissMenuFor configuration: UIEditMenuConfiguration, animator: any UIEditMenuInteractionAnimating) {
            onClose?()
        }
    }
    
    class HostingController<HostedContent: View>: UIHostingController<HostedContent> {
        override init(rootView: HostedContent) {
            super.init(rootView: rootView)

            preferredContentSize = view.intrinsicContentSize
            view.backgroundColor = .clear
            
            disableSafeArea()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }

}
