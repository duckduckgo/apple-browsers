//
//  TabSwitcherPageViewController.swift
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
import Common
import FoundationExtensions
import Core
import DDGSync
import WebKit
import Bookmarks
import Persistence
import os.log
import SwiftUI
import Combine
import DesignResourcesKit
import DesignResourcesKitIcons
import BrowserServicesKit
import PrivacyConfig
import AIChat
import UIComponents
import PixelKit

enum TabSwitcherGridLayoutGeometry {

    static let spacing: CGFloat = 14
    static let minimumColumnWidth: CGFloat = 150
    static let maximumColumnCount = 4

    static var sectionInset: UIEdgeInsets {
        UIEdgeInsets(top: spacing, left: spacing, bottom: spacing, right: spacing)
    }

    static func columnWidth(for availableWidth: CGFloat) -> CGFloat {
        let contentWidth = max(0, availableWidth - spacing)
        let columnCount = min(maximumColumnCount, max(1, Int(contentWidth / minimumColumnWidth)))
        return max(0, contentWidth / CGFloat(columnCount) - spacing)
    }

    static func previewWidth(for availableWidth: CGFloat) -> CGFloat {
        max(0, floor(columnWidth(for: availableWidth)) - TabViewGridCell.Constants.previewHorizontalInset)
    }

    static func maximumPreviewWidth(for availableSize: CGSize) -> CGFloat {
        max(previewWidth(for: availableSize.width), previewWidth(for: availableSize.height))
    }
}

protocol TabSwitcherPageDelegate: AnyObject {
    func page(_ page: TabSwitcherPageViewController, didSelectTabAt index: Int)
    func page(_ page: TabSwitcherPageViewController, didDeselectTab: Void)
    func page(_ page: TabSwitcherPageViewController, willDeleteTabs tabs: [Tab], allDeleted: Bool)
    func pageDidDeleteTabs(_ page: TabSwitcherPageViewController, allDeleted: Bool)
    func page(_ page: TabSwitcherPageViewController, didReorderTabs: Void)
    func page(_ page: TabSwitcherPageViewController, contextMenuForTabsAt indexPaths: [IndexPath]) -> UIMenu?
    func pageDidRequestDismiss(_ page: TabSwitcherPageViewController)
    func pageCellDidBeginSwipe(_ page: TabSwitcherPageViewController)
    func pageCellDidEndSwipe(_ page: TabSwitcherPageViewController)
    func pageCellDidBeginDrag(_ page: TabSwitcherPageViewController)
    func pageCellDidEndDrag(_ page: TabSwitcherPageViewController)

    var isEditing: Bool { get }
    var isProcessingUpdates: Bool { get set }
    var canDismissOnEmpty: Bool { get }
}

class TabSwitcherPageViewController: UIViewController {

    enum Constants {
        static let listCellMaxWidth: CGFloat = 664
        static let listCellHeight: CGFloat = 70
    }

    private(set) var collectionView: UICollectionView!
    let tabsModel: TabsModelManaging
    weak var pageDelegate: TabSwitcherPageDelegate?
    var onNewFireTab: (() -> Void)?
    var currentSelection: Int?


    private let browsingMode: BrowsingMode
    private weak var previewsSource: TabPreviewsSource?
    private let tabSwitcherSettings: TabSwitcherSettings
    private var isFireModeEnabled: Bool
    private let isFloatingTabSwitcherEnabled: Bool
    private var tabObserverCancellable: AnyCancellable?
    private var trackerCountViewModel: TabSwitcherTrackerCountViewModel?
    private var trackerCountCancellable: AnyCancellable?
    private var lastAppliedTrackerCountState: TabSwitcherTrackerCountViewModel.State?
    private var trackerInfoModel: InfoPanelView.Model?
    private var fireModeEmptyStateHostingController: UIHostingController<FireModeEmptyStateView>?
    private var fireModeEmptyStateTopConstraint: NSLayoutConstraint?
    private var floatingTopClearance = FireModeEmptyStateMetrics.estimatedFloatingTopClearance
    private(set) var isPreparedForDisplay = false
    private let duckAIGridContentProvider: DuckAIGridContentProviding?
    private let duckAIVoiceSessionTracker: DuckAIVoiceSessionTracking?
    private var voiceSessionChangesCancellable: AnyCancellable?
    private let pixelFiring: PixelFiring?
    /// Why the current reorder drag hasn't changed the order yet; `nil` once a drop moved the tab.
    private var unchangedReorderOutcome: TabSwitcherReorderPixel.Outcome?

    var canUpdateCollection = true

    var selectedIndexPaths: [IndexPath] {
        collectionView.indexPathsForSelectedItems ?? []
    }

    init(browsingMode: BrowsingMode,
         tabsModel: TabsModelManaging,
         previewsSource: TabPreviewsSource,
         tabSwitcherSettings: TabSwitcherSettings,
         trackerCountViewModel: TabSwitcherTrackerCountViewModel?,
         isFireModeEnabled: Bool,
         isFloatingTabSwitcherEnabled: Bool = false,
         duckAIGridContentProvider: DuckAIGridContentProviding?,
         duckAIVoiceSessionTracker: DuckAIVoiceSessionTracking?,
         pixelFiring: PixelFiring? = PixelKit.shared) {
        self.browsingMode = browsingMode
        self.tabsModel = tabsModel
        self.previewsSource = previewsSource
        self.tabSwitcherSettings = tabSwitcherSettings
        self.trackerCountViewModel = trackerCountViewModel
        self.isFireModeEnabled = isFireModeEnabled
        self.isFloatingTabSwitcherEnabled = isFloatingTabSwitcherEnabled
        self.currentSelection = tabsModel.currentIndex
        self.duckAIGridContentProvider = duckAIGridContentProvider
        self.duckAIVoiceSessionTracker = duckAIVoiceSessionTracker
        self.pixelFiring = pixelFiring
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Not implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        let layout = UICollectionViewFlowLayout()
        layout.minimumLineSpacing = TabSwitcherGridLayoutGeometry.spacing
        layout.minimumInteritemSpacing = TabSwitcherGridLayoutGeometry.spacing
        layout.sectionInset = TabSwitcherGridLayoutGeometry.sectionInset

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.accessibilityIdentifier = browsingMode == .fire ? "TabSwitcher.Collection.FireTabs" : "TabSwitcher.Collection.Tabs"
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.clipsToBounds = true
        collectionView.isMultipleTouchEnabled = true
        if #available(iOS 17.0, *) {
            collectionView.allowsKeyboardScrolling = false
        }
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.dragDelegate = self
        collectionView.dropDelegate = self
        collectionView.allowsSelection = true
        collectionView.allowsMultipleSelection = true
        collectionView.allowsMultipleSelectionDuringEditing = true
        if isFloatingTabSwitcherEnabled {
            collectionView.contentInsetAdjustmentBehavior = .never
        }

        collectionView.register(TabViewGridCell.self, forCellWithReuseIdentifier: TabViewGridCell.reuseIdentifier)
        collectionView.register(TabViewListCell.self, forCellWithReuseIdentifier: TabViewListCell.reuseIdentifier)
        collectionView.register(
            TabSwitcherTrackerInfoHeaderView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
            withReuseIdentifier: TabSwitcherTrackerInfoHeaderView.reuseIdentifier
        )

        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        let backgroundView = UIView(frame: collectionView.frame)
        backgroundView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleBackgroundTap(gesture:))))
        collectionView.backgroundView = backgroundView
        
        subscribeToTabChanges()
        subscribeToVoiceSessionChanges()
        bindTrackerCount()
        trackerCountViewModel?.refresh()
    }

    private var lastLayoutSize: CGSize = .zero

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let currentSize = view.bounds.size
        guard currentSize != lastLayoutSize, currentSize != .zero else { return }
        lastLayoutSize = currentSize
        collectionView.collectionViewLayout.invalidateLayout()
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        trackerCountViewModel?.refresh()
    }
    
    private func subscribeToTabChanges() {
        tabObserverCancellable = tabsModel.tabsPublisher
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.canUpdateCollection else { return }
                self.reloadData()
            }
    }

    private func setupFireModeEmptyState() {
        guard browsingMode == .fire, isFireModeEnabled, fireModeEmptyStateHostingController == nil else { return }
        let emptyStateView = FireModeEmptyStateView(type: .tabSwitcher(onNewFireTab: { [weak self] in
            PixelKit.fire(Pixel.Event.fireModeEmptyStateNewTab)
            self?.onNewFireTab?()
        }))
        let hostingController = UIHostingController(rootView: emptyStateView)
        hostingController.view.backgroundColor = .clear
        hostingController.view.translatesAutoresizingMaskIntoConstraints = false

        addChild(hostingController)
        view.addSubview(hostingController.view)
        hostingController.didMove(toParent: self)

        let topConstraint: NSLayoutConstraint
        if isFloatingTabSwitcherEnabled {
            // Pin to the page top (same coordinate space as the collection view) so clearance
            // matches the chrome inset: navbar bottom + 10pt. The empty state's own
            // `mainTopPadding` then adds 24pt above the pictogram.
            topConstraint = hostingController.view.topAnchor.constraint(
                equalTo: view.topAnchor,
                constant: floatingTopClearance)
            fireModeEmptyStateTopConstraint = topConstraint
        } else {
            topConstraint = hostingController.view.topAnchor.constraint(equalTo: view.topAnchor)
        }

        NSLayoutConstraint.activate([
            topConstraint,
            hostingController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hostingController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hostingController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        fireModeEmptyStateHostingController = hostingController
    }

    enum FireModeEmptyStateMetrics {
        /// Gap between the top navbar buttons and the empty-state container.
        static let spacingBelowNavbar: CGFloat = 10
        /// Fallback until the chrome reports a laid-out nav bar: estimated nav (50) + floating inset (8) + 10.
        static let estimatedFloatingTopClearance: CGFloat = 68
    }

    func applyFloatingTopClearance(_ topBarBottomOffset: CGFloat) {
        guard isFloatingTabSwitcherEnabled else { return }
        floatingTopClearance = topBarBottomOffset + FireModeEmptyStateMetrics.spacingBelowNavbar
        fireModeEmptyStateTopConstraint?.constant = floatingTopClearance
    }

    func prepareForDisplay() {
        loadViewIfNeeded()
        isPreparedForDisplay = true
        updateEmptyStateVisibility()
    }

    func updateEmptyStateVisibility() {
        guard browsingMode == .fire else { return }
        let shouldShowEmptyState = tabsModel.tabs.isEmpty
        if shouldShowEmptyState && isPreparedForDisplay {
            setupFireModeEmptyState()
        }
        fireModeEmptyStateHostingController?.view.isHidden = !shouldShowEmptyState
        collectionView.isHidden = shouldShowEmptyState
    }

    // MARK: - Tracker Count
    
    private func bindTrackerCount() {
        trackerCountCancellable = trackerCountViewModel?.$state
            .sink { [weak self] state in
                self?.applyTrackerCountState(state)
            }
    }

    private func applyTrackerCountState(_ state: TabSwitcherTrackerCountViewModel.State) {
        guard state != lastAppliedTrackerCountState else { return }
        lastAppliedTrackerCountState = state

        guard state.isVisible else {
            trackerInfoModel = nil
            updateTrackerInfoHeaderIfVisible()
            collectionView.collectionViewLayout.invalidateLayout()
            return
        }

        trackerInfoModel = .trackerInfoPanel(
            state: state,
            onTap: { },
            onDismiss: { [weak self] in
                self?.presentHideTrackerCountAlert()
            }
        )
        updateTrackerInfoHeaderIfVisible()
        collectionView.collectionViewLayout.invalidateLayout()
    }

    private func updateTrackerInfoHeaderIfVisible() {
        let indexPath = IndexPath(item: 0, section: 0)
        guard let header = collectionView.supplementaryView(
            forElementKind: UICollectionView.elementKindSectionHeader,
            at: indexPath
        ) as? TabSwitcherTrackerInfoHeaderView else {
            return
        }
        header.configure(in: self, model: trackerInfoModel)
    }

    private func presentHideTrackerCountAlert() {
        let alert = UIAlertController(title: UserText.tabSwitcherTrackerCountHideTitle,
                                      message: UserText.tabSwitcherTrackerCountHideMessage,
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: UserText.tabSwitcherTrackerCountKeepAction, style: .cancel))
        alert.addAction(UIAlertAction(title: UserText.tabSwitcherTrackerCountHideAction, style: .default) { [weak self] _ in
            PixelKit.fire(Pixel.Event.tabSwitcherTrackerCountHidden)
            self?.trackerCountViewModel?.hide()
        })
        present(alert, animated: true)
    }

    // MARK: - Public API
    
    var selectedTab: Tab? {
        return tabsModel.get(tabAt: currentSelection)
    }

    func reloadData() {
        collectionView.reloadData()
        updateEmptyStateVisibility()
    }

    func refreshCurrentTabIndicators() {
        guard currentSelection != nil else { return }
        for cell in collectionView.visibleCells {
            guard let tabCell = cell as? TabViewCell,
                  let tab = tabCell.tab else { continue }
            tabCell.isCurrent = isCurrent(tab: tab)
            tabCell.updateCurrentTabBorder()
        }
    }
    
    func scrollToInitialTab(at position: UICollectionView.ScrollPosition = .bottom) {
        guard let index = tabsModel.currentIndex,
              index < collectionView.numberOfItems(inSection: 0) else { return }
        collectionView.scrollToItem(at: IndexPath(row: index, section: 0), at: position, animated: false)
    }

    func enterEditingMode() {
        collectionView.reloadData()
    }

    func exitEditingMode(reloadData: Bool) {
        if reloadData {
            collectionView.reloadData()
        }
    }

    func selectAll() {
        for row in 0..<tabsModel.count {
            collectionView.selectItem(at: IndexPath(row: row, section: 0), animated: false, scrollPosition: [])
        }
    }

    func deselectAll() {
        collectionView.indexPathsForSelectedItems?.forEach {
            collectionView.deselectItem(at: $0, animated: false)
        }
    }

    func deleteTabsAtIndexPaths(_ indexPaths: [IndexPath]) {
        guard let pageDelegate else { return }
        let allTabsDeleted = tabsModel.count == indexPaths.count
        let tabsToClose = indexPaths.compactMap { tabsModel.get(tabAt: $0.row) }

        collectionView.performBatchUpdates {
            pageDelegate.isProcessingUpdates = true
            pageDelegate.page(self, willDeleteTabs: tabsToClose, allDeleted: allTabsDeleted)
            collectionView.deleteItems(at: indexPaths)
            currentSelection = tabsModel.currentIndex
            refreshCurrentTabIndicators()
        } completion: { _ in
            pageDelegate.isProcessingUpdates = false
            pageDelegate.pageDidDeleteTabs(self, allDeleted: allTabsDeleted)
        }
    }

    // MARK: - Private

    @objc private func handleBackgroundTap(gesture: UITapGestureRecognizer) {
        guard gesture.tappedInWhitespaceAtEndOfCollectionView(collectionView) else { return }
        pageDelegate?.pageDidRequestDismiss(self)
    }

    /// Resolves the rich-card grid item for `tab`, or `nil` for non-AI tabs and
    /// when no provider is wired in (release builds without an explicit injection).
    /// `nil` keeps the cell on the existing screenshot path.
    private func duckAIGridItem(for tab: Tab) -> DuckAIGridItem? {
        guard tab.isAITab else { return nil }
        let liveVoiceActive = duckAIVoiceSessionTracker?.isVoiceSessionActive(for: tab) ?? false
        return duckAIGridContentProvider?.gridItem(for: tab, liveVoiceActive: liveVoiceActive)
    }

    /// Applies the current tab state (preview/rich card) to `cell`.
    private func configure(_ cell: TabViewCell, with tab: Tab) {
        cell.update(withTab: tab,
                    isSelectionModeEnabled: pageDelegate?.isEditing ?? false,
                    preview: previewsSource?.preview(for: tab),
                    isFireModeEnabled: isFireModeEnabled,
                    duckAIGridItem: duckAIGridItem(for: tab),
                    showsTypeChip: duckAIGridContentProvider?.showsTypeChips ?? true,
                    thumbnailLoader: duckAIGridContentProvider)
    }

    /// Refreshes visible Duck.ai cells when a voice session starts/ends (end-timing lives in `DuckAIVoiceSessionTracker`).
    private func subscribeToVoiceSessionChanges() {
        voiceSessionChangesCancellable = duckAIVoiceSessionTracker?.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.refreshVisibleAITabCells() }
    }

    private func refreshVisibleAITabCells() {
        for indexPath in collectionView.indexPathsForVisibleItems {
            guard indexPath.row < tabsModel.count,
                  let tab = tabsModel.get(tabAt: indexPath.row),
                  tab.isAITab,
                  let cell = collectionView.cellForItem(at: indexPath) as? TabViewCell else { continue }
            configure(cell, with: tab)
        }
    }
}

// MARK: - UICollectionViewDataSource

extension TabSwitcherPageViewController: UICollectionViewDataSource {

    func numberOfSections(in collectionView: UICollectionView) -> Int {
        return 1
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        return tabsModel.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cellIdentifier = tabSwitcherSettings.isGridViewEnabled ? TabViewGridCell.reuseIdentifier : TabViewListCell.reuseIdentifier
        guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: cellIdentifier, for: indexPath) as? TabViewCell else {
            fatalError("Failed to dequeue cell \(cellIdentifier) as TabViewCell")
        }
        cell.delegate = self
        cell.isDeleting = false

        if indexPath.row < tabsModel.count,
           let tab = tabsModel.get(tabAt: indexPath.row) {
            tab.removeObserver(self)
            tab.addObserver(self)
            configure(cell, with: tab)
        }

        return cell
    }

    func collectionView(_ collectionView: UICollectionView,
                        viewForSupplementaryElementOfKind kind: String,
                        at indexPath: IndexPath) -> UICollectionReusableView {
        guard kind == UICollectionView.elementKindSectionHeader else {
            return UICollectionReusableView()
        }

        guard let header = collectionView.dequeueReusableSupplementaryView(
            ofKind: kind,
            withReuseIdentifier: TabSwitcherTrackerInfoHeaderView.reuseIdentifier,
            for: indexPath
        ) as? TabSwitcherTrackerInfoHeaderView else {
            return UICollectionReusableView()
        }

        header.configure(in: self, model: trackerInfoModel)
        return header
    }
}

// MARK: - UICollectionViewDelegate

extension TabSwitcherPageViewController: UICollectionViewDelegate {

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        // A cell kept off screen misses border refreshes, e.g. a keyboard selection followed by a drop.
        guard let cell = cell as? TabViewCell, let tab = cell.tab else { return }
        cell.isCurrent = isCurrent(tab: tab)
        cell.updateCurrentTabBorder()
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        if pageDelegate?.isEditing == true {
            PixelKit.fire(Pixel.Event.tabSwitcherTabSelected)
            (collectionView.cellForItem(at: indexPath) as? TabViewCell)?.refreshSelectionAppearance()
            pageDelegate?.page(self, didSelectTabAt: indexPath.row)
        } else {
            currentSelection = indexPath.row
            PixelKit.fire(Pixel.Event.tabSwitcherSwitchTabs, options: .parameters([
                PixelParameters.browsingMode: browsingMode.pixelParamValue
            ]))
            if let tab = tabsModel.get(tabAt: indexPath.row) {
                if tab.isAITab {
                    PixelKit.fire(Pixel.Event.tabManagerSwitchToAITab, frequency: .dailyAndCount)
                } else {
                    PixelKit.fire(Pixel.Event.tabManagerSwitchToWebTab, frequency: .dailyAndCount)
                }
            }
            pageDelegate?.pageDidRequestDismiss(self)
        }
    }

    func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath) {
        (collectionView.cellForItem(at: indexPath) as? TabViewCell)?.refreshSelectionAppearance()
        pageDelegate?.page(self, didDeselectTab: ())
        PixelKit.fire(Pixel.Event.tabSwitcherTabDeselected)
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        return true
    }

    func collectionView(_ collectionView: UICollectionView, canMoveItemAt indexPath: IndexPath) -> Bool {
        return !(pageDelegate?.isEditing ?? false)
    }

    func collectionView(_ collectionView: UICollectionView, targetIndexPathForMoveFromItemAt originalIndexPath: IndexPath,
                        toProposedIndexPath proposedIndexPath: IndexPath) -> IndexPath {
        return proposedIndexPath
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard !indexPaths.isEmpty else { return nil }

        let configuration = UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            let modeParam = [PixelParameters.browsingMode: self.browsingMode.pixelParamValue]
            PixelKit.fire(Pixel.Event.tabSwitcherLongPress, options: .parameters(modeParam))
            PixelKit.fire(Pixel.Event.tabSwitcherLongPressDaily, frequency: .legacyDailyNoSuffix, options: .parameters(modeParam))
            return self.pageDelegate?.page(self, contextMenuForTabsAt: indexPaths)
        }
        return configuration
    }
}

// MARK: - UICollectionViewDelegateFlowLayout

extension TabSwitcherPageViewController: UICollectionViewDelegateFlowLayout {

    private func calculateRowHeight(columnWidth: CGFloat) -> CGFloat {
        let contentAspectRatio = collectionView.bounds.width / collectionView.bounds.height
        let heightToFit = (columnWidth / contentAspectRatio) + TabViewCell.Constants.cellHeaderHeight
        let preferredMaxHeight = collectionView.bounds.height / TabSwitcherViewController.Constants.preferredMinNumberOfRows
        let preferredHeight = min(preferredMaxHeight, heightToFit)
        return min(TabSwitcherViewController.Constants.cellMaxHeight,
                   max(TabSwitcherViewController.Constants.cellMinHeight, preferredHeight))
    }

    func collectionView(_ collectionView: UICollectionView,
                        layout collectionViewLayout: UICollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> CGSize {
        if tabSwitcherSettings.isGridViewEnabled {
            let columnWidth = TabSwitcherGridLayoutGeometry.columnWidth(for: collectionView.bounds.width)
            let rowHeight = calculateRowHeight(columnWidth: columnWidth)
            return CGSize(width: floor(columnWidth), height: floor(rowHeight))
        } else {
            let layout = collectionView.collectionViewLayout as? UICollectionViewFlowLayout
            let spacing = layout?.sectionInset.left ?? 0.0
            let width = min(Constants.listCellMaxWidth, collectionView.bounds.size.width - 2 * spacing)
            return CGSize(width: width, height: Constants.listCellHeight)
        }
    }

    func collectionView(_ collectionView: UICollectionView,
                        layout collectionViewLayout: UICollectionViewLayout,
                        referenceSizeForHeaderInSection section: Int) -> CGSize {
        guard trackerInfoModel != nil else { return .zero }
        return CGSize(width: collectionView.bounds.width, height: TabSwitcherTrackerInfoHeaderView.estimatedHeight)
    }
}

// MARK: - TabViewCellDelegate

extension TabSwitcherPageViewController: TabViewCellDelegate {

    func deleteTab(tab: Tab) {
        guard let index = tabsModel.indexOf(tab: tab) else { return }
        deleteTabsAtIndexPaths([IndexPath(row: index, section: 0)])
    }

    func isCurrent(tab: Tab) -> Bool {
        return currentSelection == tabsModel.indexOf(tab: tab)
    }

    func tabViewCellDidBeginSwipe(_ cell: TabViewCell) {
        pageDelegate?.pageCellDidBeginSwipe(self)
    }

    func tabViewCellDidEndSwipe(_ cell: TabViewCell) {
        pageDelegate?.pageCellDidEndSwipe(self)
    }
}

// MARK: - TabObserver

extension TabSwitcherPageViewController: TabObserver {

    func didChange(tab: Tab) {
        guard let index = tabsModel.indexOf(tab: tab),
              let cell = collectionView.cellForItem(at: IndexPath(row: index, section: 0)) as? TabViewCell else {
            return
        }
        guard cell.tab?.uid == tab.uid else {
            PixelKit.fire(Pixel.Event.debugTabSwitcherDidChangeInvalidState, frequency: .legacyDailyNoSuffix)
            return
        }
        configure(cell, with: tab)
    }
}

// MARK: - UICollectionViewDragDelegate

extension TabSwitcherPageViewController: UICollectionViewDragDelegate {

    func collectionView(_ collectionView: UICollectionView, itemsForBeginning session: any UIDragSession, at indexPath: IndexPath) -> [UIDragItem] {
        guard pageDelegate?.isEditing != true, let tab = tabsModel.get(tabAt: indexPath.row) else { return [] }
        return [makeDragItem(for: tab)]
    }

    func collectionView(_ collectionView: UICollectionView, itemsForAddingTo session: any UIDragSession, at indexPath: IndexPath, point: CGPoint) -> [UIDragItem] {
        guard let tab = tabsModel.get(tabAt: indexPath.row) else { return [] }
        return [makeDragItem(for: tab)]
    }

    func collectionView(_ collectionView: UICollectionView, dragSessionWillBegin session: any UIDragSession) {
        unchangedReorderOutcome = .cancelled
        pageDelegate?.pageCellDidBeginDrag(self)
    }

    func collectionView(_ collectionView: UICollectionView, dragSessionDidEnd session: any UIDragSession) {
        if let outcome = unchangedReorderOutcome {
            pixelFiring?.fire(TabSwitcherReorderPixel.unchanged(outcome: outcome), frequency: .dailyAndCount)
        }
        unchangedReorderOutcome = nil
        pageDelegate?.pageCellDidEndDrag(self)
    }

    /// The tab rides along as `localObject`, so the drop moves the dragged tab even if the
    /// collection view's index paths have drifted from the model.
    private func makeDragItem(for tab: Tab) -> UIDragItem {
        let item = UIDragItem(itemProvider: NSItemProvider())
        item.localObject = tab
        return item
    }
}

// MARK: - UICollectionViewDropDelegate

extension TabSwitcherPageViewController: UICollectionViewDropDelegate {

    func collectionView(_ collectionView: UICollectionView, canHandle session: any UIDropSession) -> Bool {
        return true
    }

    func collectionView(_ collectionView: UICollectionView, dropSessionDidUpdate session: any UIDropSession, withDestinationIndexPath destinationIndexPath: IndexPath?) -> UICollectionViewDropProposal {
        // Only tabs dragged from this page can be reordered here; anything else would be dropped and ignored.
        guard collectionView.hasActiveDrag else { return .init(operation: .forbidden) }
        return .init(operation: .move, intent: .insertAtDestinationIndexPath)
    }

    func collectionView(_ collectionView: UICollectionView, performDropWith coordinator: any UICollectionViewDropCoordinator) {
        guard let item = coordinator.items.first,
              let tab = item.dragItem.localObject as? Tab,
              let sourceRow = tabsModel.indexOf(tab: tab),
              let destinationRow = reorderDestinationRow(proposedRow: coordinator.destinationIndexPath?.row,
                                                         sourceRow: sourceRow,
                                                         location: coordinator.session.location(in: collectionView))
        else {
            unchangedReorderOutcome = .failed
            return
        }

        let source = IndexPath(row: sourceRow, section: 0)
        let destination = IndexPath(row: destinationRow, section: 0)

        // The view can lag behind the model (updates are applied asynchronously); animating or reloading
        // rows that no longer match the model would show the wrong order or crash, so reload all instead.
        let isViewInSync = item.sourceIndexPath == source && collectionView.numberOfItems(inSection: 0) == tabsModel.count

        guard sourceRow != destinationRow else {
            unchangedReorderOutcome = .samePosition
            // The selection can go stale while the switcher is open (e.g. a popup closes); every drop refreshes it.
            currentSelection = tabsModel.currentIndex
            if isViewInSync {
                refreshCurrentTabIndicators()
            } else {
                reloadData()
            }
            coordinator.drop(item.dragItem, toItemAt: destination)
            return
        }

        let applyMove = {
            self.tabsModel.move(tab: tab, to: destinationRow)
            self.currentSelection = self.tabsModel.currentIndex
        }
        let finishMove = {
            if self.pageDelegate?.isEditing == true {
                self.reloadData()
                collectionView.selectItem(at: destination, animated: true, scrollPosition: [])
            } else if isViewInSync {
                // Updates the border in place; reloading the cell crossfades from a stale snapshot, which flashes the dragged tab.
                self.refreshCurrentTabIndicators()
            }
            self.pageDelegate?.page(self, didReorderTabs: ())
        }

        if isViewInSync {
            collectionView.performBatchUpdates {
                applyMove()
                // A move, not delete + insert: a deleted cell fades out in its old slot, over the tab that took it.
                collectionView.moveItem(at: source, to: destination)
            } completion: { _ in
                finishMove()
            }
        } else {
            applyMove()
            reloadData()
            finishMove()
        }

        unchangedReorderOutcome = tabsModel.indexOf(tab: tab) == destinationRow ? nil : .failed
        // Called right away rather than after the batch animation so UIKit animates the preview into
        // the new slot instead of back to where the drag started.
        coordinator.drop(item.dragItem, toItemAt: destination)
    }

    /// Row a dropped tab moves to. Past the last tab (e.g. the empty slot next to it) it goes to the end, and
    /// above the first tab (e.g. over the tracker count header) to the start: there UIKit proposes a row next
    /// to the edge tab, or none, and either used to leave the tab short of where it was dropped.
    private func reorderDestinationRow(proposedRow: Int?, sourceRow: Int, location: CGPoint) -> Int? {
        let tabCount = tabsModel.count
        guard tabCount > 0 else { return nil }
        let lastRow = tabCount - 1
        if let lastTabFrame = frameOfTab(at: lastRow) {
            let isRightToLeft = collectionView.effectiveUserInterfaceLayoutDirection == .rightToLeft
            let isPastInRow = isRightToLeft ? location.x < lastTabFrame.minX : location.x > lastTabFrame.maxX
            if location.y > lastTabFrame.maxY || (location.y >= lastTabFrame.minY && isPastInRow) {
                return lastRow
            }
        }
        if let firstTabFrame = frameOfTab(at: 0), location.y < firstTabFrame.minY {
            return 0
        }
        // Anywhere else without a proposed row the tab stays where it was.
        guard let proposedRow else { return sourceRow }
        return min(max(proposedRow, 0), lastRow)
    }

    private func frameOfTab(at row: Int) -> CGRect? {
        collectionView.layoutAttributesForItem(at: IndexPath(row: row, section: 0))?.frame
    }
}

// MARK: - UITapGestureRecognizer Helpers

private extension UITapGestureRecognizer {
    
    func tappedInWhitespaceAtEndOfCollectionView(_ collectionView: UICollectionView) -> Bool {
        guard collectionView.indexPathForItem(at: self.location(in: collectionView)) == nil else { return false }
        let location = self.location(in: collectionView)
           
        // Now check if the tap is in the whitespace area at the end
        let lastSection = collectionView.numberOfSections - 1
        let lastItemIndex = collectionView.numberOfItems(inSection: lastSection) - 1
        
        // Get the frame of the last item
        // If there are no items in the last section, the entire area is whitespace
       guard lastItemIndex >= 0 else { return true }
        
        let lastItemIndexPath = IndexPath(item: lastItemIndex, section: lastSection)
        let lastItemFrame = collectionView.layoutAttributesForItem(at: lastItemIndexPath)?.frame ?? .zero
        
        // Check if the tap is below the last item.
        // Add 10px buffer to ensure it's whitespace.
        if location.y > lastItemFrame.maxY + 15 // below the bottom of the last item is definitely the end
            || (location.x > lastItemFrame.maxX + 15 && location.y > lastItemFrame.minY) { // to the right of the last item is the end as long as it's also at least below the start of the frame
            // The tap is in the whitespace area at the end
        return true
    }
    
        return false
    }
}
