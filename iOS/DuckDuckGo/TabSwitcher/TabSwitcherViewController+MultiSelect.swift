//
//  TabSwitcherViewController+MultiSelect.swift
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

import AppExtensionTelemetry
import UIKit
import BrowserServicesKit
import AppTelemetry
import BrowserDataMigration
import Bookmarks
import Common
import DesignResourcesKit
import PixelKit

// MARK: Source agnostic action implementations
extension TabSwitcherViewController {

    func bookmarkTabs(withIndexPaths indexPaths: [IndexPath], title: String, message: String,
                      pixel: Pixel.Event, dailyPixel: Pixel.Event) {

        PixelKit.fire(pixel)
        PixelKit.fire(dailyPixel, frequency: .legacyDailyNoSuffix)

        func tabsToBookmarks(_ controller: TabSwitcherViewController) {
            let model = MenuBookmarksViewModel(bookmarksDatabase: controller.bookmarksDatabase, syncService: controller.syncService)
            model.favoritesDisplayMode = AppDependencyProvider.shared.appSettings.favoritesDisplayMode
            let result = controller.bookmarkTabs(withIndexPaths: indexPaths, viewModel: model)
            self.displayBookmarkAllStatusMessage(with: result, openTabsCount: controller.tabsModel.tabs.count)
        }

        if indexPaths.count == 1 {
            tabsToBookmarks(self)
        } else {
            let alert = UIAlertController(title: title,
                                          message: message,
                                          preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: UserText.actionCancel, style: .cancel))
            let bookmarkAction = UIAlertAction(title: UserText.actionBookmark, style: .default) { [weak self] _ in
                guard let self else { return }
                tabsToBookmarks(self)
            }
            bookmarkAction.accessibilityIdentifier = "TabSwitcher.BookmarkTabs.Confirm"
            alert.addAction(bookmarkAction)
            present(alert, animated: true, completion: nil)
        }
    }

    func bookmarkTabAt(_ indexPath: IndexPath) {
        guard let tab = tabsModel.get(tabAt: indexPath.row), let link = tab.link else { return }
        let viewModel = MenuBookmarksViewModel(bookmarksDatabase: self.bookmarksDatabase, syncService: self.syncService)
        viewModel.createBookmark(title: link.displayTitle, url: link.url)
        ActionMessageView.present(message: UserText.tabsBookmarked(withCount: 1),
                                  actionTitle: UserText.actionGenericEdit,
                                  onAction: {
            self.editBookmark(tab.link?.url)
        })
    }

    /// Toggles between grid and list (used by the legacy single toggle button).
    func onTabStyleChange() {
        applyTabsStyleChange(enableGrid: !tabSwitcherSettings.isGridViewEnabled)
    }

    /// Sets a specific grid/list style (used by the floating chrome's Grid/List menu).
    func setTabsStyle(_ style: TabsStyle) {
        let enableGrid = style == .grid
        guard tabSwitcherSettings.isGridViewEnabled != enableGrid else { return }
        applyTabsStyleChange(enableGrid: enableGrid)
    }

    private func applyTabsStyleChange(enableGrid: Bool) {
        guard isProcessingUpdates == false else { return }

        isProcessingUpdates = true
        // Idea is here to wait for any pending processing of reconfigureItems on a cells,
        // so when transition to/from grid happens we can request cells without any issues
        // related to mismatched identifiers.
        // Alternative is to use reloadItems instead of reconfigureItems but it looks very bad
        // when tabs are reloading in the background.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }

            tabSwitcherSettings.isGridViewEnabled = enableGrid

            if tabSwitcherSettings.isGridViewEnabled {
                PixelKit.fire(Pixel.Event.tabSwitcherGridEnabled)
            } else {
                PixelKit.fire(Pixel.Event.tabSwitcherListEnabled)
            }

            self.refreshDisplayModeButton()

            UIView.transition(with: view,
                              duration: 0.3,
                              options: .transitionCrossDissolve, animations: {
                self.refreshTitleViews()
                // Reload both pages so the inactive one also picks up the new cell type.
                self.normalPageController.reloadData()
                self.firePageController?.reloadData()
            }, completion: { _ in
                self.isProcessingUpdates = false
            })

            self.updateUIForSelectionMode()
        }
    }

    func burn(sender: AnyObject, prefersSheet: Bool = false) {
        func presentFireConfirmation() {
            let presenter = FireConfirmationPresenter()
            presenter.presentFireConfirmation(
                on: self,
                attachPopoverTo: sender,
                prefersSheet: prefersSheet,
                tabViewModel: nil,
                pixelSource: .tabSwitcher,
                fireContext: .default(daxDialogsManager: daxDialogsManager),
                browsingMode: selectedBrowsingMode,
                hasDuckAIChats: delegate?.tabSwitcherHasDuckAIChats(self) ?? false,
                onConfirm: { [weak self] fireRequest in
                    self?.forgetAll(fireRequest)
                },
                onCancel: { },
                onOpenSettings: { [weak self] in
                    guard let self else { return }
                    self.delegate?.tabSwitcherDidRequestDataClearingSettings(self)
                }
            )
        }

        let browsingModeParam = [PixelParameters.browsingMode: selectedBrowsingMode.pixelParamValue]
        PixelKit.fire(Pixel.Event.forgetAllPressedTabSwitching, options: .parameters(browsingModeParam))
        PixelKit.fire(Pixel.Event.forgetAllPressedTabSwitcherDaily, frequency: .legacyDailyNoSuffix, options: .parameters(browsingModeParam))
        ViewHighlighter.hideAll()
        presentFireConfirmation()
    }

    func transitionToMultiSelect() {
        self.isEditing = true
        pagingScrollView.isScrollEnabled = false
        activePageController.enterEditingMode()
        updateUIForSelectionMode()
        refreshTitleViews()
    }

    func transitionFromMultiSelect(reloadCollectionView: Bool = true) {
        self.isEditing = false
        pagingScrollView.isScrollEnabled = firePageController != nil
        activePageController.exitEditingMode(reloadData: reloadCollectionView)
        updateUIForSelectionMode()
        refreshTitleViews()
    }

    func closeAllTabs() {
        PixelKit.fire(Pixel.Event.tabSwitcherCloseAll)
        PixelKit.fire(Pixel.Event.tabSwitcherCloseAllDaily, frequency: .legacyDailyNoSuffix)

        let alert = UIAlertController(
            title: UserText.alertTitleCloseAllTabs(withCount: tabsModel.count),
            message: UserText.alertMessageCloseAllTabs(withCount: tabsModel.count),
            preferredStyle: .alert)

        alert.addAction(UIAlertAction(title: UserText.closeTabs(withCount: tabsModel.count),
                                      style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.fireConfirmCloseTabsPixel()
            self.delegate?.tabSwitcherDidRequestCloseAll(tabSwitcher: self)
        })

        alert.addAction(UIAlertAction(title: UserText.actionCancel,
                                      style: .cancel) { _ in })

        present(alert, animated: true)
    }

    func closeSelectedTabs() {
        self.closeTabs(withIndexPaths: activePageController.selectedIndexPaths,
                       confirmTitle: UserText.alertTitleCloseSelectedTabs(withCount: selectedTabs.count),
                       confirmMessage: UserText.alertMessageCloseTabs(withCount: selectedTabs.count))
    }

    func closeTabs(withIndexPaths indexPaths: [IndexPath], confirmTitle: String, confirmMessage: String) {

        let alert = UIAlertController(
            title: confirmTitle,
            message: confirmMessage,
            preferredStyle: .alert)

        alert.addAction(UIAlertAction(title: UserText.actionCancel,
                                      style: .cancel) { _ in })

        let closeAction = UIAlertAction(title: UserText.closeTabs(withCount: indexPaths.count),
                                        style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.fireConfirmCloseTabsPixel()
            self.activePageController.deleteTabsAtIndexPaths(indexPaths)
        }
        closeAction.accessibilityIdentifier = "TabSwitcher.CloseTabs.Confirm"
        alert.addAction(closeAction)

        present(alert, animated: true)
    }

    func fireConfirmCloseTabsPixel() {
        PixelKit.fire(Pixel.Event.tabSwitcherConfirmCloseTabs)
        PixelKit.fire(Pixel.Event.tabSwitcherConfirmCloseTabsDaily, frequency: .legacyDailyNoSuffix)
    }

    func deselectAllTabs() {
        PixelKit.fire(Pixel.Event.tabSwitcherDeselectAll)
        PixelKit.fire(Pixel.Event.tabSwitcherDeselectAllDaily, frequency: .legacyDailyNoSuffix)
        activePageController.deselectAll()
        activePageController.reloadData()
        updateUIForSelectionMode()
        refreshTitleViews()
    }

    func selectAllTabs() {
        PixelKit.fire(Pixel.Event.tabSwitcherSelectAll)
        PixelKit.fire(Pixel.Event.tabSwitcherSelectAllDaily, frequency: .legacyDailyNoSuffix)
        activePageController.reloadData()
        activePageController.selectAll()
        updateUIForSelectionMode()
        refreshTitleViews()
    }

    func shareTabs(_ tabs: [Tab]) {
        PixelKit.fire(Pixel.Event.tabSwitcherSelectModeMenuShareLinks)
        PixelKit.fire(Pixel.Event.tabSwitcherSelectModeMenuShareLinksDaily, frequency: .legacyDailyNoSuffix)

        let sharingItems = tabs.compactMap { $0.link?.url }
        let controller = UIActivityViewController(activityItems: sharingItems, applicationActivities: nil)

        // Generically show the share sheet in the middle of the screen when on iPad
        if let popoverController = controller.popoverPresentationController {
            popoverController.sourceView = view
            popoverController.sourceRect = CGRect(
                x: view.bounds.midX,
                y: view.bounds.midY,
                width: 0,
                height: 0
            )
            popoverController.permittedArrowDirections = []
        }
        present(controller, animated: true)
    }

    func closeOtherTabs(retainingIndexPaths indexPaths: [IndexPath], pixel: Pixel.Event, dailyPixel: Pixel.Event) {
        PixelKit.fire(pixel)
        PixelKit.fire(dailyPixel, frequency: .legacyDailyNoSuffix)

        let otherIndexPaths = Set<IndexPath>(tabsModel.tabs.indices.map {
            IndexPath(row: $0, section: 0)
        }).subtracting(indexPaths)

        guard !otherIndexPaths.isEmpty else { return }

        self.closeTabs(withIndexPaths: [IndexPath](otherIndexPaths),
                       confirmTitle: UserText.alertTitleCloseOtherTabs(withCount: otherIndexPaths.count),
                       confirmMessage: UserText.alertMessageCloseOtherTabs(withCount: otherIndexPaths.count))
    }

}

// MARK: UI updating
extension TabSwitcherViewController {
    
    func updateUIForSelectionMode() {
        if AppWidthObserver.shared.isLargeWidth {
            interfaceMode = isEditing ? .editingLargeSize : .largeSize
        } else {
            interfaceMode = isEditing ? .editingRegularSize : .regularSize
        }

        let showAIChatButton = aiChatSettings.isAIChatTabSwitcherUserSettingsEnabled
        let containsWebPages = tabsModel.tabs.contains(where: { $0.link != nil })

        let state: TabSwitcherToolbarState
        if isEditing {
            state = AppWidthObserver.shared.isLargeWidth
                ? .editingLargeSize(selectedCount: selectedTabs.count, totalCount: tabsModel.count)
                : .editingRegularSize(selectedCount: selectedTabs.count, totalCount: tabsModel.count)
        } else {
            state = AppWidthObserver.shared.isLargeWidth
                ? .largeSize(selectedCount: selectedTabs.count, totalCount: tabsModel.count,
                             containsWebPages: containsWebPages, showAIChat: showAIChatButton,
                             canDismissOnEmpty: canDismissOnEmpty)
                : .regularSize(selectedCount: selectedTabs.count, totalCount: tabsModel.count,
                               containsWebPages: containsWebPages, showAIChat: showAIChatButton,
                               canDismissOnEmpty: canDismissOnEmpty)
        }

        chrome.update(state: state,
                      tabsStyle: tabsStyle,
                      canShowSelectionMenu: multiSelectMenuState.canShowSelectionMenu,
                      isEditing: isEditing)
        applyCollectionContentInsets()
        chrome.trackScrollEdge(of: collectionView)
    }

    func applyCollectionContentInsets() {
        chrome.applyCollectionContentInset(to: normalPageController.collectionView)
        if let firePageController {
            if let fireCollectionView = firePageController.collectionView {
                chrome.applyCollectionContentInset(to: fireCollectionView)
            }
            firePageController.applyFloatingTopClearance(chrome.topBarBottomOffset)
        }
    }
    
    /// Describes the selection menu for the current selection, so that both the menu contents and
    /// the enabled state of the control presenting it are derived from the same, up to date, state.
    var multiSelectMenuState: TabSwitcherMultiSelectMenuState {
        let selectedTabObjects = selectedTabs.compactMap { tabsModel.get(tabAt: $0.row) }
        let isFloatingTabSwitcherEnabled = floatingUIManager.isFloatingTabSwitcherEnabled
        return TabSwitcherMultiSelectMenuState(
            selectedCount: selectedTabObjects.count,
            totalCount: tabsModel.count,
            selectedContainsWebPages: selectedTabObjects.contains(where: { $0.link != nil }),
            allContainsWebPages: tabsModel.tabs.contains(where: { $0.link != nil }),
            shouldShowSelectionToggleActions: !isFloatingTabSwitcherEnabled,
            shouldShowCloseSelectedAction: !isFloatingTabSwitcherEnabled || interfaceMode.isLarge,
            browsingMode: selectedBrowsingMode
        )
    }

    func createMultiSelectionMenu() -> UIMenu {
        let state = multiSelectMenuState
        return menuBuilder.multiSelectionMenu(state: state, actions: TabSwitcherMultiSelectMenuActions(
            onDeselectAll: { [weak self] in self?.deselectAllTabs() },
            onSelectAll: { [weak self] in self?.selectAllTabs() },
            onShare: { [weak self] in self?.selectModeShareLinks() },
            onBookmarkSelected: { [weak self] in self?.selectModeBookmarkSelected() },
            onCloseOther: { [weak self] in self?.selectModeCloseOtherTabs() },
            onCloseSelected: { [weak self] in self?.selectModeCloseSelectedTabs() },
            onBookmarkAll: { [weak self] in self?.selectModeBookmarkAll() },
            makeAskDuckAIAction: { [weak self] in self?.makeMultiSelectionAskDuckAIAction() }
        ))
    }

    func createEditMenu() -> UIMenu {
        return menuBuilder.editMenu(actions: TabSwitcherEditMenuActions(
            onEnterSelectMode: { [weak self] in self?.editMenuEnterSelectMode() },
            onCloseAll: { [weak self] in self?.editMenuCloseAllTabs() }
        ))
    }

    /// Takes indexes of tabs to create long menu for.  Internally creates tab array for those
    /// indexes, then passes either tabs or indexes to the handlers to reduce [Int] -> [Tab] conversions.
    func createLongPressMenuForTabs(atIndexPaths indexPaths: [IndexPath]) -> UIMenu {
        let tabs = indexPaths.map { tabsModel.get(tabAt: $0.row) }.compactMap { $0 }
        let containsWebPages = tabs.contains(where: { $0.link != nil })

        let title = tabs.count > 1 ? UserText.numberOfSelectedTabsForMenuTitle(withCount: tabs.count)
            // If there's a single web page tab use the hostname, failing that don't provide a title
            : tabs.first?.link?.url.host?.droppingWwwPrefix() ?? ""

        let state = TabSwitcherLongPressMenuState(
            pressedCount: tabs.count,
            totalCount: tabsModel.count,
            pressedContainsWebPages: containsWebPages,
            isEditing: isEditing,
            title: title,
            browsingMode: selectedBrowsingMode
        )
        let onAskDuckAI: (() -> Void)?
        if state.canSelect, aiChatMenusFeature.isAvailable,
           delegate?.tabSwitcherSupportsAIChatDrafts == true,
           !TabSwitcherAIChatAttachmentPolicy.eligibleTabs(in: tabs).isEmpty {
            onAskDuckAI = { [weak self] in self?.openAIChatWithTabs(tabs, source: .tabSwitcherLongPress) }
        } else {
            onAskDuckAI = nil
        }

        return menuBuilder.longPressMenu(state: state, actions: TabSwitcherLongPressMenuActions(
            onShare: { [weak self] in self?.longPressMenuShareLinks(tabs: tabs) },
            onBookmark: { [weak self] in self?.longPressMenuBookmarkTabs(indexPaths: indexPaths) },
            makeMultiSelectionAskDuckAIAction: { [weak self] in
                guard !tabs.isEmpty, tabs.count == indexPaths.count else { return nil }
                return self?.makeMultiSelectionAskDuckAIAction(including: tabs)
            },
            onSelect: { [weak self] in self?.longPressMenuSelectTabs(indexPaths: indexPaths) },
            onClose: { [weak self] in self?.longPressMenuCloseTabs(indexPaths: indexPaths) },
            onCloseOther: { [weak self] in self?.longPressMenuCloseOtherTabs(retainingIndexPaths: indexPaths) },
            onAskDuckAI: onAskDuckAI
        ))
    }

    private func shouldShowBookmarkThisPageLongPressMenuItem(_ tab: Tab, _ bookmarksModel: MenuBookmarksViewModel) -> Bool {
        return tab.link?.url != nil &&
        bookmarksModel.bookmark(for: tab.link!.url) == nil &&
        tabsModel.count > selectedTabs.count
    }

}

// MARK: Button configuration
extension TabSwitcherViewController {
    // Button configuration is now handled in TabSwitcherBarsStateHandler
    // via the chrome's actions, configured in viewDidLoad() through makeChromeActions()
}

extension TabSwitcherViewController {

    var aiChatMenusFeature: AIChatTabSwitcherMenusFeature {
        AIChatTabSwitcherMenusFeature(featureFlagger: featureFlagger)
    }

    func openAIChatWithTabs(_ tabs: [Tab], source: AIChatEntryPointSource) {
        guard !isProcessingUpdates, !isBeingDismissed, presentedViewController == nil,
              aiChatMenusFeature.isAvailable, delegate?.tabSwitcherSupportsAIChatDrafts == true,
              tabs.allSatisfy({ tab in tabsModel.tabs.contains(where: { $0 === tab }) }) else { return }
        let eligibleTabs = TabSwitcherAIChatAttachmentPolicy.eligibleTabs(in: tabs)
        guard !eligibleTabs.isEmpty else { return }
        delegate?.tabSwitcher(self, didRequestAIChatWith: eligibleTabs, source: source)
    }
}

// MARK: Edit menu actions
extension TabSwitcherViewController {

    func editMenuEnterSelectMode() {
        PixelKit.fire(Pixel.Event.tabSwitcherEditMenuSelectTabs)
        PixelKit.fire(Pixel.Event.tabSwitcherEditMenuSelectTabsDaily, frequency: .legacyDailyNoSuffix)

        guard floatingUIManager.isFloatingTabSwitcherEnabled else {
            transitionToMultiSelect()
            return
        }

        shouldEnterMultiSelectAfterEditMenuDismissal = true
    }

    func editMenuDidDismiss() {
        guard shouldEnterMultiSelectAfterEditMenuDismissal, !isEditing else { return }
        shouldEnterMultiSelectAfterEditMenuDismissal = false
        transitionToMultiSelect()
    }

    func editMenuCloseAllTabs() {
        PixelKit.fire(Pixel.Event.tabSwitcherEditMenuCloseAllTabs)
        PixelKit.fire(Pixel.Event.tabSwitcherEditMenuCloseAllTabsDaily, frequency: .legacyDailyNoSuffix)
        closeAllTabs()
    }

}

// MARK: Select mode menu actions
extension TabSwitcherViewController {

    private func multiSelectionAIChatTabs(including contextTabs: [Tab]) -> [Tab] {
        guard isEditing, aiChatMenusFeature.isAvailable,
              delegate?.tabSwitcherSupportsAIChatDrafts == true else { return [] }
        let selection = selectedTabs
        let orderedTabs = selection.sorted().compactMap { tabsModel.get(tabAt: $0.row) }
        guard orderedTabs.count == selection.count else { return [] }
        return TabSwitcherAIChatAttachmentPolicy.eligibleMultiSelection(
            in: orderedTabs,
            contextTabs: contextTabs,
            configuredLimit: aiChatSettings.aiChatAttachMoreTabsLimit
        )
    }

    private func makeMultiSelectionAskDuckAIAction(including contextTabs: [Tab] = []) -> (() -> Void)? {
        let tabs = multiSelectionAIChatTabs(including: contextTabs)
        guard !tabs.isEmpty else { return nil }
        return { [weak self] in
            guard let self, self.multiSelectionAIChatTabs(including: contextTabs).map(\.uid) == tabs.map(\.uid) else { return }
            self.openAIChatWithTabs(tabs, source: .tabSwitcherSelectMode)
        }
    }

    func restoreMultiSelection(tabIDs: Set<TabUID>) {
        let indexPaths = tabsModel.tabs.enumerated().compactMap { index, tab in
            tabIDs.contains(tab.uid) ? IndexPath(row: index, section: 0) : nil
        }
        guard tabIDs.isEmpty || !indexPaths.isEmpty else { return }
        transitionToMultiSelect()
        for indexPath in indexPaths {
            collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
            (collectionView.cellForItem(at: indexPath) as? TabViewCell)?.refreshSelectionAppearance()
        }
        updateUIForSelectionMode()
        refreshTitleViews()
    }

    func selectModeCloseSelectedTabs() {
        self.closeTabs(withIndexPaths: selectedTabs,
                       confirmTitle: UserText.alertTitleCloseSelectedTabs(withCount: self.selectedTabs.count),
                       confirmMessage: UserText.alertMessageCloseTabs(withCount: self.selectedTabs.count))
    }

    func selectModeCloseOtherTabs() {
        closeOtherTabs(retainingIndexPaths: selectedTabs,
                       pixel: .tabSwitcherSelectModeMenuCloseOtherTabs,
                       dailyPixel: .tabSwitcherSelectModeMenuCloseOtherTabsDaily)
    }

    func selectModeBookmarkAll() {
        bookmarkTabs(withIndexPaths: tabsModel.tabs.indices.map { IndexPath(row: $0, section: 0) },
                     title: UserText.alertTitleBookmarkAll(withCount: tabsModel.count),
                     message: UserText.alertBookmarkAllMessage,
                     pixel: .tabSwitcherSelectModeMenuBookmarkAllTabs,
                     dailyPixel: .tabSwitcherSelectModeMenuBookmarkAllTabsDaily)
    }

    func selectModeBookmarkSelected() {
        bookmarkTabs(withIndexPaths: selectedTabs,
                     title: UserText.alertTitleBookmarkSelectedTabs(withCount: selectedTabs.count),
                     message: UserText.alertBookmarkAllMessage,
                     pixel: .tabSwitcherSelectModeMenuBookmarkTabs,
                     dailyPixel: .tabSwitcherSelectModeMenuBookmarkTabsDaily)
    }

    func selectModeShareLinks() {
        shareTabs(selectedTabs.compactMap { tabsModel.get(tabAt: $0.row) })
    }

}

// MARK: Long press menu actions
extension TabSwitcherViewController {

    func longPressMenuCloseSelectedTabs() {
        closeSelectedTabs()
    }

    func longPressMenuShareSelectedLinks() {
        shareTabs(selectedTabs.map { tabsModel.get(tabAt: $0.row) }.compactMap { $0 })
    }

    func longPressMenuBookmarkTabs(indexPaths: [IndexPath]) {
        bookmarkTabs(withIndexPaths: indexPaths,
                     title: UserText.bookmarkSelectedTabs(withCount: selectedTabs.count),
                     message: UserText.alertBookmarkAllMessage,
                     pixel: .tabSwitcherLongPressBookmarkTabs,
                     dailyPixel: .tabSwitcherLongPressBookmarkTabsDaily)
    }

    func longPressMenuShareLinks(tabs: [Tab]) {
        PixelKit.fire(Pixel.Event.tabSwitcherLongPressShare)
        shareTabs(tabs)
    }

    func longPressMenuSelectTabs(indexPaths: [IndexPath]) {
        PixelKit.fire(Pixel.Event.tabSwitcherLongPressSelectTabs)

        if !isEditing {
            transitionToMultiSelect()
        }
        
        indexPaths.forEach { path in
            collectionView.selectItem(at: path, animated: true, scrollPosition: .centeredVertically)
            (collectionView.cellForItem(at: path) as? TabViewCell)?.refreshSelectionAppearance()
        }
        updateUIForSelectionMode()
        refreshTitleViews()
    }

    func longPressMenuCloseTabs(indexPaths: [IndexPath]) {
        PixelKit.fire(Pixel.Event.tabSwitcherLongPressCloseTab)

        if indexPaths.count == 1 {
            // No confirmation for a single tab
            self.activePageController.deleteTabsAtIndexPaths(indexPaths)
            return
        }
        
        let alert = UIAlertController(title: UserText.alertTitleCloseTabs(withCount: indexPaths.count),
                                      message: UserText.alertMessageCloseTabs(withCount: indexPaths.count),
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: UserText.actionCancel, style: .cancel))
        alert.addAction(title: UserText.closeTabs(withCount: indexPaths.count), style: .destructive) { [weak self] in
            guard let self else { return }
            self.activePageController.deleteTabsAtIndexPaths(indexPaths)
        }
        present(alert, animated: true, completion: nil)
    }

    func longPressMenuCloseOtherTabs(retainingIndexPaths indexPaths: [IndexPath]) {
        closeOtherTabs(retainingIndexPaths: indexPaths,
                       pixel: .tabSwitcherLongPressCloseOtherTabs,
                       dailyPixel: .tabSwitcherLongPressCloseOtherTabsDaily)
    }

}
