//
//  AIChatHistoryViewController.swift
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

import Combine
import SwiftUI
import UIKit
import DesignResourcesKit
import DesignResourcesKitIcons

/// The sidebar-only actions that live outside the chats list.
@MainActor
protocol AIChatHistorySidebarDelegate: AnyObject {
    var chatHistorySidebarIsSyncEnabled: Bool { get }
    func chatHistorySidebarDidRequestClose()
    func chatHistorySidebarDidRequestSyncSettings()
    func chatHistorySidebarDidRequestDuckAISettings()
    func chatHistorySidebarDidRequestUpgrade()
    /// Reports the New menu's Chat; the list then starts the chat as its New Chat button always has.
    func chatHistorySidebarDidChooseNewChat()
    func chatHistorySidebarDidRequestNewImage()
    func chatHistorySidebarDidRequestNewVoiceChat()
}

final class AIChatHistoryViewController: UIViewController {

    /// iPhone shows the list as a sheet; the iPad Duck.ai tab shows it as a column beside the chat.
    enum Presentation {
        case sheet
        case sidebar
    }

    private let viewModel: AIChatHistoryViewModel
    private let fireButtonAnimator: FireButtonAnimator
    private let presentation: Presentation
    private var cancellables: Set<AnyCancellable> = []

    weak var sidebarDelegate: AIChatHistorySidebarDelegate?
    private var hasRevealedOpenChat = false

    /// The chat open beside the sidebar, marked in the list.
    var currentChatId: String? {
        didSet {
            guard currentChatId != oldValue, isViewLoaded, !isApplyingLocalUpdate else { return }
            tableView.reloadData()
        }
    }

    /// Free Duck.ai users get an Upgrade button beside fire in the sidebar's toolbar.
    var showsUpgradeButton = false {
        didSet {
            guard showsUpgradeButton != oldValue, isViewLoaded, isSidebar else { return }
            configureToolbar()
        }
    }

    private var isSidebar: Bool { presentation == .sidebar }
    /// The sidebar and the prototype keep the search field in the list; the redesigned sheet reveals it on demand.
    private var keepsSearchShowing: Bool { isSidebar || DuckAIPlacesPrototype.isOn }

    private var isRedesignEnabled: Bool { isSidebar || viewModel.isRedesignEnabled }

    /// Set while a swipe-driven animation is in flight to suppress reactive reloads that
    /// would otherwise cancel the slide.
    private var isApplyingLocalUpdate = false
    /// Chats whose single-chat burn is in flight; a repeat Fire or Delete on the same row is ignored until it ends.
    private var pendingDeleteChatIds = Set<String>()

    private var isEditingChats = false
    private weak var fireBarButtonItem: UIBarButtonItem?
    private weak var deleteSelectionItem: UIBarButtonItem?
    private weak var downloadSelectionItem: UIBarButtonItem?

    /// Fire ("Delete All") is offered only over the full list: disabled in edit mode and while a
    /// search filter is active, since the action clears every chat, not just the visible matches.
    private var isFireAllEnabled: Bool {
        !isEditingChats && viewModel.effectiveQuery.isEmpty
    }

    private lazy var tableView: UITableView = {
        let table = UITableView(frame: .zero, style: isSidebar ? .grouped : .insetGrouped)
        table.dataSource = self
        table.delegate = self
        table.register(AIChatHistoryCell.self, forCellReuseIdentifier: AIChatHistoryCell.reuseIdentifier)
        table.register(AIChatHistoryNoResultsCell.self, forCellReuseIdentifier: AIChatHistoryNoResultsCell.reuseIdentifier)
        table.translatesAutoresizingMaskIntoConstraints = false
        table.sectionHeaderTopPadding = 0
        // Both are needed to keep the `.insetGrouped` rounded bottom corner of the last
        // row stable across trailing swipe-action animations — match Bookmarks' storyboard.
        table.clipsToBounds = true
        table.sectionFooterHeight = 18
        // Dismiss the keyboard when the list is dragged, matching system search screens.
        table.keyboardDismissMode = .onDrag
        return table
    }()

    private lazy var searchBar: UISearchBar = {
        let bar = UISearchBar()
        bar.searchBarStyle = .minimal
        bar.placeholder = UserText.aiChatHistorySearchBarPlaceholder
        bar.sizeToFit()
        return bar
    }()

    private lazy var emptyStateHost: UIHostingController<AIChatHistoryEmptyStateView> = {
        let host = UIHostingController(rootView: AIChatHistoryEmptyStateView(viewModel: viewModel, showsOpenButton: !isRedesignEnabled))
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear
        return host
    }()

    private var isShowingEmptyState: Bool { emptyStateHost.parent != nil }

    /// `!loadFailed` so a storage failure (which also clears the lists) routes through the
    /// load-error alert instead of being misread as a no-matches search.
    private var isShowingNoSearchResults: Bool {
        viewModel.isEmpty && !viewModel.effectiveQuery.isEmpty && !viewModel.loadFailed
    }

    init(viewModel: AIChatHistoryViewModel, fireButtonAnimator: FireButtonAnimator, presentation: Presentation = .sheet) {
        self.viewModel = viewModel
        self.fireButtonAnimator = fireButtonAnimator
        self.presentation = presentation
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported.")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        let backgroundColor = UIColor(designSystemColor: isSidebar ? .surface : .background)
        view.backgroundColor = backgroundColor
        navigationController?.view.backgroundColor = backgroundColor
        tableView.backgroundColor = backgroundColor

        title = UserText.actionChats
        configureNavigationButtons()

        setupViews()
        configureToolbar()
        decorateBarsIfNeeded()
        bindViewModel()
        bindChatActivityIfNeeded()

        // The sidebar is built once and stays in the tab, so a load is not an opening there.
        if !isSidebar {
            viewModel.screenDidLoad()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setToolbarHidden(false, animated: animated)
    }

    /// Reported as the sheet starts closing, so what's underneath can move with it; a swipe counts once it's committed.
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        guard navigationController?.isBeingDismissed == true else { return }
        guard let transition = transitionCoordinator, transition.isInteractive else {
            viewModel.screenWillClose()
            return
        }
        transition.notifyWhenInteractionChanges { [weak self] context in
            guard !context.isCancelled else { return }
            self?.viewModel.screenWillClose()
        }
    }

    private func setupViews() {
        view.addSubview(tableView)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        searchBar.delegate = self
        if isRedesignEnabled {
            tableView.allowsMultipleSelectionDuringEditing = true
            tableView.tintColor = UIColor(designSystemColor: .accentPrimary)
        }
        if isSidebar {
            tableView.separatorStyle = .none
            tableView.sectionFooterHeight = 0
        }
        if !isRedesignEnabled || keepsSearchShowing {
            installSearchHeader()
        }
    }

    private func installSearchHeader() {
        guard tableView.tableHeaderView == nil else { return }
        let headerHeight = searchBar.intrinsicContentSize.height
        let headerView = UIView(frame: CGRect(x: 0, y: 0, width: view.bounds.width, height: headerHeight))
        searchBar.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(searchBar)
        // The table imposes a transient width==0 on the header before it gets its real
        // width; let trailing yield during that pass instead of logging a conflict.
        let searchBarTrailing = searchBar.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -12)
        searchBarTrailing.priority = .required - 1
        NSLayoutConstraint.activate([
            searchBar.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 12),
            searchBarTrailing,
            searchBar.topAnchor.constraint(equalTo: headerView.topAnchor),
            searchBar.bottomAnchor.constraint(equalTo: headerView.bottomAnchor)
        ])
        tableView.tableHeaderView = headerView
    }

    private func removeSearchHeader() {
        tableView.tableHeaderView = nil
    }

    private lazy var closeBarButtonItem: UIBarButtonItem = {
        let item = UIBarButtonItem(
            image: DesignSystemImages.Glyphs.Size24.close,
            style: .plain,
            target: self,
            action: #selector(doneButtonTapped)
        )
        item.accessibilityLabel = isSidebar ? UserText.aiChatHistorySidebarHideAccessibilityLabel : UserText.keyCommandClose
        return item
    }()

    /// Left: X closes the sheet. Right: Edit toggles edit mode (showing Done while editing).
    private func configureLegacyNavigationButtons() {
        navigationItem.leftBarButtonItem = closeBarButtonItem
        let edit = UIBarButtonItem(
            title: isEditingChats ? UserText.navigationTitleDone : UserText.actionGenericEdit,
            style: isEditingChats ? .done : .plain,
            target: self,
            action: #selector(editButtonTapped)
        )
        if #available(iOS 26, *) {
            edit.style = .plain
        }
        navigationItem.rightBarButtonItem = edit
    }

    /// NavBar: close + search + overflow menu normally; a Done check while selecting.
    /// With no chats there's nothing to select or search, so the sheet offers settings instead.
    private func configureNavigationButtons() {
        guard isRedesignEnabled else {
            configureLegacyNavigationButtons()
            return
        }
        if isEditingChats {
            navigationItem.leftBarButtonItem = nil
            navigationItem.rightBarButtonItems = [makeSelectionDoneItem()]
        } else if isSidebar {
            navigationItem.leftBarButtonItem = closeBarButtonItem
            // With no chats there's nothing to select or search, so the sidebar shows only the close button.
            navigationItem.rightBarButtonItems = isShowingEmptyState ? [] : [makeOverflowMenuItem()]
        } else if isShowingEmptyState {
            navigationItem.leftBarButtonItem = closeBarButtonItem
            navigationItem.rightBarButtonItems = [makeSettingsBarButtonItem()]
        } else {
            navigationItem.leftBarButtonItem = closeBarButtonItem
            // With search already in the list, the header's second button opens Duck.ai settings instead.
            let secondItem = keepsSearchShowing ? makeSettingsBarButtonItem() : makeSearchBarButtonItem()
            if #available(iOS 26, *) {
                navigationItem.rightBarButtonItems = [makeOverflowMenuItem(), .fixedSpace(), secondItem]
            } else {
                navigationItem.rightBarButtonItems = [makeOverflowMenuItem(), secondItem]
            }
        }
    }

    private func makeSearchBarButtonItem() -> UIBarButtonItem {
        let item = UIBarButtonItem(
            image: DesignSystemImages.Glyphs.Size24.findSearchSmall,
            style: .plain,
            target: self,
            action: #selector(searchButtonTapped)
        )
        item.accessibilityLabel = UserText.aiChatHistorySearchAccessibilityLabel
        return item
    }

    private func makeSettingsBarButtonItem() -> UIBarButtonItem {
        let item = UIBarButtonItem(
            image: DesignSystemImages.Glyphs.Size24.aiChatSettings,
            style: .plain,
            target: self,
            action: #selector(settingsButtonTapped)
        )
        item.accessibilityLabel = UserText.actionAIChatSettings
        return item
    }

    private func makeSelectionDoneItem() -> UIBarButtonItem {
        let item = UIBarButtonItem(
            image: DesignSystemImages.Glyphs.Size24.check.withRenderingMode(.alwaysTemplate),
            style: .done,
            target: self,
            action: #selector(selectionDoneTapped)
        )
        if #available(iOS 26, *) {
            item.style = .prominent
        }
        item.tintColor = UIColor(designSystemColor: .accentPrimary)
        item.accessibilityLabel = UserText.navigationTitleDone
        return item
    }

    private func makeOverflowMenuItem() -> UIBarButtonItem {
        let chatProtection = UIAction(
            title: UserText.aiChatHistoryMenuChatProtection,
            image: DesignSystemImages.Glyphs.Size16.shieldCheck
        ) { [weak self] _ in
            self?.viewModel.openChatProtection()
        }
        // Deferred so Select Chats' disabled state re-evaluates each time the menu opens.
        let content = UIDeferredMenuElement.uncached { [weak self] completion in
            guard let self else { completion([chatProtection]); return }
            let selectChats = UIAction(
                title: UserText.aiChatHistoryMenuSelectChats,
                image: DesignSystemImages.Glyphs.Size16.checkCircle,
                attributes: self.viewModel.isFilterApplied ? .disabled : []
            ) { [weak self] _ in
                self?.enterSelectionMode()
            }
            guard self.isSidebar else {
                completion([selectChats, chatProtection])
                return
            }
            completion([
                UIMenu(options: .displayInline, children: [selectChats]),
                UIMenu(options: .displayInline, children: [chatProtection] + self.makeSidebarMenuActions())
            ])
        }
        let item = UIBarButtonItem(
            image: DesignSystemImages.Glyphs.Size24.menuDotsHorizontal,
            menu: UIMenu(children: [content])
        )
        item.accessibilityLabel = UserText.aiChatHistoryMenuAccessibilityLabel
        return item
    }

    private func makeSidebarMenuActions() -> [UIMenuElement] {
        let isSyncEnabled = sidebarDelegate?.chatHistorySidebarIsSyncEnabled ?? false
        let sync = UIAction(
            title: UserText.settingsSync,
            subtitle: isSyncEnabled ? UserText.settingsOn : UserText.settingsOff,
            image: DesignSystemImages.Glyphs.Size16.sync
        ) { [weak self] _ in
            self?.sidebarDelegate?.chatHistorySidebarDidRequestSyncSettings()
        }
        let settings = UIAction(
            title: UserText.actionAIChatSettings,
            image: DesignSystemImages.Glyphs.Size16.settings
        ) { [weak self] _ in
            self?.sidebarDelegate?.chatHistorySidebarDidRequestDuckAISettings()
        }
        return [sync, settings]
    }

    /// Pre-iOS 26 sheets default bar button items to the system accent (blue). Match Bookmarks
    /// by applying theme tints; iOS 26 liquid-glass toolbar styling is left to the system.
    private func decorateBarsIfNeeded() {
        if #available(iOS 26, *) { return }
        decorateNavigationBar()
        decorateToolbar()
    }

    private func configureLegacyToolbar() {
        let fire = UIBarButtonItem(
            image: DesignSystemImages.Glyphs.Size24.fire,
            style: .plain,
            target: self,
            action: #selector(fireButtonTapped)
        )
        fire.isEnabled = isFireAllEnabled
        let compose = UIBarButtonItem(
            image: DesignSystemImages.Glyphs.Size24.compose,
            style: .plain,
            target: self,
            action: #selector(composeButtonTapped)
        )
        compose.isEnabled = !isEditingChats
        let spacer = UIBarButtonItem(systemItem: .flexibleSpace)
        toolbarItems = [fire, spacer, compose]
    }

    /// Redesign: filled fire + "New Chat" pill normally; Delete pill + download while selecting.
    private func configureToolbar() {
        guard isRedesignEnabled else {
            configureLegacyToolbar()
            return
        }
        let spacer = UIBarButtonItem(systemItem: .flexibleSpace)
        if isEditingChats {
            let delete = makeToolbarItem(
                title: UserText.actionDelete,
                image: DesignSystemImages.Glyphs.Size24.fireSolid,
                action: #selector(deleteSelectedTapped)
            )
            let download = UIBarButtonItem(
                image: DesignSystemImages.Glyphs.Size24.downloads,
                style: .plain,
                target: self,
                action: #selector(downloadSelectedTapped)
            )
            download.accessibilityLabel = UserText.aiChatHistoryDownloadSwipeAccessibilityLabel
            deleteSelectionItem = delete
            downloadSelectionItem = download
            toolbarItems = [delete, spacer, download]
            updateSelectionActionButtons()
        } else {
            let fire = UIBarButtonItem(
                image: DesignSystemImages.Glyphs.Size24.fireSolid,
                style: .plain,
                target: self,
                action: #selector(fireButtonTapped)
            )
            fire.isEnabled = isFireAllEnabled
            fire.accessibilityLabel = UserText.aiChatHistoryFireAllAccessibilityLabel
            let newChat = isSidebar ? makeSidebarNewItem() : makeToolbarItem(
                title: UserText.actionNewAIChat,
                image: DesignSystemImages.Glyphs.Size24.compose,
                action: #selector(composeButtonTapped)
            )
            // New Chat stays when there are no chats; fire has nothing to delete.
            let leadingItems = (isShowingEmptyState ? [] : [fire]) + (isSidebar && showsUpgradeButton ? [makeUpgradeItem()] : [])
            toolbarItems = leadingItems + [spacer, newChat]
        }
    }

    private func makeSidebarNewItem() -> UIBarButtonItem {
        let item = makeToolbarItem(title: UserText.aiChatHistorySidebarNewTitle, image: DesignSystemImages.Glyphs.Size24.compose)
        guard let button = item.customView as? UIButton else { return item }
        Self.attachSidebarNewMenu(Self.makeSidebarNewMenu(
            onImage: { [weak self] in self?.sidebarDelegate?.chatHistorySidebarDidRequestNewImage() },
            onVoiceChat: { [weak self] in self?.sidebarDelegate?.chatHistorySidebarDidRequestNewVoiceChat() },
            onChat: { [weak self] in
                self?.sidebarDelegate?.chatHistorySidebarDidChooseNewChat()
                self?.composeButtonTapped()
            }), to: button)
        return item
    }

    private func makeUpgradeItem() -> UIBarButtonItem {
        let item = UIBarButtonItem(image: DesignSystemImages.Glyphs.Size24.arrowCircleUp,
                                   style: .plain,
                                   target: self,
                                   action: #selector(upgradeButtonTapped))
        item.accessibilityLabel = UserText.aiChatHeaderUpgrade
        return item
    }

    /// The sidebar's "New" menu, shared by its toolbar button and the floating button shown while it's closed.
    static func makeSidebarNewMenu(onImage: @escaping () -> Void,
                                   onVoiceChat: @escaping () -> Void,
                                   onChat: @escaping () -> Void) -> UIMenu {
        let image = UIAction(title: UserText.aiChatHeaderNewTabImageTitle, image: DesignSystemImages.Glyphs.Size24.image) { _ in onImage() }
        let voiceChat = UIAction(title: UserText.aiChatHeaderNewTabVoiceChatTitle, image: DesignSystemImages.Glyphs.Size24.voice) { _ in onVoiceChat() }
        let chat = UIAction(title: UserText.aiChatHeaderNewTabChatTitle, image: DesignSystemImages.Glyphs.Size24.compose) { _ in onChat() }
        return UIMenu(children: [
            UIMenu(options: .displayInline, children: [image, voiceChat]),
            UIMenu(options: .displayInline, children: [chat]),
        ])
    }

    /// Opens the "New" menu on tap. The buttons sit at the bottom, where the automatic order would put Chat on top.
    static func attachSidebarNewMenu(_ menu: UIMenu, to button: UIButton) {
        button.menu = menu
        button.showsMenuAsPrimaryAction = true
        if #available(iOS 16, *) {
            button.preferredMenuElementOrder = .fixed
        }
    }

    /// Icon+title toolbar button via a custom view (a standard bar item drops the title on iOS 26).
    private func makeToolbarItem(title: String, image: UIImage, action: Selector? = nil) -> UIBarButtonItem {
        var config = UIButton.Configuration.plain()
        config.image = image
        config.title = title
        config.imagePadding = 6
        let button = UIButton(configuration: config)
        button.tintColor = UIColor(designSystemColor: .icons)
        if let action {
            button.addTarget(self, action: action, for: .touchUpInside)
        }
        return UIBarButtonItem(customView: button)
    }

    private func updateSelectionActionButtons() {
        let hasSelection = !(tableView.indexPathsForSelectedRows ?? []).isEmpty
        // Delete stays tappable: "Delete All" with no selection, "Delete" once chats are picked.
        if let deleteButton = deleteSelectionItem?.customView as? UIButton {
            deleteButton.isEnabled = true
            deleteButton.configuration?.title = hasSelection ? UserText.actionDelete : UserText.aiChatHistoryDeleteAll
        }
        downloadSelectionItem?.isEnabled = hasSelection
    }

    private func bindViewModel() {
        Publishers.CombineLatest3(viewModel.$pinned, viewModel.$recent, viewModel.$hasLoaded)
            .removeDuplicates { lhs, rhs in lhs.0 == rhs.0 && lhs.1 == rhs.1 && lhs.2 == rhs.2 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _ in
                guard let self, !self.isApplyingLocalUpdate else { return }
                self.refreshContent()
            }
            .store(in: &cancellables)

        // `removeDuplicates` keeps the alert to a single presentation per failure transition.
        viewModel.$loadFailed
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] failed in
                guard failed else { return }
                self?.presentLoadErrorAlert()
            }
            .store(in: &cancellables)

        // Toggle the fire button only when the search transitions empty↔active, not per keystroke.
        viewModel.$effectiveQuery
            .map(\.isEmpty)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.configureToolbar()
            }
            .store(in: &cancellables)
    }

    private func presentLoadErrorAlert() {
        let alert = UIAlertController(
            title: UserText.aiChatHistoryLoadErrorTitle,
            message: UserText.aiChatHistoryLoadErrorMessage,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: UserText.actionOK, style: .default))
        present(alert, animated: true)
    }

    private func refreshContent() {
        guard viewModel.hasLoaded else {
            tableView.isHidden = true
            navigationController?.setToolbarHidden(true, animated: false)
            return
        }
        // Hero empty state only when there are no chats AND no search active. A no-matches
        // search keeps the table (and its search-bar header) visible so the user can clear.
        if viewModel.isEmpty && viewModel.effectiveQuery.isEmpty {
            showEmptyState()
        } else {
            showList()
        }
    }

    private func showEmptyState() {
        guard emptyStateHost.parent == nil else { return }
        tableView.isHidden = true
        navigationController?.setToolbarHidden(!isRedesignEnabled, animated: false)

        addChild(emptyStateHost)
        view.addSubview(emptyStateHost.view)
        NSLayoutConstraint.activate([
            emptyStateHost.view.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            emptyStateHost.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            emptyStateHost.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            emptyStateHost.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        emptyStateHost.didMove(toParent: self)
        if isRedesignEnabled {
            if keepsSearchShowing {
                removeSearchHeader()
            }
            configureNavigationButtons()
            configureToolbar()
        }
    }

    private func showList() {
        if emptyStateHost.parent != nil {
            emptyStateHost.willMove(toParent: nil)
            emptyStateHost.view.removeFromSuperview()
            emptyStateHost.removeFromParent()
            if isRedesignEnabled {
                if keepsSearchShowing {
                    installSearchHeader()
                }
                configureNavigationButtons()
                configureToolbar()
            }
        }
        tableView.isHidden = false
        navigationController?.setToolbarHidden(false, animated: false)
        tableView.reloadData()
        revealOpenChatOnce()
    }

    /// Prototype: the list opens with the chat the user came from in view.
    private func revealOpenChatOnce() {
        guard DuckAIPlacesPrototype.isOn, !isSidebar, !hasRevealedOpenChat,
              let chatId = currentChatId, let indexPath = indexPath(forChatId: chatId) else { return }
        hasRevealedOpenChat = true
        tableView.layoutIfNeeded()
        tableView.scrollToRow(at: indexPath, at: .middle, animated: false)
    }

    @objc private func doneButtonTapped() {
        guard !isSidebar else {
            sidebarDelegate?.chatHistorySidebarDidRequestClose()
            return
        }
        dismiss(animated: true)
    }

    @objc private func composeButtonTapped() {
        if isShowingEmptyState {
            viewModel.emptyStateNewChatTapped()
        } else {
            viewModel.newChatTapped()
        }
    }

    @objc private func upgradeButtonTapped() {
        sidebarDelegate?.chatHistorySidebarDidRequestUpgrade()
    }

    @objc private func settingsButtonTapped() {
        viewModel.openDuckAISettings()
    }

    @objc private func searchButtonTapped() {
        if tableView.tableHeaderView != nil {
            hideSearchBarIfNeeded()
        } else {
            installSearchHeader()
            searchBar.becomeFirstResponder()
        }
    }

    @objc private func fireButtonTapped(_ sender: UIBarButtonItem) {
        presentDeleteAllChatsConfirmation(from: sender)
    }

    private func presentDeleteAllChatsConfirmation(from sender: AnyObject) {
        guard viewModel.totalChatCount > 0 else { return }
        viewModel.fireAllTapped()
        presentDeleteChatsConfirmation(count: viewModel.totalChatCount, attachPopoverTo: sender) { [viewModel] in
            await viewModel.burnAllChats()
        }
    }

    private func presentDeleteChatsConfirmation(count: Int, attachPopoverTo source: AnyObject, onDelete: @escaping () async -> Void) {
        guard count > 0 else { return }
        let presenter = FireConfirmationPresenter()
        presenter.presentFireConfirmation(
            on: self,
            attachPopoverTo: source,
            tabViewModel: nil,
            pixelSource: .browsing,
            fireContext: .deleteChats(count: count, onDelete: { [weak self] in
                guard let self else { return }
                fireButtonAnimator.animate(dismissing: presentedViewController,
                                           onAnimationStart: onDelete,
                                           onTransitionCompleted: {},
                                           completion: {})
            }),
            browsingMode: .normal,
            onConfirm: { _ in },
            onCancel: {},
            onOpenSettings: { [weak self] in
                self?.viewModel.openDataClearingSettings()
            }
        )
    }

    @objc private func editButtonTapped() {
        if isEditingChats {
            tableView.setEditing(false, animated: true)
            isEditingChats = false
        } else {
            tableView.isEditing = false
            tableView.setEditing(true, animated: true)
            isEditingChats = true
            viewModel.editModeEntered()
        }
        configureToolbar()
        configureNavigationButtons()
    }

    // MARK: - Redesign: multi-select

    private func enterSelectionMode(preselecting chatId: String? = nil) {
        guard !isEditingChats else { return }
        // Select is disabled while filtering, so this only dismisses an empty search bar.
        hideSearchBarIfNeeded()
        isEditingChats = true
        viewModel.editModeEntered()
        // Configure the bars before the edit animation so the Done tint is set up front.
        configureNavigationButtons()
        configureToolbar()
        tableView.setEditing(true, animated: true)
        if let chatId, let indexPath = indexPath(forChatId: chatId) {
            tableView.selectRow(at: indexPath, animated: false, scrollPosition: .none)
            updateSelectionActionButtons()
        }
    }

    private func indexPath(forChatId chatId: String) -> IndexPath? {
        for section in 0..<viewModel.numberOfSections {
            for row in 0..<viewModel.numberOfRows(in: section)
            where viewModel.chatId(forRowAt: IndexPath(row: row, section: section)) == chatId {
                return IndexPath(row: row, section: section)
            }
        }
        return nil
    }

    private func hideSearchBarIfNeeded() {
        guard tableView.tableHeaderView != nil else { return }
        guard !keepsSearchShowing else {
            clearSearch()
            return
        }
        searchBar.text = nil
        searchBar.setShowsCancelButton(false, animated: false)
        searchBar.resignFirstResponder()
        viewModel.updateQuery("")
        removeSearchHeader()
    }

    private func exitSelectionMode() {
        guard isEditingChats else { return }
        isEditingChats = false
        tableView.setEditing(false, animated: true)
        configureNavigationButtons()
        configureToolbar()
    }

    @objc private func selectionDoneTapped() {
        exitSelectionMode()
    }

    @objc private func deleteSelectedTapped() {
        let selectedChatIds = (tableView.indexPathsForSelectedRows ?? [])
            .compactMap { viewModel.chatId(forRowAt: $0) }
        let source: AnyObject = deleteSelectionItem?.customView ?? view
        let count = selectedChatIds.isEmpty ? viewModel.totalChatCount : selectedChatIds.count
        presentDeleteChatsConfirmation(count: count, attachPopoverTo: source) { [weak self, viewModel] in
            self?.exitSelectionMode()
            if selectedChatIds.isEmpty {
                await viewModel.burnAllChats()
            } else {
                await viewModel.burnSelectedChats(chatIds: selectedChatIds)
            }
        }
    }

    @objc private func downloadSelectedTapped() {
        let selectedChatIds = (tableView.indexPathsForSelectedRows ?? [])
            .compactMap { viewModel.chatId(forRowAt: $0) }
        guard !selectedChatIds.isEmpty else { return }
        viewModel.downloadSelectedChats(chatIds: selectedChatIds)
        exitSelectionMode()
    }

}

// MARK: - UITableViewDataSource

extension AIChatHistoryViewController: UITableViewDataSource {

    func numberOfSections(in tableView: UITableView) -> Int {
        isShowingNoSearchResults ? 1 : viewModel.numberOfSections
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        isShowingNoSearchResults ? 1 : viewModel.numberOfRows(in: section)
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        if isShowingNoSearchResults { return nil }
        guard let title = viewModel.title(forSection: section) else { return nil }
        let label = UILabel()
        label.text = title
        label.font = .systemFont(ofSize: 17, weight: .semibold)
        label.textColor = UIColor(designSystemColor: .textSecondary)
        label.translatesAutoresizingMaskIntoConstraints = false

        let container = UIView()
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            label.topAnchor.constraint(equalTo: container.topAnchor, constant: 24),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -6)
        ])
        return container
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        if isShowingNoSearchResults { return .leastNormalMagnitude }
        return viewModel.title(forSection: section) == nil ? .leastNormalMagnitude : UITableView.automaticDimension
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if isShowingNoSearchResults {
            return tableView.dequeueReusableCell(withIdentifier: AIChatHistoryNoResultsCell.reuseIdentifier, for: indexPath)
        }
        let cell = tableView.dequeueReusableCell(withIdentifier: AIChatHistoryCell.reuseIdentifier, for: indexPath)
        guard let chatCell = cell as? AIChatHistoryCell else { return cell }
        chatCell.titleLabel.text = viewModel.title(forRowAt: indexPath)
        chatCell.setIcon(viewModel.icon(forRowAt: indexPath))
        let chatId = viewModel.chatId(forRowAt: indexPath)
        chatCell.onFireTapped = { [weak self] fireButton in
            guard let self, let chatId, !self.isEditingChats else { return }
            self.confirmDelete(chatId: chatId, from: fireButton)
        }
        if isSidebar {
            chatCell.applySidebarAppearance(isCurrentChat: chatId != nil && chatId == currentChatId)
        } else if DuckAIPlacesPrototype.isOn {
            chatCell.setChatStatus(chatStatus(for: chatId))
        }
        return chatCell
    }
}

// MARK: - UITableViewDelegate

extension AIChatHistoryViewController: UITableViewDelegate {

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        // In multi-select a tap toggles the row's checkbox instead of opening the chat. Only the
        // redesign selects during editing (legacy leaves selection-during-editing off), so this
        // guard is effectively redesign-only.
        if tableView.isEditing {
            updateSelectionActionButtons()
            return
        }
        tableView.deselectRow(at: indexPath, animated: true)
        guard let chatId = viewModel.chatId(forRowAt: indexPath) else { return }
        DuckAIChatActivity.shared.markSeen(chatId)
        viewModel.openChat(chatId: chatId)
    }

    func tableView(_ tableView: UITableView, didDeselectRowAt indexPath: IndexPath) {
        if tableView.isEditing {
            updateSelectionActionButtons()
        }
    }

    func tableView(_ tableView: UITableView, leadingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard let chatId = viewModel.chatId(forRowAt: indexPath) else { return nil }
        let wasPinned = viewModel.isPinned(chatId: chatId)

        let action = UIContextualAction(style: .normal, title: nil) { [weak self] _, _, completion in
            self?.performPinToggle(chatId: chatId)
            completion(true)
        }
        action.image = wasPinned ? DesignSystemImages.Glyphs.Size24.unpin : DesignSystemImages.Glyphs.Size24.pin
        action.accessibilityLabel = wasPinned
            ? UserText.aiChatHistoryUnpinSwipeAccessibilityLabel
            : UserText.aiChatHistoryPinSwipeAccessibilityLabel
        return UISwipeActionsConfiguration(actions: [action])
    }

    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        // Resolve chatId now (see `chatId(forRowAt:)` doc) and capture it in the closures.
        guard let chatId = viewModel.chatId(forRowAt: indexPath) else { return nil }

        let delete = UIContextualAction(style: .destructive, title: nil) { [weak self] _, _, completion in
            self?.viewModel.deleteChat(chatId: chatId)
            completion(true)
        }
        delete.image = DesignSystemImages.Glyphs.Size24.fire
        delete.accessibilityLabel = UserText.aiChatHistoryDeleteSwipeAccessibilityLabel

        let download = UIContextualAction(style: .normal, title: nil) { [weak self] _, _, completion in
            self?.viewModel.downloadChat(chatId: chatId)
            completion(true)
        }
        download.image = DesignSystemImages.Glyphs.Size24.downloads
        download.accessibilityLabel = UserText.aiChatHistoryDownloadSwipeAccessibilityLabel

        return UISwipeActionsConfiguration(actions: [delete, download])
    }

    func tableView(_ tableView: UITableView,
                   contextMenuConfigurationForRowAt indexPath: IndexPath,
                   point: CGPoint) -> UIContextMenuConfiguration? {
        // Long-press actions target a single chat; suppress while multi-selecting.
        guard !isEditingChats, let chatId = viewModel.chatId(forRowAt: indexPath) else { return nil }
        let isPinned = viewModel.isPinned(chatId: chatId)

        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            let pin = UIAction(title: isPinned ? UserText.aiChatHistoryRowMenuUnpin : UserText.aiChatHistoryRowMenuPin,
                               image: isPinned ? DesignSystemImages.Glyphs.Size24.unpin : DesignSystemImages.Glyphs.Size24.pin) { [weak self] _ in
                self?.performPinToggle(chatId: chatId)
            }
            let download = UIAction(title: UserText.aiChatHistoryRowMenuDownload,
                                    image: DesignSystemImages.Glyphs.Size24.downloads) { [weak self] _ in
                self?.viewModel.downloadChat(chatId: chatId)
            }
            let delete = UIAction(title: UserText.aiChatHistoryRowMenuDelete,
                                  image: DesignSystemImages.Glyphs.Size24.fire,
                                  attributes: .destructive) { [weak self] _ in
                // No confirmation: reaching Delete through the menu is deliberate, unlike a tap on the always-visible Fire Button.
                self?.performDelete(chatId: chatId)
            }
            // Select is disabled (not removed) while filtering: multi-selecting a filtered subset
            // is ambiguous.
            let select = UIAction(title: UserText.aiChatHistoryRowMenuSelect,
                                  image: DesignSystemImages.Glyphs.Size24.checkCircle,
                                  attributes: self.viewModel.isFilterApplied ? .disabled : []) { [weak self] _ in
                self?.enterSelectionMode(preselecting: chatId)
            }
            // Inline sections give separators: Select | Pin, Download | Delete.
            return UIMenu(title: "", children: [
                UIMenu(title: "", options: .displayInline, children: [select]),
                UIMenu(title: "", options: .displayInline, children: [pin, download]),
                UIMenu(title: "", options: .displayInline, children: [delete])
            ])
        }
    }

    /// Toggles pin state and animates the row between the Pinned and Recent sections.
    /// Shared by the leading-swipe action and the long-press row menu.
    private func performPinToggle(chatId: String) {
        guard let move = viewModel.togglePin(chatId: chatId) else { return }
        // Snapshot the optimistic state so the completion can tell whether a concurrent
        // (FE-driven) emission changed anything while updates were suppressed.
        let expectedPinned = viewModel.pinned
        let expectedRecent = viewModel.recent
        isApplyingLocalUpdate = true
        // Refresh the icon while the cell is still at its source position — `moveRow` keeps the
        // same instance, so it'd otherwise carry the pre-toggle icon.
        if let cell = tableView.cellForRow(at: move.source) as? AIChatHistoryCell {
            cell.setIcon(viewModel.icon(forRowAt: move.destination))
        }
        tableView.performBatchUpdates({
            self.tableView.moveRow(at: move.source, to: move.destination)
        }, completion: { [weak self] _ in
            guard let self else { return }
            self.isApplyingLocalUpdate = false
            // The animated move already reflects the final state; only reconcile (a full
            // reloadData) if a concurrent change landed while updates were suppressed —
            // otherwise the reload flickers the row that just animated.
            if self.viewModel.pinned != expectedPinned || self.viewModel.recent != expectedRecent {
                self.refreshContent()
            }
        })
    }

    /// Asks before deleting a single chat from the row's always-visible Fire Button, so a stray tap can't burn it.
    /// Uses the same "Delete this chat?" confirmation as recent-chat suggestions; deletes once it dismisses.
    private func confirmDelete(chatId: String, from source: UIView) {
        FireConfirmationPresenter().presentFireConfirmation(
            on: self,
            attachPopoverTo: source,
            tabViewModel: nil,
            pixelSource: .browsing,
            fireContext: FireConfirmationPresenter.deleteChatFireContext,
            browsingMode: .normal,
            onConfirm: { [weak self] _ in self?.performDelete(chatId: chatId) },
            onCancel: {}
        )
    }

    /// Deletes a single chat (confirmed Fire Button, or long-press Delete), animating the row out like the swipe action.
    private func performDelete(chatId: String) {
        // The last visible row stays tappable until the async burn reloads the list; ignore repeats while the burn
        // runs, and allow a retry once it ends (a failed burn leaves the chat listed).
        guard pendingDeleteChatIds.insert(chatId).inserted else { return }
        viewModel.deleteChat(chatId: chatId) { [weak self] in
            self?.pendingDeleteChatIds.remove(chatId)
        }
        // Animate only when a row remains afterwards. Removing the last visible chat flips the
        // table to the empty-state / no-search-results layout (different section+row structure),
        // which `deleteRows` can't express — let the reactive reload handle that case.
        guard viewModel.visibleChatCount > 1 else { return }
        isApplyingLocalUpdate = true
        guard let indexPath = viewModel.removeChatFromList(chatId: chatId) else {
            isApplyingLocalUpdate = false
            return
        }
        tableView.performBatchUpdates({
            self.tableView.deleteRows(at: [indexPath], with: .automatic)
        }, completion: { [weak self] _ in
            self?.isApplyingLocalUpdate = false
            self?.refreshContent()
        })
    }
}

// MARK: - UISearchBarDelegate

extension AIChatHistoryViewController: UISearchBarDelegate {

    func searchBarTextDidBeginEditing(_ searchBar: UISearchBar) {
        if isRedesignEnabled {
            searchBar.setShowsCancelButton(true, animated: false)
        } else {
            searchBar.setShowsCancelButton(true, animated: true)
        }
        viewModel.searchActivated()
    }

    func searchBarTextDidEndEditing(_ searchBar: UISearchBar) {
        searchBar.setShowsCancelButton(false, animated: true)
    }

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        viewModel.updateQuery(searchText)
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        searchBar.resignFirstResponder()
    }

    func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {
        clearSearch()
        // Redesign: cancelling hides the on-demand search bar again, unless it always shows.
        if isRedesignEnabled && !keepsSearchShowing {
            removeSearchHeader()
        }
    }

    fileprivate func clearSearch() {
        searchBar.text = nil
        searchBar.setShowsCancelButton(false, animated: true)
        searchBar.resignFirstResponder()
        viewModel.updateQuery("")
    }
}

// MARK: - Prototype chat activity

private extension AIChatHistoryViewController {

    func bindChatActivityIfNeeded() {
        guard DuckAIPlacesPrototype.isOn, !isSidebar else { return }
        DuckAIChatActivity.shared.$statuses
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshVisibleChatStatuses() }
            .store(in: &cancellables)
    }

    func refreshVisibleChatStatuses() {
        for indexPath in tableView.indexPathsForVisibleRows ?? [] {
            guard let cell = tableView.cellForRow(at: indexPath) as? AIChatHistoryCell else { continue }
            cell.setChatStatus(chatStatus(for: viewModel.chatId(forRowAt: indexPath)))
        }
    }

    func chatStatus(for chatId: String?) -> AIChatHistoryCell.ChatStatus? {
        guard let chatId else { return nil }
        if chatId == currentChatId { return .open }
        switch DuckAIChatActivity.shared.statuses[chatId] {
        case .working: return .working
        case .unseen: return .unseen
        case nil: return nil
        }
    }
}
