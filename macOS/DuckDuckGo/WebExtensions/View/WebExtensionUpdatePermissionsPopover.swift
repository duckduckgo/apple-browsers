//
//  WebExtensionUpdatePermissionsPopover.swift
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
import DesignResourcesKit
import DesignResourcesKitIcons
import SwiftUI
import SwiftUIExtensions

/// Shows and closes the prompt of an extension an update turned off.
@MainActor
protocol WebExtensionUpdatePermissionsPromptPresenting: AnyObject {
    /// The extension whose prompt is open, if any.
    var presentedIdentifier: String? { get }

    func present(extensionName: String,
                 extensionIcon: NSImage?,
                 permissions: [String],
                 identifier: String,
                 relativeTo view: NSView,
                 onRemove: @escaping () -> Void,
                 onAccept: @escaping () -> Void)

    func dismiss()
}

@MainActor
final class DefaultWebExtensionUpdatePermissionsPromptPresenter: WebExtensionUpdatePermissionsPromptPresenting {

    private weak var presentingViewController: NSViewController?
    private let themeManager: ThemeManager
    /// The parent retains a presented popover, so this clears itself once it closes.
    private weak var popover: WebExtensionUpdatePermissionsPopoverViewController?
    private var identifier: String?

    var presentedIdentifier: String? {
        popover == nil ? nil : identifier
    }

    init(presentingViewController: NSViewController, themeManager: ThemeManager) {
        self.presentingViewController = presentingViewController
        self.themeManager = themeManager
    }

    func present(extensionName: String,
                 extensionIcon: NSImage?,
                 permissions: [String],
                 identifier: String,
                 relativeTo view: NSView,
                 onRemove: @escaping () -> Void,
                 onAccept: @escaping () -> Void) {
        guard let presentingViewController else {
            return
        }

        let popover = WebExtensionUpdatePermissionsPopoverViewController(extensionName: extensionName,
                                                                         extensionIcon: extensionIcon,
                                                                         permissions: permissions,
                                                                         themeManager: themeManager,
                                                                         onRemove: onRemove,
                                                                         onAccept: onAccept)
        popover.show(onParent: presentingViewController, relativeTo: view)
        self.popover = popover
        self.identifier = identifier
    }

    func dismiss() {
        popover?.dismiss(nil)
    }
}

/// Asks the user to accept the permissions an update added, or to remove the extension the update turned off.
final class WebExtensionUpdatePermissionsPopoverViewController: NSHostingController<WebExtensionUpdatePermissionsPopoverView> {

    init(extensionName: String,
         extensionIcon: NSImage?,
         permissions: [String],
         themeManager: ThemeManager,
         onRemove: @escaping () -> Void,
         onAccept: @escaping () -> Void) {
        super.init(rootView: WebExtensionUpdatePermissionsPopoverView(title: String(format: UserText.webExtensionUpdatePermissionsTitle, extensionName),
                                                                      message: String(format: UserText.webExtensionUpdatePermissionsMessage, extensionName),
                                                                      extensionIcon: extensionIcon,
                                                                      permissions: permissions,
                                                                      themeManager: themeManager,
                                                                      onRemove: onRemove,
                                                                      onAccept: onAccept))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(onParent parent: NSViewController, relativeTo view: NSView) {
        self.view.frame.size = self.view.fittingSize
        preferredContentSize = self.view.fittingSize
        // The positioning can be off unless the width is set a second time.
        preferredContentSize.width = self.view.fittingSize.width
        parent.present(self, asPopoverRelativeTo: view.bounds, of: view, preferredEdge: .maxY, behavior: .semitransient)
    }
}

struct WebExtensionUpdatePermissionsPopoverView: View {

    // Matches the "Popover-Prompt Template (Glass)" design.
    private enum Constants {
        static let width: CGFloat = 352
        static let minHeight: CGFloat = 320
        static let padding: CGFloat = 16
        static let sectionSpacing: CGFloat = 8
        static let illustrationSize: CGFloat = 96
        static let extensionIconSize: CGFloat = 64
        static let extensionIconCornerRadius: CGFloat = 4
        static let alertBadgeSize: CGFloat = 24
        static let alertBadgeOrigin: CGFloat = 62
        static let bodyTopPadding: CGFloat = 8
        static let bodyBottomPadding: CGFloat = 16
        static let titleToMessageSpacing: CGFloat = 12
        static let messageToListSpacing: CGFloat = 16
        static let titleLineHeight: CGFloat = 20
        // The bullet ends this far into the list indent, leaving `bulletSpacing` before the text.
        static let bulletWidth: CGFloat = 13.5
        static let bulletSpacing: CGFloat = 6
        static let footerTopPadding: CGFloat = 12
        static let buttonSpacing: CGFloat = 8
        static let buttonHeight: CGFloat = 28
        // The button styles already pad their label by 7.5 pt, and the design pads it by 12 pt.
        static let buttonLabelPadding: CGFloat = 4.5
    }

    let title: String
    let message: String
    let extensionIcon: NSImage?
    let permissions: [String]
    @ObservedObject var themeManager: ThemeManager
    let onRemove: () -> Void
    let onAccept: () -> Void

    private var palette: DesignResourcesKit.ColorPalette {
        themeManager.designColorPalette
    }

    var body: some View {
        VStack(spacing: 0) {
            illustration
                .frame(width: Constants.illustrationSize, height: Constants.illustrationSize)

            VStack(alignment: .leading, spacing: Constants.titleToMessageSpacing) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: Constants.titleLineHeight)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: Constants.messageToListSpacing) {
                    bodyText(message)
                    if !permissions.isEmpty {
                        permissionList
                    }
                }
            }
            .padding(.top, Constants.sectionSpacing + Constants.bodyTopPadding)
            .padding(.bottom, Constants.bodyBottomPadding + Constants.sectionSpacing)

            Spacer(minLength: 0)

            buttons
                .padding(.top, Constants.footerTopPadding)
        }
        .padding(Constants.padding)
        .frame(width: Constants.width)
        .frame(minHeight: Constants.minHeight)
    }

    /// The extension's icon with an alert badge on its bottom-right corner, else the generic warning illustration.
    @ViewBuilder
    private var illustration: some View {
        if let extensionIcon {
            ZStack(alignment: .topLeading) {
                Image(nsImage: extensionIcon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: Constants.extensionIconSize, height: Constants.extensionIconSize)
                    .clipShape(RoundedRectangle(cornerRadius: Constants.extensionIconCornerRadius, style: .continuous))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                Image(nsImage: DesignSystemImages.Glyphs.Size24.exclamationSolid)
                    .renderingMode(.template)
                    .resizable()
                    .foregroundColor(Color(designSystemColor: .statusYellowTertiary, palette: palette))
                    .background(Circle().fill(Color.black).padding(Constants.alertBadgeSize / 8))
                    .frame(width: Constants.alertBadgeSize, height: Constants.alertBadgeSize)
                    .offset(x: Constants.alertBadgeOrigin, y: Constants.alertBadgeOrigin)
            }
        } else {
            Image(nsImage: DesignSystemImages.Color.Size96.browserWarn)
                .resizable()
        }
    }

    private var permissionList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(permissions.enumerated()), id: \.offset) { _, permission in
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    styledBodyText("•")
                        .frame(width: Constants.bulletWidth, alignment: .trailing)
                        .padding(.trailing, Constants.bulletSpacing)
                    bodyText(permission)
                }
            }
        }
    }

    private func bodyText(_ text: String) -> some View {
        styledBodyText(text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func styledBodyText(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: 13))
            .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
    }

    // Remove takes the width that Accept Permissions leaves.
    private var buttons: some View {
        HStack(spacing: Constants.buttonSpacing) {
            Button(action: onRemove) {
                Text(UserText.webExtensionRemoveButton)
                    .frame(maxWidth: .infinity)
                    .frame(height: Constants.buttonHeight)
            }
            .buttonStyle(DismissActionButtonStyle(topPadding: 0, bottomPadding: 0, pillShape: true, stateColors: .themedDismissButton))

            Button(action: onAccept) {
                Text(UserText.webExtensionUpdatePermissionsAccept)
                    .padding(.horizontal, Constants.buttonLabelPadding)
                    .frame(height: Constants.buttonHeight)
            }
            .buttonStyle(DefaultActionButtonStyle(enabled: true, topPadding: 0, bottomPadding: 0, stateColors: .themedActionButton, pillShape: true))
            .fixedSize()
        }
    }
}
