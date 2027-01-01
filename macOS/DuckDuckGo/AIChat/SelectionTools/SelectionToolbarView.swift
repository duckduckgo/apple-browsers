//
//  SelectionToolbarView.swift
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
import Common
import DesignResourcesKit
import DesignResourcesKitIcons
import SwiftUI

/// Windows' sizes, which match the toolbar the page drew before it moved to native. The bar and its buttons are
/// capsules on macOS, unlike Windows' rounded rectangles.
enum SelectionToolbarMetrics {
    static let barHeight: CGFloat = 36
    static let buttonHeight: CGFloat = 28
    static let labelSize: CGFloat = 13
    static let dividerHeight: CGFloat = 20
    static let iconSize: CGFloat = 16
    static let menuCornerRadius: CGFloat = 16
    static let menuPadding: CGFloat = 4
    static let menuRowHeight: CGFloat = 30
    static let menuRowCornerRadius: CGFloat = 6
    static let menuMinWidth: CGFloat = 168
}

extension View {

    /// The toolbar's and its menus' backing: Liquid Glass where macOS draws it, so they match the system's own
    /// floating controls, and the solid surface with a border elsewhere.
    @ViewBuilder
    func selectionToolbarSurface(_ shape: some InsettableShape, palette: DesignResourcesKit.ColorPalette) -> some View {
        if #available(macOS 26, *), AppVersion.isLiquidGlassSupported {
            modifier(SelectionToolbarGlass(shape: shape, palette: palette))
        } else {
            background(shape.fill(Color(designSystemColor: .surfaceTertiary, palette: palette)))
                .overlay(shape.strokeBorder(Color(designSystemColor: .containerBorderPrimary, palette: palette), lineWidth: 1))
        }
    }
}

@available(macOS 26, *)
private struct SelectionToolbarGlass<SurfaceShape: Shape>: ViewModifier {

    let shape: SurfaceShape
    let palette: DesignResourcesKit.ColorPalette
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            // Dark glass over a white page measured 3.2:1 for the white labels; under the glass, this brings them to
            // 5.9:1. Light glass stays above 11:1 over a black page without it.
            .background(shape.fill(colorScheme == .dark ? Color(designSystemColor: .surfaceTertiary, palette: palette).opacity(0.6) : .clear))
            .glassEffect(.regular, in: shape)
    }
}

/// The selection toolbar: the Duck.ai logo leads, as Ask's button when Ask is available; then the actions that fit,
/// the "More" button and the close button. Collapsed, it's the logo alone, and pointing at it expands it.
struct SelectionToolbarView: View {

    private static let moreButton = "more"

    @ObservedObject var model: SelectionToolbarViewModel
    @ObservedObject var menus: SelectionToolbarMenus
    @ObservedObject private var themeManager: ThemeManager = NSApp.delegateTyped.themeManager

    var body: some View {
        HStack(spacing: 0) {
            leading
            if !model.isCollapsed {
                ForEach(model.visibleActions) { item in
                    divider
                    actionButton(item)
                }
                divider
                // Always after the actions, since its menu also holds the toolbar's own options.
                SelectionToolbarButton(isActive: menus.activeButton == Self.moreButton, horizontalPadding: 6,
                                       onHover: { isInside, anchor in
                                           if isInside {
                                               menus.open(SelectionToolbarMenuEntry.more(in: model), for: Self.moreButton, anchor: anchor)
                                           } else {
                                               menus.closeSoon()
                                           }
                                       },
                                       action: { anchor in
                                           menus.open(SelectionToolbarMenuEntry.more(in: model), for: Self.moreButton, anchor: anchor)
                                       }) {
                    glyph(DesignSystemImages.Glyphs.Size16.menuDots)
                }
                .help(UserText.selectionToolbarMore)
                .accessibilityLabel(UserText.selectionToolbarMore)
                divider
                SelectionToolbarButton(isActive: false, horizontalPadding: 6,
                                       onHover: { isInside, _ in
                                           if isInside {
                                               menus.closeAll()
                                           }
                                       },
                                       action: { _ in model.dismiss() }) {
                    glyph(DesignSystemImages.Glyphs.Size16.close)
                }
                .help(UserText.close)
                .accessibilityLabel(UserText.close)
            }
            if model.isSentShown {
                sent
            }
        }
        .padding(.horizontal, 4)
        .frame(height: SelectionToolbarMetrics.barHeight)
        .selectionToolbarSurface(Capsule(style: .continuous), palette: themeManager.designColorPalette)
        .background(SelectionToolbarHoverArea { isInside in
            // Pointing at the chip opens the full toolbar; nothing the user does collapses it.
            if isInside {
                model.expand()
            }
        })
        .fixedSize()
        // The panel takes a new size a moment after SwiftUI lays the toolbar out, and until then the content would sit
        // in the middle of the old size. When an action shrinks the toolbar to the chip, that moves the chip out from
        // under the pointer that clicked and back, which AppKit reports as the pointer leaving and coming back.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .environment(\.designSystemPalette, themeManager.designColorPalette)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(UserText.selectionToolbarLabel)
    }

    @ViewBuilder
    private var leading: some View {
        if model.isAskAvailable {
            SelectionToolbarButton(isActive: false, horizontalPadding: 6,
                                   onHover: { isInside, _ in
                                       if isInside {
                                           menus.closeAll()
                                       }
                                   },
                                   action: { _ in model.ask() }) {
                HStack(spacing: 0) {
                    logo
                    if !model.isCollapsed {
                        label(UserText.selectionToolbarAsk)
                            .padding(.leading, 6)
                            .padding(.trailing, 4)
                    }
                }
            }
            .accessibilityLabel(UserText.selectionToolbarAsk)
        } else {
            logo
                .padding(.horizontal, 6)
                .accessibilityHidden(true)
        }
    }

    private func actionButton(_ item: SelectionActionItem) -> some View {
        let isActive = menus.activeButton == item.id
        return SelectionToolbarButton(isActive: isActive, horizontalPadding: 10,
                                      onHover: { isInside, anchor in
                                          guard isInside else {
                                              menus.closeSoon()
                                              return
                                          }
                                          if item.choices.isEmpty {
                                              menus.closeAll()
                                          } else {
                                              menus.open(SelectionToolbarMenuEntry.choices(item.choices, in: model), for: item.id, anchor: anchor)
                                          }
                                      },
                                      // Clicking opens the choices too, but never closes them: they close once the pointer leaves.
                                      action: { anchor in
                                          if item.choices.isEmpty {
                                              model.run(item)
                                          } else {
                                              menus.open(SelectionToolbarMenuEntry.choices(item.choices, in: model), for: item.id, anchor: anchor)
                                          }
                                      }) {
            HStack(spacing: 6) {
                glyph(isActive && !item.choices.isEmpty ? DesignSystemImages.Glyphs.Size16.chevronDownMedium
                                                        : SelectionSkillIcons.image(named: item.iconName))
                label(item.title)
            }
        }
        .accessibilityLabel(item.title)
    }

    private var sent: some View {
        HStack(spacing: 4) {
            Image(nsImage: DesignSystemImages.Glyphs.Size16.check)
                .resizable()
                .renderingMode(.template)
                .foregroundColor(color(.iconsSecondary))
                .frame(width: 14, height: 14)
            Text(UserText.selectionToolbarSent)
                .font(.system(size: 12))
                .foregroundColor(color(.textSecondary))
                .lineLimit(1)
        }
        .padding(.leading, 4)
        .padding(.trailing, 8)
    }

    private var logo: some View {
        Image(nsImage: DesignSystemImages.Color.Size16.duckAI)
            .frame(width: SelectionToolbarMetrics.iconSize, height: SelectionToolbarMetrics.iconSize)
    }

    private var divider: some View {
        Rectangle()
            .fill(color(.containerBorderPrimary))
            .frame(width: 1, height: SelectionToolbarMetrics.dividerHeight)
            .padding(.horizontal, 4)
    }

    private func glyph(_ image: NSImage) -> some View {
        Image(nsImage: image)
            .renderingMode(.template)
            .foregroundColor(color(.iconsPrimary))
            .frame(width: SelectionToolbarMetrics.iconSize, height: SelectionToolbarMetrics.iconSize)
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: SelectionToolbarMetrics.labelSize))
            .foregroundColor(color(.textPrimary))
            .lineLimit(1)
            .fixedSize()
    }

    private func color(_ color: DesignSystemColor) -> Color {
        Color(designSystemColor: color, palette: themeManager.designColorPalette)
    }
}

/// A pill button on the toolbar, highlighted while the pointer is over it or its menu is open.
private struct SelectionToolbarButton<Label: View>: View {

    let isActive: Bool
    let horizontalPadding: CGFloat
    /// With the button's frame on screen, to anchor a menu to.
    let onHover: (_ isInside: Bool, _ anchor: NSRect) -> Void
    let action: (_ anchor: NSRect) -> Void
    @ViewBuilder let label: () -> Label

    @State private var isHovered = false
    @State private var anchor = SelectionToolbarAnchor()
    @Environment(\.designSystemPalette) private var palette

    var body: some View {
        Button { action(anchor.screenFrame) } label: {
            label()
                .padding(.horizontal, horizontalPadding)
                .frame(height: SelectionToolbarMetrics.buttonHeight)
                .background(
                    Capsule(style: .continuous)
                        .fill(isHovered || isActive ? Color(designSystemColor: .controlsFillPrimary, palette: palette) : .clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .background(SelectionToolbarHoverArea(anchor: anchor) { isInside in
            isHovered = isInside
            onHover(isInside, anchor.screenFrame)
        })
    }
}

/// Where the selection toolbar shows.
@MainActor
protocol SelectionToolbarHosting: AnyObject {
    /// The toolbar's size for its current content, in points.
    var toolbarSize: CGSize { get }
    /// Called when the toolbar's content changes size, as when it expands from the chip.
    var onSizeChange: (() -> Void)? { get set }
    /// Shows `model`'s toolbar once it's placed.
    func show(_ model: SelectionToolbarViewModel)
    /// `topLeft` is in points from `webView`'s top-left; `nil` hides the toolbar but keeps it for the next placement.
    func place(at topLeft: CGPoint?, in webView: NSView)
    func hide()
}

/// Shows the toolbar in its own panel above the browser window.
@MainActor
final class SelectionToolbarPanelHost: SelectionToolbarHosting {

    var onSizeChange: (() -> Void)?

    private let panel = SelectionToolbarPanel()
    private var hostingView: SelectionToolbarHostingView<SelectionToolbarView>?
    private let menus = SelectionToolbarMenus()

    var toolbarSize: CGSize {
        hostingView?.fittingSize ?? .zero
    }

    func show(_ model: SelectionToolbarViewModel) {
        menus.closeAll()
        menus.model = model
        menus.toolbarPanel = panel
        let view = SelectionToolbarView(model: model, menus: menus)
        if let hostingView {
            hostingView.rootView = view
        } else {
            let hostingView = SelectionToolbarHostingView(rootView: view)
            hostingView.onSizeChange = { [weak self] in self?.onSizeChange?() }
            panel.contentView = hostingView
            self.hostingView = hostingView
        }
    }

    func place(at topLeft: CGPoint?, in webView: NSView) {
        guard let topLeft, let window = webView.window,
              let frame = Self.screenFrame(topLeft: topLeft, size: toolbarSize, in: webView) else {
            hide()
            return
        }
        // An open menu is placed once against its button, so it would be left behind.
        if panel.frame.origin != frame.origin {
            menus.closeAll()
        }
        panel.show(at: frame, above: window)
    }

    func hide() {
        // Before the menus close: a button the pointer leaves starts the timer that closes them.
        hostingView?.pointerDidLeave()
        menus.closeAll()
        panel.hide()
    }

    /// A toolbar of `size` with its top-left at `topLeft`, in points from `view`'s top-left, on screen (y up).
    static func screenFrame(topLeft: CGPoint, size: CGSize, in view: NSView) -> NSRect? {
        guard let window = view.window else { return nil }
        let inView = NSPoint(x: topLeft.x, y: view.isFlipped ? topLeft.y : view.bounds.height - topLeft.y)
        let onScreen = window.convertPoint(toScreen: view.convert(inView, to: nil))
        return NSRect(x: onScreen.x, y: onScreen.y - size.height, width: size.width, height: size.height)
    }

    deinit {
        // A child window outlives its owner until its parent closes.
        let panel = panel
        let menus = menus
        DispatchQueue.main.async {
            menus.closeAll()
            panel.hide()
            panel.contentView = nil
            panel.close()
        }
    }
}
