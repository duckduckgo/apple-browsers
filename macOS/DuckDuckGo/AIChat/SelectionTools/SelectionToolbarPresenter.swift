//
//  SelectionToolbarPresenter.swift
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

import AIChat
import AppKit
import Combine

/// Shows the Duck.ai selection toolbar over the selected tab's web view, where the page reports the user selected text.
/// A port of the Windows browser's presenter, for the one tab a window shows at a time.
@MainActor
final class SelectionToolbarPresenter {

    /// What the toolbar is doing for the bound tab.
    private enum Phase {
        case idle
        case shown(SelectionToolbarViewModel)
        /// Hidden while the web view's context menu is open, to come back collapsed for `selection` once it closes.
        case waitingForMenu
    }

    /// The smart-magnify animation outlasts the event that starts it.
    static let magnificationSettleDelay: TimeInterval = 0.5

    private let makeHost: @MainActor () -> SelectionToolbarHosting
    /// Made on first use: most windows never show the toolbar.
    private var createdHost: SelectionToolbarHosting?
    private var host: SelectionToolbarHosting {
        if let createdHost { return createdHost }
        let host = makeHost()
        host.onSizeChange = { [weak self] in self?.reposition() }
        createdHost = host
        return host
    }
    private let config: (URL?) -> SelectionToolsConfig
    private let skillActions: SelectionSkillActions
    private let perform: (SelectionSkillRequest, _ text: String, _ pageURL: URL?, _ pageTitle: String?) -> Void
    private let hideToolsEverywhere: () -> Void
    private let openSettings: () -> Void
    private let hostWindow: () -> NSWindow?
    private let schedule: SelectionToolbarViewModel.Schedule
    private let clickGuard: SelectionToolbarClickGuard
    private let pixels: SelectionToolsInstrumentation

    private weak var selectionTools: SelectionToolsTabExtensionProtocol?
    private weak var webView: WebView?
    private var pageTitle: () -> String? = { nil }
    private var tabCancellables = Set<AnyCancellable>()
    private var magnificationRecheck: AnyCancellable?

    private var phase = Phase.idle
    /// The selection shown, or waiting for the context menu to close.
    private var selection: SelectionToolbarSelection?
    /// The side the toolbar took for the selection the user last made, kept while the page moves it.
    private var side: SelectionToolbarSide?
    /// The page last said something of its own, a sticky header say, covers the selection.
    private var occluded = false
    private var isContextMenuOpen = false

    /// - Parameters:
    ///   - perform: Runs a request on the selected text, from the page that reported it.
    ///   - hideToolsEverywhere: Turns the toolbar setting off.
    ///   - hostWindow: The window the presenter shows the toolbar in. A pinned tab's web view can move to another
    ///     window, where the toolbar doesn't follow it.
    init(makeHost: @escaping @MainActor () -> SelectionToolbarHosting = { SelectionToolbarPanelHost() },
         config: @escaping (URL?) -> SelectionToolsConfig,
         skillActions: SelectionSkillActions,
         perform: @escaping (SelectionSkillRequest, _ text: String, _ pageURL: URL?, _ pageTitle: String?) -> Void,
         hideToolsEverywhere: @escaping () -> Void,
         openSettings: @escaping () -> Void,
         hostWindow: @escaping () -> NSWindow?,
         clickGuard: SelectionToolbarClickGuard = SelectionToolbarClickGuard(),
         schedule: @escaping SelectionToolbarViewModel.Schedule = SelectionToolbarViewModel.scheduleOnMain,
         pixels: SelectionToolsInstrumentation = SelectionToolsPixels()) {
        self.makeHost = makeHost
        self.config = config
        self.skillActions = skillActions
        self.perform = perform
        self.hideToolsEverywhere = hideToolsEverywhere
        self.openSettings = openSettings
        self.hostWindow = hostWindow
        self.clickGuard = clickGuard
        self.schedule = schedule
        self.pixels = pixels
    }

    /// Follows the tab whose web view the window shows, or none. The tab that loses it keeps its toolbar's state, so
    /// the toolbar comes back as it was when the tab does.
    func bind(selectionTools: SelectionToolsTabExtensionProtocol?, webView: WebView?, pageTitle: @escaping () -> String?) {
        guard selectionTools !== self.selectionTools || webView !== self.webView else { return }
        hideForTab()
        tabCancellables.removeAll()
        magnificationRecheck = nil
        self.selectionTools = selectionTools
        self.webView = webView
        self.pageTitle = pageTitle
        isContextMenuOpen = false
        guard let selectionTools, let webView else { return }

        selectionTools.eventPublisher
            .sink { [weak self] in self?.handle($0) }
            .store(in: &tabCancellables)
        webView.$isContextMenuOpen
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] in $0 ? self?.contextMenuDidOpen() : self?.contextMenuDidClose() }
            .store(in: &tabCancellables)
        // The sidebar, the window and the find bar all resize the web view.
        NotificationCenter.default.publisher(for: NSView.frameDidChangeNotification, object: webView)
            .sink { [weak self] _ in self?.reposition() }
            .store(in: &tabCancellables)
        webView.magnificationChangePublisher
            .sink { [weak self] in self?.magnificationDidChange() }
            .store(in: &tabCancellables)

        if let collapsed = selectionTools.toolbarHiddenForTab, let reported = selectionTools.selection {
            present(reported, collapsed: collapsed)
        }
    }

    // MARK: - Page reports

    private func handle(_ event: SelectionToolsEvent) {
        switch event {
        case .toolbarRequested(let reported, let forContextMenu):
            show(reported, forContextMenu: forContextMenu)
        case .moved(let rect, let devicePixelRatio, let occluded):
            move(to: rect, devicePixelRatio: devicePixelRatio, occluded: occluded)
        case .cleared:
            clear()
        case .dismissed:
            hide()
        case .menuActionsReported:
            break
        }
    }

    private func show(_ reported: SelectionToolbarSelection, forContextMenu: Bool) {
        let config = config(reported.pageURL)
        guard config.availability == .toolbar else {
            clear()
            return
        }

        // Ahead of the context menu's handling, so the menu closing doesn't bring the toolbar back either.
        if let selectionID = reported.selectionID, selectionID == selectionTools?.dismissedSelectionID {
            hide()
            return
        }
        selectionTools?.dismissedSelectionID = nil

        // The context menu offers the same actions, so the toolbar waits for it to close.
        if forContextMenu || isContextMenuOpen {
            hideForMenu(reported)
            return
        }

        // A selection that came back after the menu, without the menu saying it closed, comes back as the chip.
        let afterMenu: Bool
        switch phase {
        case .waitingForMenu: afterMenu = selection?.text == reported.text
        case .shown:
            // A Shift key-up, say, reports the same selection again.
            if let shown = selection, shown.offersSame(as: reported) {
                selection = reported
                resetPlacement()
                reposition(movedByPage: true)
                return
            }
            afterMenu = false
        case .idle: afterMenu = false
        }

        present(reported, collapsed: afterMenu || config.startCollapsed, askAvailable: config.askAvailable)
    }

    private func move(to rect: SelectionRect, devicePixelRatio: Double, occluded: Bool) {
        // Reports can arrive out of order: a move never brings back a selection that's gone.
        guard let current = selection else { return }
        selection = current.moved(to: rect, devicePixelRatio: devicePixelRatio)
        self.occluded = occluded
        reposition(movedByPage: true)
    }

    // MARK: - Context menu

    /// The context menu offers the same actions, so the toolbar steps aside while it's open.
    private func contextMenuDidOpen() {
        isContextMenuOpen = true
        if case .shown = phase, let selection {
            hideForMenu(selection)
        }
    }

    private func contextMenuDidClose() {
        isContextMenuOpen = false
        guard case .waitingForMenu = phase, let selection else { return }
        let config = config(selection.pageURL)
        guard config.availability == .toolbar else {
            clear()
            return
        }
        present(selection, collapsed: true, askAvailable: config.askAvailable)
    }

    private func hideForMenu(_ reported: SelectionToolbarSelection) {
        createdHost?.hide()
        phase = .waitingForMenu
        selection = reported
    }

    // MARK: - Showing

    private func present(_ reported: SelectionToolbarSelection, collapsed: Bool) {
        let config = config(reported.pageURL)
        guard config.availability == .toolbar else {
            clear()
            return
        }
        present(reported, collapsed: collapsed, askAvailable: config.askAvailable)
    }

    private func present(_ reported: SelectionToolbarSelection, collapsed: Bool, askAvailable: Bool) {
        let model = SelectionToolbarViewModel(selection: reported,
                                              askAvailable: askAvailable,
                                              collapsed: collapsed,
                                              item: skillActions.item(for:),
                                              clickGuard: clickGuard,
                                              schedule: schedule,
                                              perform: { [weak self] actionID, parameter in
                                                  self?.run(actionID, parameter: parameter, on: reported)
                                              },
                                              dismiss: { [weak self] in self?.dismiss() },
                                              hideTools: { [weak self] in self?.hideTools() },
                                              openSettings: { [weak self] in self?.openAISettings() })
        guard model.hasContent else {
            clear()
            return
        }

        phase = .shown(model)
        selection = reported
        selectionTools?.toolbarHiddenForTab = nil
        host.show(model)
        clickGuard.restart()
        resetPlacement()
        reposition()
        countShown(reported, collapsed: collapsed)
    }

    /// Once per selection: not again when the page reports it again, or when the toolbar comes back for it after the
    /// context menu or a tab switch.
    private func countShown(_ reported: SelectionToolbarSelection, collapsed: Bool) {
        guard let selectionTools else { return }
        if let counted = selectionTools.countedSelection, counted.offersSame(as: reported) {
            return
        }
        selectionTools.countedSelection = reported
        pixels.toolbarShown(inTab: ObjectIdentifier(selectionTools), collapsed: collapsed, selectionType: reported.selectionType,
                            editable: reported.editable)
    }

    /// A selection the user just made is in view and uncovered, and gets its side afresh.
    private func resetPlacement() {
        side = nil
        occluded = false
    }

    /// - Parameter movedByPage: The page reported where the selection is, which the click guard doesn't take on trust.
    private func reposition(movedByPage: Bool = false) {
        guard case .shown = phase, let selection, let webView else { return }
        guard let window = webView.window, window === hostWindow(),
              // Pinch zoom scales the page without the page reporting moves.
              webView.magnification == 1 else {
            host.place(at: nil, in: webView)
            return
        }

        let selectionRect = SelectionToolbarPlacement.rectInPoints(selection.rect, pageZoom: webView.pageZoom)
        let position = SelectionToolbarPlacement.position(of: selectionRect, toolbar: host.toolbarSize, viewport: webView.bounds.size, keeping: side)
        side = position.side
        let isVisible = position.isVisible && !occluded
        host.place(at: isVisible ? position.topLeft : nil, in: webView)
        clickGuard.placed(at: position.topLeft, isVisible: isVisible, movedByPage: movedByPage)
    }

    private func magnificationDidChange() {
        reposition()
        magnificationRecheck = schedule(Self.magnificationSettleDelay) { [weak self] in
            self?.reposition()
        }
    }

    // MARK: - Hiding

    private func hide() {
        phase = .idle
        selection = nil
        resetPlacement()
        createdHost?.hide()
    }

    private func clear() {
        hide()
        selectionTools?.toolbarHiddenForTab = nil
        selectionTools?.countedSelection = nil
    }

    /// Another tab took over, or the web view went away. The page keeps its selection, so the toolbar comes back as it
    /// was when the tab does.
    private func hideForTab() {
        switch phase {
        case .shown(let model): selectionTools?.toolbarHiddenForTab = model.isCollapsed
        case .waitingForMenu: selectionTools?.toolbarHiddenForTab = true
        case .idle: break
        }
        hide()
    }

    // MARK: - Actions

    private func run(_ actionID: String, parameter: String?, on reported: SelectionToolbarSelection) {
        guard let request = skillActions.request(for: actionID, parameter: parameter, text: reported.text, sourceLanguage: reported.sourceLanguage) else {
            return
        }
        let surface = toolbarSurface(of: actionID)
        perform(request, reported.text, reported.pageURL, pageTitle())
        if let surface {
            pixels.actionPicked(actionID, parameter: parameter, surface: surface, selectionType: reported.selectionType, editable: reported.editable)
        }
    }

    /// Read before the action runs: the toolbar collapses behind it. `nil` with no toolbar shown.
    private func toolbarSurface(of actionID: String) -> SelectionToolsActionSurface? {
        guard case .shown(let model) = phase else { return nil }
        return .toolbar(reachedFromChip: model.reachedFromChip, inOverflow: model.isInOverflow(actionID))
    }

    /// For this selection only. It stays counted, so the page reporting it again isn't another showing.
    private func dismiss() {
        guard case .shown(let model) = phase, let selection else { return }
        hide()
        selectionTools?.dismissToolbar(forSelectionID: selection.selectionID)
        pixels.toolbarDismissed(reachedFromChip: model.reachedFromChip, selectionType: selection.selectionType, editable: selection.editable)
    }

    /// The AI Settings toggle itself, so the tools stay off everywhere until turned back on there.
    private func hideTools() {
        hideToolsEverywhere()
        clear()
        pixels.overflowItemPicked(.hide)
        // A setting change too, so that pixel counts every turn-off, not just those in Settings. The toolbar only shows
        // while the setting is on, so this is always a change.
        pixels.settingChanged(.show, enabled: false)
    }

    private func openAISettings() {
        clear()
        openSettings()
        pixels.overflowItemPicked(.settings)
    }
}
